## IR validation helpers for Tables, Form Controls, Theme Tokens & 2D/3D Scenes.
## Imported cleanly by tools/extractor/ir_validator.nim.

import std/[json, strformat]

proc checkSpriteSpec(sp: JsonNode; p: string; errs: var seq[string]) =
  if sp.kind != JObject:
    errs.add(fmt"{p}: expected Sprite2DNode object."); return
  let k = sp.getOrDefault("kind").getStr("container")
  if k notin ["container", "rect", "circle", "image", "polygon", "lineStrip", "linestrip"]:
    errs.add(fmt"{p}.kind: invalid Sprite2DKind '{k}'.")
  if sp.hasKey("children") and sp["children"].kind == JArray:
    for ci in 0 ..< sp["children"].len: checkSpriteSpec(sp["children"][ci], fmt"{p}.children[{ci}]", errs)

proc checkMeshSpec(m: JsonNode; p: string; errs: var seq[string]) =
  if m.kind != JObject:
    errs.add(fmt"{p}: expected Mesh3DNode object."); return
  let g = m.getOrDefault("geometry").getStr("box")
  if g notin ["box", "sphere", "plane", "cylinder", "cone", "torus", "icosphere", "helix", "customMesh"]:
    errs.add(fmt"{p}: invalid geometry kind '{g}'.")
  if g == "customMesh" and m.hasKey("customIndices"):
    let vLen = if m.hasKey("customVerts") and m["customVerts"].kind == JArray: m["customVerts"].len else: 0
    if m["customIndices"].kind != JArray: errs.add(fmt"{p}.customIndices: expected array.")
    else:
      for ii, iv in m["customIndices"].getElems():
        if iv.kind != JInt or iv.getInt(-1) < 0 or iv.getInt(-1) >= vLen:
          errs.add(fmt"{p}.customIndices[{ii}]: index out of customVerts bounds.")
  if m.hasKey("children") and m["children"].kind == JArray:
    for ci in 0 ..< m["children"].len: checkMeshSpec(m["children"][ci], fmt"{p}.children[{ci}]", errs)

proc checkSceneSpecs*(node: JsonNode; p: string; errs: var seq[string]) =
  if node.hasKey("scene2d"):
    let s2 = node["scene2d"]
    if s2.kind != JObject or not s2.hasKey("root") or s2["root"].kind != JObject:
      errs.add(fmt"{p}.scene2d: expected Scene2DSpec object with root.")
    else:
      checkSpriteSpec(s2["root"], fmt"{p}.scene2d.root", errs)
  if node.hasKey("scene3d"):
    let s3 = node["scene3d"]
    if s3.kind != JObject or not s3.hasKey("meshes") or s3["meshes"].kind != JArray:
      errs.add(fmt"{p}.scene3d: expected Scene3DSpec object with meshes array.")
    else:
      for mi in 0 ..< s3["meshes"].len: checkMeshSpec(s3["meshes"][mi], fmt"{p}.scene3d.meshes[{mi}]", errs)

proc checkTableAndFormSpecs*(node: JsonNode; p, kindStr: string; errs: var seq[string]) =
  checkSceneSpecs(node, p, errs)
  if kindStr == "table":
    let t = node.getOrDefault("table")
    if t == nil or t.kind != JObject:
      errs.add(fmt"{p}.table: required TableSpec object for kind='table'.")
    else:
      for k in ["headerHeight", "rowHeight", "cellPaddingX"]:
        let fv = t.getOrDefault(k)
        if fv == nil or fv.kind notin {JInt, JFloat}: errs.add(fmt"{p}.table.{k}: required number.")
      for ck in ["headerBgColor", "headerTextColor", "rowEvenBgColor", "rowOddBgColor",
                 "rowHoverColor", "rowSelectedColor", "gridLineColor", "scrollbarThumbColor"]:
        let cv = t.getOrDefault(ck)
        if cv == nil or cv.kind != JObject: errs.add(fmt"{p}.table.{ck}: required Color object.")
      let cols = t.getOrDefault("columns")
      if cols == nil or cols.kind != JArray or cols.len == 0:
        errs.add(fmt"{p}.table.columns: required non-empty array.")
      else:
        for ci in 0 ..< cols.len:
          let c = cols[ci]
          if c.kind != JObject or c.getOrDefault("title").kind != JString or
             c.getOrDefault("align").getStr() notin ["left", "center", "right"]:
            errs.add(fmt"{p}.table.columns[{ci}]: invalid column spec.")
  if node.hasKey("form"):
    let f = node["form"]
    if f.kind != JObject:
      errs.add(fmt"{p}.form: expected FormControlSpec object.")
    else:
      if f.hasKey("options") and f["options"].kind != JArray:
        errs.add(fmt"{p}.form.options: expected array.")
      for nk in ["sliderMin", "sliderMax", "sliderStep", "sliderValue"]:
        if f.hasKey(nk) and f[nk].kind notin {JInt, JFloat}:
          errs.add(fmt"{p}.form.{nk}: expected number.")

proc checkRootThemeTokens*(root: JsonNode; errs: var seq[string]) =
  for tk in ["themeTokens", "lightThemeTokens"]:
    if not root.hasKey(tk): continue
    let tt = root[tk]
    if tt.kind != JObject:
      errs.add(fmt"{tk}: expected object.")
      continue
    for ck in ["bgApp", "bgSurface", "bgElevated", "border", "textMain", "textMuted",
               "accent", "accentHover", "accentActive", "selectionColor"]:
      if tt.hasKey(ck):
        let cv = tt[ck]
        if cv.kind != JObject: errs.add(fmt"{tk}.{ck}: expected Color object.")
        else:
          for ch in ["r", "g", "b", "a"]:
            if not cv.hasKey(ch) or cv[ch].kind != JInt:
              errs.add(fmt"{tk}.{ck}.{ch}: expected int 0..255.")
            else:
              let v = cv[ch].getBiggestInt()
              if v < 0 or v > 255: errs.add(fmt"{tk}.{ck}.{ch}: outside 0..255.")
    if tt.hasKey("fontSizeBase"):
      if tt["fontSizeBase"].kind notin {JInt, JFloat} or tt["fontSizeBase"].getFloat() < 10.0 or tt["fontSizeBase"].getFloat() > 32.0:
        errs.add(fmt"{tk}.fontSizeBase: expected numeric value in 10..32.")
    if tt.hasKey("radiusMd"):
      if tt["radiusMd"].kind notin {JInt, JFloat} or tt["radiusMd"].getFloat() < 0.0 or tt["radiusMd"].getFloat() > 24.0:
        errs.add(fmt"{tk}.radiusMd: expected numeric value in 0..24.")
