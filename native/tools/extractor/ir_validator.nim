## Build-time & CLI IR validator enforcing spec/ir_schema_v1.json and all 13
## semantic invariants in docs/04_PURE_NIM_CDP_EXTRACTOR_SPEC.md Section 6.

import std/[json, os, sets, strformat]
import contracts/nodes
import ./ir_validator_widgets

func isValidIdent(s: string): bool =
  if s.len == 0:
    return false
  if s[0] notin {'A'..'Z', 'a'..'z', '_'}:
    return false
  for i in 1 ..< s.len:
    if s[i] notin {'A'..'Z', 'a'..'z', '0'..'9', '_', '.', '-'}:
      return false
  result = true

func isNum(n: JsonNode): bool {.inline.} =
  n != nil and n.kind in {JInt, JFloat}

func numVal(n: JsonNode): float64 {.inline.} =
  if n.kind == JInt: float64(n.getInt()) else: n.getFloat()

proc checkColor(c: JsonNode; path: string; errs: var seq[string]) =
  if c == nil or c.kind != JObject:
    errs.add(fmt"{path}: expected Color object.")
    return
  for ch in ["r", "g", "b", "a"]:
    if not c.hasKey(ch) or c[ch].kind != JInt:
      errs.add(fmt"{path}.{ch}: expected integer in 0..255.")
    else:
      let v = c[ch].getBiggestInt()
      if v < 0 or v > 255:
        errs.add(fmt"{path}.{ch}: color value {v} is outside 0..255.")

proc checkRect(r: JsonNode; path: string; positiveSize: bool; errs: var seq[string]) =
  if r == nil or r.kind != JObject:
    errs.add(fmt"{path}: expected Rect object.")
    return
  for f in ["x", "y", "w", "h"]:
    if not r.hasKey(f) or not isNum(r[f]):
      errs.add(fmt"{path}.{f}: expected numeric field.")
  if r.hasKey("w") and isNum(r["w"]):
    let w = numVal(r["w"])
    if (positiveSize and w <= 0.0) or (not positiveSize and w < 0.0):
      errs.add(fmt"{path}.w: invalid width {w}.")
  if r.hasKey("h") and isNum(r["h"]):
    let h = numVal(r["h"])
    if (positiveSize and h <= 0.0) or (not positiveSize and h < 0.0):
      errs.add(fmt"{path}.h: invalid height {h}.")

proc checkStyle(st: JsonNode; path: string; errs: var seq[string]) =
  if st == nil or st.kind != JObject:
    errs.add(fmt"{path}: expected VisualStyle object.")
    return
  for cField in ["bgColor", "borderColor", "textColor", "selectionColor"]:
    checkColor(st.getOrDefault(cField), fmt"{path}.{cField}", errs)
  if not isNum(st.getOrDefault("borderWidth")) or numVal(st["borderWidth"]) < 0.0:
    errs.add(fmt"{path}.borderWidth: must be >= 0.")
  if not isNum(st.getOrDefault("radius")) or numVal(st["radius"]) < 0.0:
    errs.add(fmt"{path}.radius: must be >= 0.")
  if not isNum(st.getOrDefault("fontSize")) or numVal(st["fontSize"]) <= 0.0:
    errs.add(fmt"{path}.fontSize: must be > 0.")
  if not isNum(st.getOrDefault("lineHeight")) or numVal(st["lineHeight"]) <= 0.0:
    errs.add(fmt"{path}.lineHeight: must be > 0.")
  let fw = st.getOrDefault("fontWeight")
  if fw == nil or fw.kind != JInt or fw.getInt() < 100 or fw.getInt() > 900:
    errs.add(fmt"{path}.fontWeight: must be integer in 100..900.")
  let op = st.getOrDefault("opacity")
  if not isNum(op) or numVal(op) < 0.0 or numVal(op) > 1.0:
    errs.add(fmt"{path}.opacity: must be in 0.0..1.0.")
  let pad = st.getOrDefault("padding")
  if pad == nil or pad.kind != JObject:
    errs.add(fmt"{path}.padding: expected EdgeInsets object.")
  else:
    for side in ["top", "right", "bottom", "left"]:
      let sv = pad.getOrDefault(side)
      if not isNum(sv) or numVal(sv) < 0.0:
        errs.add(fmt"{path}.padding.{side}: must be >= 0.")
  let ta = st.getOrDefault("textAlign")
  if ta == nil or ta.kind != JString or ta.getStr() notin ["left", "center", "right"]:
    errs.add(fmt"{path}.textAlign: must be 'left', 'center', or 'right'.")

proc checkAnchor(a: JsonNode; path: string; errs: var seq[string]) =
  if a == nil or a.kind != JObject:
    errs.add(fmt"{path}: expected AnchorSpec object.")
    return
  for f in ["ax", "ay", "aw", "ah", "minW", "minH"]:
    if not isNum(a.getOrDefault(f)):
      errs.add(fmt"{path}.{f}: expected numeric field.")
  if isNum(a.getOrDefault("minW")) and numVal(a["minW"]) < 0.0:
    errs.add(fmt"{path}.minW: must be >= 0.")
  if isNum(a.getOrDefault("minH")) and numVal(a["minH"]) < 0.0:
    errs.add(fmt"{path}.minH: must be >= 0.")

proc checkNode(node: JsonNode; idx: int; prevZ: var int; seenIds: var HashSet[string];
               errs: var seq[string]) =
  let p = fmt"nodes[{idx}]"
  if node == nil or node.kind != JObject:
    errs.add(fmt"{p}: expected InteractiveNode object.")
    return
  let idNode = node.getOrDefault("id")
  let idStr = if idNode != nil and idNode.kind == JString: idNode.getStr() else: ""
  if idStr.len == 0:
    errs.add(fmt"{p}.id: node id must not be empty.")
  elif not isValidIdent(idStr):
    errs.add(fmt"{p}.id: invalid identifier '{idStr}'.")
  elif idStr in seenIds:
    errs.add(fmt"{p}.id: duplicate node id '{idStr}'.")

  let kindNode = node.getOrDefault("kind")
  let kindStr = if kindNode != nil and kindNode.kind == JString: kindNode.getStr() else: ""
  if kindStr notin ["panel", "button", "textInput", "viewport", "textArea", "richText",
                    "table", "checkbox", "radio", "select", "slider"]:
    errs.add(fmt"{p}.kind: unknown node kind '{kindStr}'.")

  let zNode = node.getOrDefault("zOrder")
  if zNode == nil or zNode.kind != JInt or zNode.getInt() < 0:
    errs.add(fmt"{p}.zOrder: must be an integer >= 0.")
  else:
    let z = zNode.getInt()
    if z < prevZ:
      errs.add(fmt"{p}.zOrder: {z} is less than previous node zOrder {prevZ} (must be non-decreasing).")
    prevZ = z

  let clipNode = node.getOrDefault("parentClipId")
  if clipNode == nil or clipNode.kind != JString:
    errs.add(fmt"{p}.parentClipId: expected string.")
  else:
    let cid = clipNode.getStr()
    if cid.len > 0 and cid notin seenIds:
      errs.add(fmt"{p}.parentClipId: '{cid}' does not reference an earlier node in painter's order.")

  let needsPositive = kindStr in ["button", "textInput", "viewport", "textArea", "richText",
                                  "table", "checkbox", "radio", "select", "slider"]
  checkRect(node.getOrDefault("baseRect"), fmt"{p}.baseRect", needsPositive, errs)
  checkAnchor(node.getOrDefault("anchor"), fmt"{p}.anchor", errs)
  checkStyle(node.getOrDefault("styleNormal"), fmt"{p}.styleNormal", errs)
  for optSt in ["styleHover", "styleActive", "styleFocus"]:
    if node.hasKey(optSt):
      checkStyle(node[optSt], fmt"{p}.{optSt}", errs)
  for stName in ["styleNormal", "styleHover", "styleActive", "styleFocus"]:
    if node.hasKey(stName) and node[stName].kind == JObject:
      let stObj = node[stName]
      if stObj.hasKey("radii") and stObj["radii"].kind != JObject:
        errs.add(fmt"{p}.{stName}.radii: expected object.")
      if stObj.hasKey("gradient"):
        let gObj = stObj["gradient"]
        if gObj.kind != JObject or gObj.getOrDefault("kind").getStr() notin ["none", "linear", "radial"]:
          errs.add(fmt"{p}.{stName}.gradient: invalid gradient.")
      if stObj.hasKey("transform") and stObj["transform"].kind != JObject:
        errs.add(fmt"{p}.{stName}.transform: expected Transform2D object.")
  if node.hasKey("svgPaths") and node["svgPaths"].kind != JArray:
    errs.add(fmt"{p}.svgPaths: expected array.")
  if node.hasKey("transitions") and node["transitions"].kind != JArray:
    errs.add(fmt"{p}.transitions: expected array.")
  if node.hasKey("animation") and node["animation"].kind != JObject:
    errs.add(fmt"{p}.animation: expected AnimationSpec object.")
  if node.hasKey("spans") and node["spans"].kind != JArray:
    errs.add(fmt"{p}.spans: expected array.")
  if node.hasKey("textArea") and node["textArea"].kind != JObject:
    errs.add(fmt"{p}.textArea: expected TextAreaSpec object.")
  if node.hasKey("layout"):
    let lo = node["layout"]
    if lo.kind != JObject or lo.getOrDefault("mode").getStr() notin ["none", "flex", "grid"]:
      errs.add(fmt"{p}.layout: invalid ContainerLayout.")
  if node.hasKey("flexItem") and node["flexItem"].kind != JObject:
    errs.add(fmt"{p}.flexItem: expected FlexItemSpec object.")
  if node.hasKey("breakpoints") and node["breakpoints"].kind != JArray:
    errs.add(fmt"{p}.breakpoints: expected array.")
  if node.hasKey("a11yRole") and
     node["a11yRole"].getStr() notin ["", "group", "button", "textbox", "list", "dialog", "link", "heading"]:
    errs.add(fmt"{p}.a11yRole: invalid role.")
  if node.hasKey("a11yLabel") and node["a11yLabel"].kind != JString:
    errs.add(fmt"{p}.a11yLabel: expected string.")
  if node.hasKey("bindKey") and node["bindKey"].kind != JString:
    errs.add(fmt"{p}.bindKey: expected string.")
  if node.hasKey("bindAttr") and
     node["bindAttr"].getStr() notin ["text", "value", "visible", "disabled"]:
    errs.add(fmt"{p}.bindAttr: invalid binding attribute.")
  if node.hasKey("activeClasses"):
    let ac = node["activeClasses"]
    if ac.kind != JArray: errs.add(fmt"{p}.activeClasses: expected array.")
    else:
      for ci in 0 ..< ac.len:
        let cv = ac[ci]
        if cv.kind != JString: errs.add(fmt"{p}.activeClasses[{ci}]: expected string.")
  if node.hasKey("classDeltas"):
    let cds = node["classDeltas"]
    if cds.kind != JArray:
      errs.add(fmt"{p}.classDeltas: expected array.")
    else:
      for di in 0 ..< cds.len:
        let d = cds[di]
        let dp = fmt"{p}.classDeltas[{di}]"
        if d.kind != JObject: errs.add(fmt"{dp}: expected object."); continue
        if not d.hasKey("className") or d["className"].kind != JString or d["className"].getStr().len == 0:
          errs.add(fmt"{dp}.className: required non-empty string.")
        for cf in ["bgColor", "borderColor", "textColor"]:
          if d.hasKey(cf): checkColor(d[cf], fmt"{dp}.{cf}", errs)
        if d.hasKey("borderWidth") and (not isNum(d["borderWidth"]) or numVal(d["borderWidth"]) < 0.0):
          errs.add(fmt"{dp}.borderWidth: expected >= 0.")
        if d.hasKey("radius") and (not isNum(d["radius"]) or numVal(d["radius"]) < 0.0):
          errs.add(fmt"{dp}.radius: expected >= 0.")
        if d.hasKey("opacity") and (not isNum(d["opacity"]) or numVal(d["opacity"]) < 0.0 or numVal(d["opacity"]) > 1.0):
          errs.add(fmt"{dp}.opacity: expected 0..1.")
        if d.hasKey("visible") and d["visible"].kind != JBool:
          errs.add(fmt"{dp}.visible: expected boolean.")
  if node.hasKey("dockZone") and
     node["dockZone"].getStr() notin ["", "left", "right", "top", "bottom", "center", "floating"]:
    errs.add(fmt"{p}.dockZone: invalid dock zone.")
  if node.hasKey("dockTitle") and node["dockTitle"].kind != JString:
    errs.add(fmt"{p}.dockTitle: expected string.")
  if node.hasKey("splitRatio") and (not isNum(node["splitRatio"]) or numVal(node["splitRatio"]) <= 0.0 or numVal(node["splitRatio"]) > 1.0):
    errs.add(fmt"{p}.splitRatio: expected 0 < splitRatio <= 1.")
  if node.hasKey("overlay"):
    let ov = node["overlay"]
    if ov.kind != JObject or ov.getOrDefault("kind").getStr() notin ["none", "modal", "drawer", "popover", "tooltip"]:
      errs.add(fmt"{p}.overlay: invalid OverlaySpec.")

  for strField in ["text", "i18nKey", "placeholder", "placeholderI18nKey"]:
    let fn = node.getOrDefault(strField)
    if fn == nil or fn.kind != JString:
      errs.add(fmt"{p}.{strField}: expected string.")
  checkColor(node.getOrDefault("placeholderColor"), fmt"{p}.placeholderColor", errs)

  let ov = node.getOrDefault("overflowPolicy")
  if ov == nil or ov.kind != JString or ov.getStr() notin ["ellipsis", "clip", "shrinkToFit"]:
    errs.add(fmt"{p}.overflowPolicy: must be 'ellipsis', 'clip', or 'shrinkToFit'.")
  if not isNum(node.getOrDefault("minFontSize")) or numVal(node["minFontSize"]) <= 0.0:
    errs.add(fmt"{p}.minFontSize: must be > 0.")
  let tva = node.getOrDefault("textVAlign")
  if tva == nil or tva.kind != JString or tva.getStr() notin ["top", "center"]:
    errs.add(fmt"{p}.textVAlign: must be 'top' or 'center'.")
  let cur = node.getOrDefault("cursor")
  if cur == nil or cur.kind != JString or cur.getStr() notin ["default", "pointer", "text"]:
    errs.add(fmt"{p}.cursor: must be 'default', 'pointer', or 'text'.")
  for bField in ["disabled", "visible"]:
    let bn = node.getOrDefault(bField)
    if bn == nil or bn.kind != JBool:
      errs.add(fmt"{p}.{bField}: expected boolean.")

  if kindStr == "viewport":
    let vp = node.getOrDefault("viewport")
    if vp == nil or vp.kind != JObject:
      errs.add(fmt"{p}.viewport: viewport object is required when kind == 'viewport'.")
    else:
      if not isNum(vp.getOrDefault("rowHeight")) or numVal(vp["rowHeight"]) <= 0.0:
        errs.add(fmt"{p}.viewport.rowHeight: must be > 0.")
      if not isNum(vp.getOrDefault("rowPaddingX")) or numVal(vp["rowPaddingX"]) < 0.0:
        errs.add(fmt"{p}.viewport.rowPaddingX: must be >= 0.")
      for cf in ["rowHoverColor", "rowSelectedColor", "scrollbarThumbColor"]:
        checkColor(vp.getOrDefault(cf), fmt"{p}.viewport.{cf}", errs)
  checkTableAndFormSpecs(node, p, kindStr, errs)

  if idStr.len > 0:
    seenIds.incl(idStr)

proc validateIrJson*(root: JsonNode): seq[string] =
  ## Validates a parsed ScreenIR JSON object against spec/ir_schema_v1.json rules.
  result = @[]
  if root == nil or root.kind != JObject:
    result.add("Root JSON value must be an object.")
    return
  let sv = root.getOrDefault("schemaVersion")
  if sv == nil or sv.kind != JString or (sv.getStr() != IrSchemaVersion and sv.getStr() != IrSchemaVersionV2):
    result.add(fmt"schemaVersion must be '{IrSchemaVersion}' or '{IrSchemaVersionV2}'.")
  if root.hasKey("images"):
    let imgs = root["images"]
    if imgs.kind != JArray:
      result.add("images must be a JSON array.")
    else:
      for idx in 0 ..< imgs.len:
        let im = imgs[idx]
        if im.kind != JObject or im.getOrDefault("id").getStr().len == 0:
          result.add(fmt"images[{idx}]: invalid image asset entry.")
  if root.hasKey("animations"):
    let anims = root["animations"]
    if anims.kind != JArray:
      result.add("animations must be a JSON array.")
    else:
      for idx in 0 ..< anims.len:
        let kd = anims[idx]
        if kd.kind != JObject or kd.getOrDefault("name").getStr().len == 0 or kd.getOrDefault("stops").kind != JArray:
          result.add(fmt"animations[{idx}]: invalid KeyframeDef entry.")
  checkRootThemeTokens(root, result)
  let sid = root.getOrDefault("screenId")
  if sid == nil or sid.kind != JString or not isValidIdent(sid.getStr()):
    result.add("screenId must be a non-empty valid identifier.")
  for sf in ["title", "titleI18nKey"]:
    let fn = root.getOrDefault(sf)
    if fn == nil or fn.kind != JString:
      result.add(fmt"{sf} must be a string.")
  let dirNode = root.getOrDefault("direction")
  if dirNode == nil or dirNode.kind != JString or dirNode.getStr() notin ["ltr", "rtl"]:
    result.add("direction must be 'ltr' or 'rtl'.")
  checkColor(root.getOrDefault("backgroundColor"), "backgroundColor", result)
  let ff = root.getOrDefault("fontFamily")
  if ff == nil or ff.kind != JString or ff.getStr().len == 0:
    result.add("fontFamily must be a non-empty string.")

  for rf in ["refW1", "refH1", "refW2", "refH2"]:
    if not isNum(root.getOrDefault(rf)) or numVal(root[rf]) <= 0.0:
      result.add(fmt"{rf} must be > 0.")
  if isNum(root.getOrDefault("refW1")) and isNum(root.getOrDefault("refW2")) and
     numVal(root["refW1"]) == numVal(root["refW2"]):
    result.add("refW1 and refW2 must differ.")
  if isNum(root.getOrDefault("refH1")) and isNum(root.getOrDefault("refH2")) and
     numVal(root["refH1"]) == numVal(root["refH2"]):
    result.add("refH1 and refH2 must differ.")
  for mw in ["minWindowW", "minWindowH"]:
    if not isNum(root.getOrDefault(mw)) or numVal(root[mw]) < 1.0:
      result.add(fmt"{mw} must be >= 1.")

  let nodes = root.getOrDefault("nodes")
  if nodes == nil or nodes.kind != JArray:
    result.add("nodes must be a JSON array.")
    return
  var prevZ = 0
  var seenIds = initHashSet[string]()
  for i in 0 ..< nodes.len:
    checkNode(nodes[i], i, prevZ, seenIds, result)

proc validateIrFile*(path: string): seq[string] =
  ## Parses and validates a *.ssir.json file, returning plain-English errors.
  if not fileExists(path):
    return @[fmt"IR file does not exist: {path}"]
  try:
    let parsed = parseJson(readFile(path))
    result = validateIrJson(parsed)
  except CatchableError as e:
    result = @[fmt"Invalid JSON in {path}: {e.msg}"]
