## Pure-Nim Chrome DevTools Protocol (CDP) session & 2-resolution IR extraction.
## Zero Node.js, zero Python, zero Playwright. Uses ws_client + anchor_infer.

import std/[base64, httpclient, json, os, strformat, strutils, times]
import contracts/geometry
import ./[anchor_infer, browser_detect, cdp_scripts, ws_client]

type
  CdpClient = ref object
    ws: WsClient
    nextId: int

proc waitForPageWsUrl*(port: int; timeoutMs = 8000): string =
  ## Polls http://127.0.0.1:<port>/json/list for the first page target WS URL.
  let client = newHttpClient(timeout = 1000)
  defer:
    client.close()
  let deadline = epochTime() + float(timeoutMs) / 1000.0
  let endpoint = fmt"http://127.0.0.1:{port}/json/list"
  while epochTime() < deadline:
    try:
      let body = client.getContent(endpoint)
      let tabs = parseJson(body)
      if tabs.kind == JArray:
        for tab in tabs:
          if tab.hasKey("type") and tab["type"].getStr() == "page" and
             tab.hasKey("webSocketDebuggerUrl"):
            return tab["webSocketDebuggerUrl"].getStr()
    except CatchableError:
      sleep(50)
  raise newException(
    IOError,
    fmt"Timed out waiting for Chrome DevTools page target at {endpoint}."
  )

proc sendCdp(cdp: CdpClient; methodName: string; params: JsonNode): JsonNode =
  let reqId = cdp.nextId
  inc cdp.nextId
  let payload = %*{
    "id": reqId,
    "method": methodName,
    "params": params
  }
  cdp.ws.sendText($payload)
  while true:
    let raw = cdp.ws.recvText()
    let msg = parseJson(raw)
    if msg.kind == JObject and msg.hasKey("id") and msg["id"].getInt() == reqId:
      if msg.hasKey("error"):
        let errObj = msg["error"]
        let errMsg = if errObj.hasKey("message"): errObj["message"].getStr() else: $errObj
        raise newException(IOError, fmt"CDP error in {methodName}: {errMsg}")
      return msg.getOrDefault("result")

proc evalJs(cdp: CdpClient; expression: string; awaitPromise = false): JsonNode =
  let res = cdp.sendCdp("Runtime.evaluate", %*{
    "expression": expression,
    "returnByValue": true,
    "awaitPromise": awaitPromise
  })
  if res.hasKey("exceptionDetails"):
    raise newException(IOError, "JS exception in page during extraction: " & $res["exceptionDetails"])
  let inner = res.getOrDefault("result")
  if inner == nil:
    return newJNull()
  result = inner.getOrDefault("value")

proc setViewport(cdp: CdpClient; width, height: int) =
  discard cdp.sendCdp("Emulation.setDeviceMetricsOverride", %*{
    "width": width,
    "height": height,
    "deviceScaleFactor": 1,
    "mobile": false
  })
  discard cdp.evalJs(WaitTwoFramesJs, awaitPromise = true)

proc forceAndSampleStyle(cdp: CdpClient; nodeId, idx: int;
                         classes: seq[string]): JsonNode =
  var forcedArr = newJArray()
  for c in classes:
    forcedArr.add(%c)
  discard cdp.sendCdp("CSS.forcePseudoState", %*{
    "nodeId": nodeId,
    "forcedPseudoClasses": forcedArr
  })
  let val = cdp.evalJs(sampleStyleForIdxJs(idx))
  if val == nil or val.kind != JString:
    return newJNull()
  result = parseJson(val.getStr())

proc extractPseudoStates(cdp: CdpClient; nodes: JsonNode) =
  let doc = cdp.sendCdp("DOM.getDocument", %*{"depth": -1})
  let rootNodeId = doc["root"]["nodeId"].getInt()

  for i in 0 ..< nodes.len:
    let node = nodes[i]
    let kind = node["kind"].getStr()
    if kind notin ["button", "textInput", "textArea"]:
      continue

    let qRes = cdp.sendCdp("DOM.querySelector", %*{
      "nodeId": rootNodeId,
      "selector": fmt"[data-ss-idx=""{i}""]"
    })
    let targetNodeId = qRes.getOrDefault("nodeId").getInt(0)
    if targetNodeId <= 0:
      raise newException(IOError, fmt"Failed to resolve DOM nodeId for data-ss-idx={i}.")

    try:
      let hoverSt = cdp.forceAndSampleStyle(targetNodeId, i, @["hover"])
      if hoverSt.kind == JObject:
        node["styleHover"] = hoverSt
      if kind == "button":
        let activeSt = cdp.forceAndSampleStyle(targetNodeId, i, @["hover", "active"])
        if activeSt.kind == JObject:
          node["styleActive"] = activeSt
      let focusSt = cdp.forceAndSampleStyle(targetNodeId, i, @["focus"])
      if focusSt.kind == JObject:
        node["styleFocus"] = focusSt
    finally:
      discard cdp.sendCdp("CSS.forcePseudoState", %*{
        "nodeId": targetNodeId,
        "forcedPseudoClasses": newJArray()
      })

proc parseRect(r: JsonNode): Rect =
  result = Rect(
    x: float32(r["x"].getFloat()),
    y: float32(r["y"].getFloat()),
    w: float32(r["w"].getFloat()),
    h: float32(r["h"].getFloat())
  )

proc spriteImageMime(path: string): string =
  case toLowerAscii(extractFilename(path).splitFile().ext)
  of ".png": "image/png"
  of ".jpg", ".jpeg": "image/jpeg"
  of ".gif": "image/gif"
  else: ""

proc inlineSpriteImageSrcs(node: JsonNode; htmlDir: string; images: var seq[JsonNode]): JsonNode =
  ## Phase 18.4: inline `<ss-sprite kind="image" src="...">` sources as baked
  ## ImageAssets. Local paths (relative to the HTML file) and data: URIs are
  ## supported; http(s) URLs are intentionally NOT fetched (offline build,
  ## no network in the extractor) — their imageSrc is dropped with no asset.
  result = node
  case node.kind
  of JObject:
    if node.hasKey("imageSrc"):
      let src = node["imageSrc"].getStr()
      node.delete("imageSrc")
      if src.len > 0 and node.getOrDefault("imageId").getStr().len == 0:
        var mime = ""
        var b64 = ""
        if src.startsWith("data:"):
          let comma = src.find(',')
          if comma > 0:
            mime = src[5 ..< comma].split(';')[0]
            b64 = src[comma + 1 ..< src.len]
        elif not src.startsWith("http://") and not src.startsWith("https://"):
          let path = if src.isAbsolute(): src else: htmlDir / src
          mime = spriteImageMime(path)
          if mime.len > 0 and fileExists(path):
            b64 = encode(readFile(path))
        if b64.len > 0:
          if mime.len == 0: mime = "image/png"
          let imgId = "img_sprite_" & $images.len
          images.add(%*{"id": imgId, "mimeType": mime, "dataBase64": b64})
          node["imageId"] = %imgId
    var ks: seq[string] = @[]
    for k in node.keys:
      ks.add(k)
    for k in ks:
      node[k] = inlineSpriteImageSrcs(node[k], htmlDir, images)
  of JArray:
    for idx in 0 ..< node.len:
      node.elems[idx] = inlineSpriteImageSrcs(node.elems[idx], htmlDir, images)
  else:
    discard

proc extractScreenIr*(cfg: BrowserConfig; htmlPath: string): JsonNode =
  ## Launches headless browser, extracts R1 + pseudo-states + R2, infers anchors,
  ## and returns the complete ScreenIR JSON object matching spec/ir_schema_v1.json.
  let launched = launchHeadlessBrowser(cfg, htmlPath)
  defer:
    closeBrowser(launched)

  let wsUrl = waitForPageWsUrl(launched.port, cfg.timeoutMs)
  let ws = wsConnect(wsUrl, cfg.timeoutMs)
  defer:
    ws.close()

  let cdp = CdpClient(ws: ws, nextId: 1)
  defer:
    try:
      discard cdp.sendCdp("Browser.close", %*{})
    except CatchableError:
      discard
  discard cdp.sendCdp("Page.enable", %*{})
  discard cdp.sendCdp("DOM.enable", %*{})
  discard cdp.sendCdp("CSS.enable", %*{})
  discard cdp.sendCdp("Runtime.enable", %*{})

  discard cdp.evalJs(WaitReadyJs, awaitPromise = true)
  cdp.setViewport(cfg.w1, cfg.h1)
  let motionVal = cdp.evalJs(ExtractMotionJs)
  var motionData = newJNull()
  if motionVal != nil and motionVal.kind == JString:
    motionData = parseJson(motionVal.getStr())

  discard cdp.evalJs(FreezeTransitionsJs)
  discard cdp.evalJs(WaitTwoFramesJs, awaitPromise = true)

  # 1. Reference Viewport R1 (with animations frozen for deterministic layout + pseudo states)
  let r1Val = cdp.evalJs(DiscoverR1Js)
  if r1Val == nil or r1Val.kind != JString:
    raise newException(IOError, "Failed to evaluate DOM discovery script in browser.")
  let r1Data = parseJson(r1Val.getStr())
  if r1Data.hasKey("error"):
    raise newException(ValueError, r1Data["error"].getStr())

  let nodes = r1Data["nodes"]
  if motionData.kind == JObject and motionData.hasKey("byIdx"):
    let byIdx = motionData["byIdx"]
    if byIdx.kind == JArray and byIdx.len == nodes.len:
      for i in 0 ..< nodes.len:
        let m = byIdx[i]
        if m.kind == JObject:
          for k in ["transitions", "animation", "overlay", "overlayInitialOpen"]:
            if m.hasKey(k):
              nodes[i][k] = m[k]
  cdp.extractPseudoStates(nodes)

  # 2. Reference Viewport R2
  cdp.setViewport(cfg.w2, cfg.h2)
  let r2Val = cdp.evalJs(SampleR2RectsJs)
  if r2Val == nil or r2Val.kind != JString:
    raise newException(IOError, "Failed to sample R2 bounding rectangles in browser.")
  let r2Rects = parseJson(r2Val.getStr())
  if r2Rects.kind != JArray or r2Rects.len != nodes.len:
    raise newException(IOError, "R2 node count mismatch during anchor inference.")

  # 3. Infer linear anchors and normalize IR output matching spec/ir_schema_v1.json
  let rw1 = float32(cfg.w1)
  let rh1 = float32(cfg.h1)
  let rw2 = float32(cfg.w2)
  let rh2 = float32(cfg.h2)

  for i in 0 ..< nodes.len:
    let node = nodes[i]
    let rect1 = parseRect(node["baseRect"])
    let rect2 = parseRect(r2Rects[i])
    let minW = float32(node["minW"].getFloat())
    let minH = float32(node["minH"].getFloat())
    let anc = inferAnchor(rect1, rect2, rw1, rh1, rw2, rh2, minW, minH)
    node.delete("minW")
    node.delete("minH")
    node["anchor"] = %*{
      "ax": float64(anc.ax),
      "ay": float64(anc.ay),
      "aw": float64(anc.aw),
      "ah": float64(anc.ah),
      "minW": float64(anc.minW),
      "minH": float64(anc.minH)
    }

  # Phase 18.4: inline ss-sprite image sources into baked image assets.
  var spriteImages: seq[JsonNode] = @[]
  let htmlDir = parentDir(htmlPath)
  for node in nodes:
    if node.hasKey("scene2d"):
      node["scene2d"] = inlineSpriteImageSrcs(node["scene2d"], htmlDir, spriteImages)
  if spriteImages.len > 0:
    let existingImgs = r1Data.getOrDefault("images")
    if existingImgs != nil and existingImgs.kind == JArray:
      for img in spriteImages:
        existingImgs.add(img)
    else:
      r1Data["images"] = %spriteImages

  let (_, stem, _) = splitFile(htmlPath)
  let screenId =
    if r1Data["screenId"].getStr().len > 0: r1Data["screenId"].getStr()
    else: stem

  let imagesNode = r1Data.getOrDefault("images")
  let themeTokNode = r1Data.getOrDefault("themeTokens")
  let lightThemeTokNode = r1Data.getOrDefault("lightThemeTokens")
  let animsNode =
    if motionData.kind == JObject: motionData.getOrDefault("animations")
    else: newJNull()
  var usesV2 = (imagesNode != nil and imagesNode.kind == JArray and imagesNode.len > 0) or
               (themeTokNode != nil and themeTokNode.kind == JObject) or
               (lightThemeTokNode != nil and lightThemeTokNode.kind == JObject) or
               (animsNode != nil and animsNode.kind == JArray and animsNode.len > 0)
  if not usesV2:
    for node in nodes:
      if node.hasKey("imageId") or node.hasKey("svgPaths") or node.hasKey("parentId") or
         node.hasKey("transitions") or node.hasKey("animation") or node.hasKey("overlay") or
         node.hasKey("textArea") or node.hasKey("spans") or
         node.hasKey("layout") or node.hasKey("flexItem") or node.hasKey("breakpoints") or
         node.hasKey("a11yRole") or node.hasKey("a11yLabel") or
         node.hasKey("scene2d") or node.hasKey("scene3d") or
         node.hasKey("bindKey") or node.hasKey("classDeltas") or node.hasKey("dockZone"):
        usesV2 = true; break
      for stKey in ["styleNormal", "styleHover", "styleActive", "styleFocus"]:
        if node.hasKey(stKey):
          let st = node[stKey]
          if st.hasKey("radii") or st.hasKey("edgeWidths") or st.hasKey("shadow") or
             st.hasKey("gradient") or st.hasKey("transform"):
            usesV2 = true; break
      if node.hasKey("viewport"):
        let vp = node["viewport"]
        if vp.hasKey("scrollbarTrackColor") or vp.hasKey("scrollbarWidth") or vp.hasKey("scrollbarRadius"):
          usesV2 = true
      if usesV2: break

  result = %*{
    "schemaVersion": (if usesV2: "2.0.0" else: "1.0.0"),
    "screenId": screenId,
    "title": r1Data["title"],
    "titleI18nKey": r1Data["titleI18nKey"],
    "direction": r1Data["direction"],
    "backgroundColor": r1Data["backgroundColor"],
    "fontFamily": r1Data["fontFamily"],
    "refW1": cfg.w1,
    "refH1": cfg.h1,
    "refW2": cfg.w2,
    "refH2": cfg.h2,
    "minWindowW": r1Data["minWindowW"],
    "minWindowH": r1Data["minWindowH"],
    "nodes": nodes
  }
  if usesV2 and imagesNode != nil and imagesNode.kind == JArray and imagesNode.len > 0:
    result["images"] = imagesNode
  if usesV2 and animsNode != nil and animsNode.kind == JArray and animsNode.len > 0:
    result["animations"] = animsNode
  if usesV2 and themeTokNode != nil and themeTokNode.kind == JObject:
    result["themeTokens"] = themeTokNode
  if usesV2 and lightThemeTokNode != nil and lightThemeTokNode.kind == JObject:
    result["lightThemeTokens"] = lightThemeTokNode
