## Pure painter's-order DrawCmd stream emitter (zero steady-state allocations).
## Specification: docs/05_INTERACTION_AND_TEXT_ENGINE.md Section 4 & spec/draw_cmd_schema_v1.json.

import std/[math, tables]
import contracts/[animation_types, draw_cmd, events, geometry, i18n_types, nodes, style]
import ./[animator, i18n, interaction, multiline_text, overlay, rich_text,
          text_input, text_utf8, widgets_forms, widgets_table]
import ./draw_viewport {.cyclic.}

const
  TransparentColor = Color(r: 0'u8, g: 0'u8, b: 0'u8, a: 0'u8)

func scaleAlpha*(c: Color; opacity: float32): Color {.inline.} =
  let clamped = clamp(opacity, 0.0'f32, 1.0'f32)
  result = Color(
    r: c.r, g: c.g, b: c.b,
    a: uint8(clamp(int(round(float32(c.a) * clamped)), 0, 255))
  )

func effRadii(style: VisualStyle): CornerRadii {.inline.} =
  if style.hasRadii: style.radii
  else: CornerRadii(topLeft: style.radius, topRight: style.radius,
                    bottomRight: style.radius, bottomLeft: style.radius)

func effEdgeWidths(style: VisualStyle): EdgeInsets {.inline.} =
  if style.hasEdgeBorders: style.edgeWidths
  else: EdgeInsets(top: style.borderWidth, right: style.borderWidth,
                   bottom: style.borderWidth, left: style.borderWidth)

func effEdgeColors(style: VisualStyle; effOpacity: float32): EdgeColors {.inline.} =
  if style.hasEdgeBorders:
    EdgeColors(
      top: scaleAlpha(style.edgeColors.top, effOpacity),
      right: scaleAlpha(style.edgeColors.right, effOpacity),
      bottom: scaleAlpha(style.edgeColors.bottom, effOpacity),
      left: scaleAlpha(style.edgeColors.left, effOpacity)
    )
  else:
    let bc = scaleAlpha(style.borderColor, effOpacity)
    EdgeColors(top: bc, right: bc, bottom: bc, left: bc)

func hasAnyBorder(ew: EdgeInsets; ec: EdgeColors): bool {.inline.} =
  (ew.top > 0.0'f32 and ec.top.a > 0'u8) or
    (ew.right > 0.0'f32 and ec.right.a > 0'u8) or
    (ew.bottom > 0.0'f32 and ec.bottom.a > 0'u8) or
    (ew.left > 0.0'f32 and ec.left.a > 0'u8)

proc scaleGradient(g: GradientSpec; effOpacity: float32): GradientSpec =
  var scaled = newSeqOfCap[GradientStop](g.stops.len)
  for s in g.stops:
    scaled.add(GradientStop(offset: s.offset, color: scaleAlpha(s.color, effOpacity)))
  result = GradientSpec(
    kind: g.kind, angleDeg: g.angleDeg, cx: g.cx, cy: g.cy, stops: scaled
  )

proc emitFlatRect*(rect: Rect; fill: Color; radius = 0.0'f32; cmds: var seq[DrawCmd]) {.inline.} =
  cmds.add(DrawCmd(kind: cmdRect, rect: rect, fillColor: fill,
                   borderColor: TransparentColor, borderWidth: 0.0'f32, radius: radius))

proc emitTextLine*(x, y: float32; style: VisualStyle; text: string; fontSize: float32;
                  color: Color; cmds: var seq[DrawCmd]) {.inline.} =
  cmds.add(DrawCmd(kind: cmdText, x: x, y: y, lineHeight: style.lineHeight,
                   text: text, fontSize: fontSize, fontWeight: style.fontWeight, color: color))

proc emitBoxRect*(rect: Rect; style: VisualStyle; effOpacity: float32; cmds: var seq[DrawCmd]) =
  cmds.add(DrawCmd(
    kind: cmdRect, rect: rect, fillColor: scaleAlpha(style.bgColor, effOpacity),
    borderColor: scaleAlpha(style.borderColor, effOpacity), borderWidth: style.borderWidth,
    radius: style.radius, radii: effRadii(style), hasRadii: style.hasRadii,
    edgeWidths: effEdgeWidths(style), edgeColors: effEdgeColors(style, effOpacity),
    hasEdgeBorders: style.hasEdgeBorders
  ))

proc emitPanelOrButton(node: InteractiveNode; style: VisualStyle;
                       effOpacity: float32; measure: TextMeasurer;
                       cmds: var seq[DrawCmd]) =
  let radii = effRadii(style)
  let ew = effEdgeWidths(style)
  let ec = effEdgeColors(style, effOpacity)

  if style.shadow.color.a > 0'u8:
    let sc = scaleAlpha(style.shadow.color, effOpacity)
    if sc.a > 0'u8:
      cmds.add(DrawCmd(kind: cmdShadow, shadowRect: node.rect, shadowRadii: radii,
        offsetX: style.shadow.offsetX, offsetY: style.shadow.offsetY,
        blurRadius: style.shadow.blurRadius, spreadRadius: style.shadow.spreadRadius,
        shadowColor: sc, inset: style.shadow.inset))

  if style.gradient.kind != gkNone and style.gradient.stops.len >= 2:
    cmds.add(DrawCmd(kind: cmdGradient, gradRect: node.rect, gradRadii: radii,
      gradient: scaleGradient(style.gradient, effOpacity),
      gradEdgeWidths: ew, gradEdgeColors: ec))
  elif scaleAlpha(style.bgColor, effOpacity).a > 0'u8 or hasAnyBorder(ew, ec):
    emitBoxRect(node.rect, style, effOpacity, cmds)

  if node.imageId.len > 0:
    let tintAlpha = uint8(clamp(int(round(255.0'f32 * clamp(effOpacity, 0.0'f32, 1.0'f32))), 0, 255))
    cmds.add(DrawCmd(kind: cmdImage, imageRect: node.rect, imageRadii: radii, imageId: node.imageId,
      tint: Color(r: 255'u8, g: 255'u8, b: 255'u8, a: tintAlpha)))

  for op in node.svgPaths:
    if op.points.len >= 4:
      var worldPts = newSeqOfCap[float32](op.points.len)
      var pi = 0
      while pi + 1 < op.points.len:
        worldPts.add(node.rect.x + op.points[pi] * node.rect.w)
        worldPts.add(node.rect.y + op.points[pi + 1] * node.rect.h)
        pi += 2
      cmds.add(DrawCmd(kind: cmdPath, points: worldPts, closed: op.closed,
        pathFillColor: scaleAlpha(op.fillColor, effOpacity),
        strokeColor: scaleAlpha(op.strokeColor, effOpacity), strokeWidth: op.strokeWidth))

  let label = if node.displayText.len > 0: node.displayText else: node.text
  if label.len == 0:
    return

  let contentX = node.rect.x + style.padding.left
  let contentW = max(0.0'f32, node.rect.w - style.padding.left - style.padding.right)
  if node.wrappedText:
    # Phase 17: word-wrap the label across the rect width, one cmdText per line.
    let wLines = wrapTextLines(label, max(8.0'f32, contentW), style.fontSize, style.fontWeight, true, measure)
    let baseY = node.rect.y + style.padding.top
    for li, wline in wLines:
      let lw = measure(wline.text, style.fontSize, style.fontWeight)
      var lx = contentX
      case style.textAlign
      of taLeft: lx = contentX
      of taCenter: lx = contentX + max(0.0'f32, (contentW - lw) * 0.5'f32)
      of taRight: lx = contentX + max(0.0'f32, contentW - lw)
      if wline.text.len > 0:
        emitTextLine(lx, baseY + float32(li) * style.lineHeight, style, wline.text,
                     style.fontSize, scaleAlpha(style.textColor, effOpacity), cmds)
    return
  let (fitted, fittedSize, needsClip) = fitTextToWidth(
    label, contentW, style.fontSize, style.fontWeight,
    node.overflowPolicy, node.minFontSize, measure
  )
  let measuredW = measure(fitted, fittedSize, style.fontWeight)
  var textX = contentX
  case style.textAlign
  of taLeft:
    textX = contentX
  of taCenter:
    textX = contentX + max(0.0'f32, (contentW - measuredW) * 0.5'f32)
  of taRight:
    textX = contentX + max(0.0'f32, contentW - measuredW)

  var textY = node.rect.y
  case node.textVAlign
  of tvCenter:
    textY = node.rect.y + (node.rect.h - style.lineHeight) * 0.5'f32
  of tvTop:
    textY = node.rect.y + style.padding.top

  if needsClip:
    cmds.add(DrawCmd(kind: cmdClipPush, clipRect: Rect(
      x: contentX, y: node.rect.y, w: contentW, h: node.rect.h
    )))
  if fitted.len > 0:
    emitTextLine(textX, textY, style, fitted, fittedSize, scaleAlpha(style.textColor, effOpacity), cmds)
  if needsClip:
    cmds.add(DrawCmd(kind: cmdClipPop))

proc emitTextInput(node: var InteractiveNode; state: UiInputState;
                   style: VisualStyle; effOpacity: float32;
                   measure: TextMeasurer; cmds: var seq[DrawCmd]) =
  emitBoxRect(node.rect, style, effOpacity, cmds)
  let effText = scaleAlpha(style.textColor, effOpacity)

  let contentX = node.rect.x + style.padding.left
  let contentW = max(0.0'f32, node.rect.w - style.padding.left - style.padding.right)
  let caretPrefix = runeSlice(node.text, 0'i32, node.caretRuneIdx)
  let caretPx = measure(caretPrefix, style.fontSize, style.fontWeight)
  if caretPx - node.scrollOffsetX > contentW:
    node.scrollOffsetX = caretPx - contentW
  elif caretPx - node.scrollOffsetX < 0.0'f32:
    node.scrollOffsetX = caretPx
  node.scrollOffsetX = max(0.0'f32, node.scrollOffsetX)

  cmds.add(DrawCmd(kind: cmdClipPush, clipRect: Rect(
    x: contentX, y: node.rect.y, w: contentW, h: node.rect.h
  )))

  let isFocused = (state.focusedId == node.id) and not node.disabled
  if isFocused and node.hasSelection():
    let (sRune, eRune) = node.selectionRange()
    let startPx = measure(runeSlice(node.text, 0'i32, sRune), style.fontSize, style.fontWeight)
    let endPx = measure(runeSlice(node.text, 0'i32, eRune), style.fontSize, style.fontWeight)
    emitFlatRect(Rect(x: contentX + startPx - node.scrollOffsetX, y: node.rect.y + 5.0'f32,
                      w: max(2.0'f32, endPx - startPx), h: max(2.0'f32, node.rect.h - 10.0'f32)),
                 scaleAlpha(style.selectionColor, effOpacity), 2.0'f32, cmds)

  let textY =
    case node.textVAlign
    of tvCenter: node.rect.y + (node.rect.h - style.lineHeight) * 0.5'f32
    of tvTop: node.rect.y + style.padding.top

  if node.text.len > 0:
    emitTextLine(contentX - node.scrollOffsetX, textY, style, node.text, style.fontSize, effText, cmds)
  else:
    let ph = if node.displayPlaceholder.len > 0: node.displayPlaceholder else: node.placeholder
    if ph.len > 0:
      emitTextLine(contentX, textY, style, ph, style.fontSize, scaleAlpha(node.placeholderColor, effOpacity), cmds)

  if isFocused and state.caretVisible:
    emitFlatRect(Rect(x: contentX + caretPx - node.scrollOffsetX, y: node.rect.y + 6.0'f32,
                      w: 1.5'f32, h: max(2.0'f32, node.rect.h - 12.0'f32)),
                 effText, 0.0'f32, cmds)

  cmds.add(DrawCmd(kind: cmdClipPop))


proc emitSingleNode(screen: var ScreenIR; i: int; state: UiInputState;
                    listRows: Table[string, seq[string]]; animator: AnimatorState;
                    measure: TextMeasurer; cmds: var seq[DrawCmd]) =
  if not isAncestorTreeVisible(screen.nodes, i):
    return
  let rm = resolveNodeMotion(animator, screen, i, state)
  if not rm.visible:
    return
  var clipIds: seq[string] = @[]
  var cid = screen.nodes[i].parentClipId
  var hops = 0
  while cid.len > 0 and hops <= screen.nodes.len:
    let ancIdx = findNodeIndex(screen.nodes, cid)
    if ancIdx < 0: return
    let ancRm = resolveNodeMotion(animator, screen, ancIdx, state)
    if not ancRm.visible: return
    clipIds.add(cid)
    cid = screen.nodes[ancIdx].parentClipId
    inc hops
  for ci in countdown(clipIds.high, 0):
    let ancIdx = findNodeIndex(screen.nodes, clipIds[ci])
    let ancRm = resolveNodeMotion(animator, screen, ancIdx, state)
    cmds.add(DrawCmd(kind: cmdClipPush, clipRect: ancRm.rect))

  let savedRect = screen.nodes[i].rect
  screen.nodes[i].rect = rm.rect
  case screen.nodes[i].kind
  of nkPanel, nkButton:
    emitPanelOrButton(screen.nodes[i], rm.style, rm.effOpacity, measure, cmds)
  of nkTextInput:
    emitTextInput(screen.nodes[i], state, rm.style, rm.effOpacity, measure, cmds)
  of nkViewport:
    if screen.nodes[i].id in listRows:
      emitViewport(screen.nodes[i], rm.style, rm.effOpacity, listRows[screen.nodes[i].id], measure, cmds)
    else:
      let emptyRows: seq[string] = @[]
      emitViewport(screen.nodes[i], rm.style, rm.effOpacity, emptyRows, measure, cmds)
  of nkTextArea:
    emitTextAreaDrawCmds(screen.nodes[i], state, rm.style, rm.effOpacity, measure, cmds)
  of nkRichText:
    emitRichTextDrawCmds(screen.nodes[i], rm.style, screen.direction, rm.effOpacity, measure, cmds)
  of nkTable:
    emitTableDrawCmds(screen.nodes[i], rm.style, rm.effOpacity, measure, cmds)
  of nkCheckbox, nkRadio, nkSelect, nkSlider:
    emitFormWidgetDrawCmds(screen.nodes[i], rm.style, state, rm.effOpacity, measure, cmds)
  screen.nodes[i].rect = savedRect
  for _ in 0 ..< clipIds.len:
    cmds.add(DrawCmd(kind: cmdClipPop))

proc backdropSize(screen: ScreenIR; wOverride, hOverride: float32): tuple[w, h: float32] =
  var bw = if wOverride > 0.0'f32: wOverride else: screen.refW1
  var bh = if hOverride > 0.0'f32: hOverride else: screen.refH1
  if wOverride <= 0.0'f32 or hOverride <= 0.0'f32:
    for n in screen.nodes:
      bw = max(bw, n.rect.x + n.rect.w)
      bh = max(bh, n.rect.y + n.rect.h)
  result = (bw, bh)

proc buildFrameDrawCmds*(screen: var ScreenIR; state: UiInputState;
                         listRows: Table[string, seq[string]];
                         animator: AnimatorState; overlays: OverlayState;
                         measure: TextMeasurer; cmds: var seq[DrawCmd];
                         viewportW = 0.0'f32; viewportH = 0.0'f32) =
  ## Rebuilds painter's-order DrawCmds with transitions, @keyframes, transforms, and overlays.
  cmds.setLen(0)
  for i in 0 .. screen.nodes.high:
    if rootOverlayForNode(screen.nodes, i).len == 0:
      emitSingleNode(screen, i, state, listRows, animator, measure, cmds)

  var drawOverlays = overlays.openIds
  for i in 0 .. screen.nodes.high:
    let n = screen.nodes[i]
    if n.overlay.kind != okNone and n.id notin drawOverlays:
      if i < animator.tracks.len and animator.tracks[i].overlayProg.curVal > 0.002'f32:
        drawOverlays.add(n.id)

  let (bdW, bdH) = backdropSize(screen, viewportW, viewportH)
  for ovId in drawOverlays:
    let ovIdx = findNodeIndex(screen.nodes, ovId)
    if ovIdx < 0: continue
    let ov = screen.nodes[ovIdx].overlay
    let prog =
      if ovIdx < animator.tracks.len: animator.tracks[ovIdx].overlayProg.curVal
      else: 1.0'f32
    if ov.backdropColor.a > 0'u8 and prog > 0.002'f32:
      cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: 0.0'f32, y: 0.0'f32, w: bdW, h: bdH),
        fillColor: scaleAlpha(ov.backdropColor, prog), borderColor: TransparentColor, borderWidth: 0.0'f32, radius: 0.0'f32))
    for i in 0 .. screen.nodes.high:
      if rootOverlayForNode(screen.nodes, i) == ovId:
        emitSingleNode(screen, i, state, listRows, animator, measure, cmds)
  let effWinH = if viewportH > 0.0'f32: viewportH else: screen.refH1
  for i in 0 .. screen.nodes.high:
    if screen.nodes[i].kind == nkSelect and screen.nodes[i].form.open and isAncestorTreeVisible(screen.nodes, i):
      let rm = resolveNodeMotion(animator, screen, i, state)
      if rm.visible:
        emitSelectPopupDrawCmds(screen.nodes[i], rm.style, state, rm.effOpacity, measure, effWinH, cmds)

proc buildFrameDrawCmds*(screen: var ScreenIR; state: UiInputState;
                         listRows: Table[string, seq[string]];
                         measure: TextMeasurer; cmds: var seq[DrawCmd];
                         viewportW = 0.0'f32; viewportH = 0.0'f32) =
  ## Rebuilds painter's-order DrawCmds into reusable buffer cmds (backward-compatible entrypoint).
  let emptyAnim = AnimatorState()
  let ov = initOverlays(screen)
  buildFrameDrawCmds(screen, state, listRows, emptyAnim, ov, measure, cmds, viewportW, viewportH)
