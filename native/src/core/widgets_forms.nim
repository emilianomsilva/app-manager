## Pure HTML Form Controls Engine (nkCheckbox, nkRadio, nkSelect, nkSlider).
## Layer 2 (core): imports contracts/*, interaction, i18n, and std/math ONLY.

import std/math
import contracts/[draw_cmd, events, geometry, i18n_types, nodes, style]
import ./[i18n, interaction]

const
  TransColor = Color(r: 0'u8, g: 0'u8, b: 0'u8, a: 0'u8)
  OptionRowHeight* = 32.0'f32

proc scAlpha(c: Color; opacity: float32): Color {.inline.} =
  Color(r: c.r, g: c.g, b: c.b,
        a: uint8(clamp(int(round(float32(c.a) * clamp(opacity, 0.0'f32, 1.0'f32))), 0, 255)))

proc selectPopupRect*(node: InteractiveNode; maxWinH = 900.0'f32): Rect =
  let rawH = float32(max(1, node.form.options.len)) * OptionRowHeight
  let h = min(rawH, max(OptionRowHeight, maxWinH - 8.0'f32))
  let downY = node.rect.y + node.rect.h + 4.0'f32
  var y = if downY + h <= maxWinH or node.rect.y - h - 4.0'f32 < 0.0'f32: downY
          else: node.rect.y - h - 4.0'f32
  y = clamp(y, 4.0'f32, max(4.0'f32, maxWinH - h - 4.0'f32))
  result = Rect(x: node.rect.x, y: y, w: max(120.0'f32, node.rect.w), h: h)

proc routeFormPopupPreHit*(nodes: var openArray[InteractiveNode]; state: var UiInputState;
                           events: var seq[UiEvent]; maxWinH = 900.0'f32): bool =
  ## Intercepts pointer events when a <select> dropdown popup is open to stop click-through and re-open.
  for i in countdown(nodes.high, 0):
    if nodes[i].kind == nkSelect and nodes[i].form.open and not nodes[i].disabled and nodes[i].visible:
      let popR = selectPopupRect(nodes[i], maxWinH)
      let inPop = rectContains(popR, state.mouseX, state.mouseY)
      if state.mouseJustPressed:
        if inPop and nodes[i].form.options.len > 0:
          let idx = clamp(int32(floor((state.mouseY - popR.y) / OptionRowHeight)),
                          0'i32, int32(nodes[i].form.options.len - 1))
          nodes[i].form.selectedIndex = idx
          nodes[i].text = nodes[i].form.options[int(idx)]
          nodes[i].displayText = nodes[i].text
          events.add(UiEvent(kind: evChange, targetId: nodes[i].id, rowIndex: idx))
        nodes[i].form.open = false
        state.activeId = ""
        state.hoveredId = ""
        return true
      if inPop:
        state.hoveredId = ""
        return true
      return false
  result = false

proc sliderRatio*(node: InteractiveNode): float32 {.inline.} =
  let span = max(0.0001'f32, node.form.sliderMax - node.form.sliderMin)
  clamp((node.form.sliderValue - node.form.sliderMin) / span, 0.0'f32, 1.0'f32)

proc quantizeSliderValue*(node: var InteractiveNode; rawRatio: float32): bool =
  let r = clamp(rawRatio, 0.0'f32, 1.0'f32)
  let sMin = node.form.sliderMin
  let sMax = max(sMin + 0.0001'f32, node.form.sliderMax)
  var v = sMin + r * (sMax - sMin)
  if node.form.sliderStep > 0.0001'f32:
    v = sMin + round((v - sMin) / node.form.sliderStep) * node.form.sliderStep
  v = clamp(v, sMin, sMax)
  if abs(v - node.form.sliderValue) > 0.0001'f32:
    node.form.sliderValue = v
    return true
  result = false

proc updateFormWidgets*(nodes: var openArray[InteractiveNode]; state: UiInputState;
                        keyEv: TextInputEvent; events: var seq[UiEvent]; maxWinH = 900.0'f32): bool =
  ## Handles Checkbox, Radio group exclusivity, Slider dragging/keys, and Select dropdown popups.
  if state.mouseJustPressed:
    for i in countdown(nodes.high, 0):
      if nodes[i].kind == nkSelect and nodes[i].form.open and not nodes[i].disabled and nodes[i].visible:
        let popR = selectPopupRect(nodes[i], maxWinH)
        if rectContains(popR, state.mouseX, state.mouseY) and nodes[i].form.options.len > 0:
          let idx = clamp(int32(floor((state.mouseY - popR.y) / OptionRowHeight)), 0'i32, int32(nodes[i].form.options.len - 1))
          nodes[i].form.selectedIndex = idx
          nodes[i].text = nodes[i].form.options[int(idx)]
          nodes[i].displayText = nodes[i].text
          nodes[i].form.open = false
          events.add(UiEvent(kind: evChange, targetId: nodes[i].id, rowIndex: idx))
          return true
        nodes[i].form.open = false
        result = true

  for i in 0 .. nodes.high:
    if nodes[i].disabled or not nodes[i].visible:
      nodes[i].form.draggingSlider = false
      continue
    if nodes[i].kind == nkSlider:
      let padX = 10.0'f32
      let trackW = max(16.0'f32, nodes[i].rect.w - padX * 2.0'f32)
      if state.mouseJustPressed and rectContains(nodes[i].rect, state.mouseX, state.mouseY):
        nodes[i].form.draggingSlider = true
        let ratio = (state.mouseX - (nodes[i].rect.x + padX)) / trackW
        if quantizeSliderValue(nodes[i], ratio):
          events.add(UiEvent(kind: evChange, targetId: nodes[i].id, rowIndex: int32(round(sliderRatio(nodes[i]) * 1000.0'f32))))
        result = true
      elif nodes[i].form.draggingSlider:
        if state.mouseDown:
          let ratio = (state.mouseX - (nodes[i].rect.x + padX)) / trackW
          if quantizeSliderValue(nodes[i], ratio):
            events.add(UiEvent(kind: evChange, targetId: nodes[i].id, rowIndex: int32(round(sliderRatio(nodes[i]) * 1000.0'f32))))
            result = true
        else:
          nodes[i].form.draggingSlider = false
      elif state.focusedId == nodes[i].id and keyEv.keyAction in {kaLeft, kaRight}:
        let span = max(0.0001'f32, nodes[i].form.sliderMax - nodes[i].form.sliderMin)
        let stepRatio = if nodes[i].form.sliderStep > 0.0001'f32: max(0.05'f32, nodes[i].form.sliderStep / span) else: 0.05'f32
        let stepDelta = if keyEv.keyAction == kaRight: stepRatio else: -stepRatio
        if quantizeSliderValue(nodes[i], sliderRatio(nodes[i]) + stepDelta):
          events.add(UiEvent(kind: evChange, targetId: nodes[i].id, rowIndex: int32(round(sliderRatio(nodes[i]) * 1000.0'f32))))
          result = true

  var clickIds: seq[string] = @[]
  for ev in events:
    if ev.kind == evClick: clickIds.add(ev.targetId)
  for cid in clickIds:
    let idx = findNodeIndex(nodes, cid)
    if idx < 0: continue
    case nodes[idx].kind
    of nkCheckbox:
      nodes[idx].form.checked = not nodes[idx].form.checked
      events.add(UiEvent(kind: evChange, targetId: nodes[idx].id, rowIndex: if nodes[idx].form.checked: 1'i32 else: 0'i32))
      result = true
    of nkRadio:
      let grp = nodes[idx].form.radioGroup
      if grp.len > 0:
        for j in 0 .. nodes.high:
          if j != idx and nodes[j].kind == nkRadio and nodes[j].form.radioGroup == grp:
            nodes[j].form.checked = false
      nodes[idx].form.checked = true
      events.add(UiEvent(kind: evChange, targetId: nodes[idx].id, rowIndex: 1'i32))
      result = true
    of nkSelect:
      let nextOpen = not nodes[idx].form.open
      for j in 0 .. nodes.high:
        if nodes[j].kind == nkSelect: nodes[j].form.open = false
      nodes[idx].form.open = nextOpen
      result = true
    of nkPanel, nkButton, nkTextInput, nkViewport, nkTextArea, nkRichText, nkTable, nkSlider:
      discard

proc emitFormWidgetDrawCmds*(node: InteractiveNode; style: VisualStyle; state: UiInputState;
                              effOpacity: float32; measure: TextMeasurer; cmds: var seq[DrawCmd]) =
  let accent = if node.form.accentColor.a > 0'u8: node.form.accentColor else: Color(r: 16'u8, g: 185'u8, b: 129'u8, a: 255'u8)
  let accCol = scAlpha(accent, effOpacity)
  let txtCol = scAlpha(style.textColor, effOpacity)
  let brdCol = scAlpha(style.borderColor, effOpacity)
  case node.kind
  of nkCheckbox, nkRadio:
    let boxS = 18.0'f32
    let bx = node.rect.x + style.padding.left
    let by = node.rect.y + max(0.0'f32, (node.rect.h - boxS) * 0.5'f32)
    let isRadio = node.kind == nkRadio
    let fallbackBrd = Color(r: txtCol.r, g: txtCol.g, b: txtCol.b, a: 150'u8)
    let boxBrd = if node.form.checked: accCol elif brdCol.a >= 20'u8: brdCol else: scAlpha(fallbackBrd, effOpacity)
    let boxFill = if node.form.checked and not isRadio: accCol else: scAlpha(style.bgColor, effOpacity)
    cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: bx, y: by, w: boxS, h: boxS),
                     fillColor: boxFill, borderColor: boxBrd,
                     borderWidth: 1.5'f32, radius: if isRadio: boxS * 0.5'f32 else: 4.0'f32))
    if node.form.checked:
      if isRadio:
        cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: bx + 5.0'f32, y: by + 5.0'f32, w: 8.0'f32, h: 8.0'f32),
                         fillColor: accCol, borderColor: TransColor, borderWidth: 0.0'f32, radius: 4.0'f32))
      else:
        cmds.add(DrawCmd(kind: cmdPath, points: @[bx + 4.0'f32, by + 9.0'f32, bx + 7.5'f32, by + 13.0'f32, bx + 14.0'f32, by + 5.0'f32],
                         closed: false, pathFillColor: TransColor,
                         strokeColor: scAlpha(Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 255'u8), effOpacity),
                         strokeWidth: 2.2'f32))
    let lx = bx + boxS + 8.0'f32
    let avail = max(1.0'f32, node.rect.x + node.rect.w - lx - style.padding.right)
    let fit = fitTextToWidth(node.displayText, avail, style.fontSize, style.fontWeight, node.overflowPolicy, node.minFontSize, measure)
    if fit.fittedText.len > 0:
      cmds.add(DrawCmd(kind: cmdText, x: lx, y: node.rect.y + max(0.0'f32, (node.rect.h - style.lineHeight) * 0.5'f32),
                       lineHeight: style.lineHeight, text: fit.fittedText, fontSize: fit.fittedFontSize, fontWeight: style.fontWeight, color: txtCol))
  of nkSlider:
    let padX = 10.0'f32
    let trackW = max(16.0'f32, node.rect.w - padX * 2.0'f32)
    let tx = node.rect.x + padX
    let ty = node.rect.y + node.rect.h * 0.5'f32 - 3.0'f32
    let r = sliderRatio(node)
    cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: tx, y: ty, w: trackW, h: 6.0'f32),
                     fillColor: scAlpha(style.bgColor, effOpacity), borderColor: brdCol, borderWidth: 1.0'f32, radius: 3.0'f32))
    let fillW = max(4.0'f32, trackW * r)
    cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: tx, y: ty, w: fillW, h: 6.0'f32),
                     fillColor: accCol, borderColor: TransColor, borderWidth: 0.0'f32, radius: 3.0'f32))
    let kx = tx + trackW * r - 8.0'f32
    let ky = node.rect.y + node.rect.h * 0.5'f32 - 8.0'f32
    let knobBrd = if state.hoveredId == node.id or node.form.draggingSlider or brdCol.a < 20'u8: accCol
                  elif int(txtCol.r) * 299 + int(txtCol.g) * 587 + int(txtCol.b) * 114 < 128000: txtCol
                  else: brdCol
    cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: kx, y: ky, w: 16.0'f32, h: 16.0'f32),
                     fillColor: scAlpha(Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 255'u8), effOpacity),
                     borderColor: knobBrd, borderWidth: 2.0'f32, radius: 8.0'f32))
  of nkSelect:
    cmds.add(DrawCmd(kind: cmdRect, rect: node.rect, fillColor: scAlpha(style.bgColor, effOpacity),
                     borderColor: if node.form.open: accCol else: brdCol,
                     borderWidth: max(1.0'f32, style.borderWidth), radius: style.radius))
    let label =
      if node.form.selectedIndex >= 0 and int(node.form.selectedIndex) < node.form.options.len:
        node.form.options[int(node.form.selectedIndex)]
      else: node.displayText
    let avail = max(1.0'f32, node.rect.w - style.padding.left - 28.0'f32)
    let fit = fitTextToWidth(label, avail, style.fontSize, style.fontWeight, node.overflowPolicy, node.minFontSize, measure)
    if fit.fittedText.len > 0:
      cmds.add(DrawCmd(kind: cmdText, x: node.rect.x + style.padding.left,
                       y: node.rect.y + max(0.0'f32, (node.rect.h - style.lineHeight) * 0.5'f32),
                       lineHeight: style.lineHeight, text: fit.fittedText, fontSize: fit.fittedFontSize, fontWeight: style.fontWeight, color: txtCol))
    let cx = node.rect.x + node.rect.w - 18.0'f32
    let cy = node.rect.y + node.rect.h * 0.5'f32 - 2.0'f32
    cmds.add(DrawCmd(kind: cmdPath, points: @[cx, cy, cx + 4.5'f32, cy + 5.0'f32, cx + 9.0'f32, cy],
                     closed: false, pathFillColor: TransColor, strokeColor: txtCol, strokeWidth: 1.8'f32))
  of nkPanel, nkButton, nkTextInput, nkViewport, nkTextArea, nkRichText, nkTable:
    discard

proc emitSelectPopupDrawCmds*(node: InteractiveNode; style: VisualStyle; state: UiInputState;
                                effOpacity: float32; measure: TextMeasurer;
                                maxWinH: float32; cmds: var seq[DrawCmd]) =
  if node.kind != nkSelect or not node.form.open or not node.visible or node.form.options.len == 0: return
  let popR = selectPopupRect(node, maxWinH)
  let accCol = scAlpha(if node.form.accentColor.a > 0'u8: node.form.accentColor else: Color(r: 16'u8, g: 185'u8, b: 129'u8, a: 255'u8), effOpacity)
  let bgLum = int(style.bgColor.r) * 299 + int(style.bgColor.g) * 587 + int(style.bgColor.b) * 114
  let txtLum = int(style.textColor.r) * 299 + int(style.textColor.g) * 587 + int(style.textColor.b) * 114
  let isLightBg = if style.bgColor.a > 128'u8: bgLum > 128000 else: txtLum < 128000
  let popBg = if isLightBg: Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 252'u8) else: Color(r: 15'u8, g: 23'u8, b: 42'u8, a: 252'u8)
  let selBg = if isLightBg: Color(r: 209'u8, g: 250'u8, b: 229'u8, a: 245'u8) else: Color(r: 6'u8, g: 78'u8, b: 59'u8, a: 235'u8)
  let hovBg = if isLightBg: Color(r: 241'u8, g: 245'u8, b: 249'u8, a: 245'u8) else: Color(r: 30'u8, g: 41'u8, b: 59'u8, a: 235'u8)
  cmds.add(DrawCmd(kind: cmdRect, rect: popR, fillColor: scAlpha(popBg, effOpacity),
                   borderColor: accCol, borderWidth: 1.0'f32, radius: max(4.0'f32, style.radius)))
  cmds.add(DrawCmd(kind: cmdClipPush, clipRect: popR))
  for oi, opt in node.form.options:
    let oy = popR.y + float32(oi) * OptionRowHeight
    let orRect = Rect(x: popR.x, y: oy, w: popR.w, h: OptionRowHeight)
    let hov = rectContains(orRect, state.mouseX, state.mouseY)
    if int32(oi) == node.form.selectedIndex or hov:
      let fill = if int32(oi) == node.form.selectedIndex: scAlpha(selBg, effOpacity) else: scAlpha(hovBg, effOpacity)
      cmds.add(DrawCmd(kind: cmdRect, rect: orRect, fillColor: fill, borderColor: TransColor, borderWidth: 0.0'f32, radius: 0.0'f32))
    let fit = fitTextToWidth(opt, max(1.0'f32, popR.w - 20.0'f32), style.fontSize, style.fontWeight, opEllipsis, 10.0'f32, measure)
    if fit.fittedText.len > 0:
      cmds.add(DrawCmd(kind: cmdText, x: popR.x + 10.0'f32, y: oy + max(0.0'f32, (OptionRowHeight - style.lineHeight) * 0.5'f32),
                       lineHeight: style.lineHeight, text: fit.fittedText, fontSize: fit.fittedFontSize, fontWeight: style.fontWeight,
                       color: scAlpha(style.textColor, effOpacity)))
  cmds.add(DrawCmd(kind: cmdClipPop))
