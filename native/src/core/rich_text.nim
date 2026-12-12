## Rich inline typography engine (<b>, <i>, <code>, <a> links) with word wrapping & BiDi.
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 9 & spec/ir_schema_v2.json.

import std/[math, unicode]
import contracts/[draw_cmd, geometry, i18n_types, nodes, style, typography_types]
import ./bidi

type
  RichFragment* = object
    rect*: Rect
    spanIdx*: int32
    text*: string
    bold*: bool
    italic*: bool
    code*: bool
    underline*: bool
    href*: string
    color*: Color
    bgColor*: Color
    hasBgColor*: bool
    fontSize*: float32

func scaleAlphaRt(c: Color; opacity: float32): Color {.inline.} =
  Color(r: c.r, g: c.g, b: c.b,
        a: uint8(clamp(int(round(float32(c.a) * clamp(opacity, 0.0'f32, 1.0'f32))), 0, 255)))

func hasRichLinks*(node: InteractiveNode): bool {.inline.} =
  for sp in node.spans:
    if sp.href.len > 0: return true
  result = false

type
  Token = object
    text: string
    spanIdx: int32
    isNewline: bool
    isSpace: bool
    span: RichSpan

proc tokenizeSpans(spans: openArray[RichSpan]): seq[Token] =
  result = @[]
  for idx, sp in spans:
    var i = 0
    let s = sp.text
    while i < s.len:
      if s[i] == '\n':
        result.add(Token(spanIdx: int32(idx), isNewline: true, span: sp))
        inc i
      elif s[i] == ' ':
        var j = i
        while j < s.len and s[j] == ' ': inc j
        result.add(Token(text: s[i ..< j], spanIdx: int32(idx), isSpace: true, span: sp))
        i = j
      else:
        var j = i
        while j < s.len and s[j] != ' ' and s[j] != '\n': inc j
        result.add(Token(text: s[i ..< j], spanIdx: int32(idx), span: sp))
        i = j

proc layoutRichSpans*(spans: openArray[RichSpan]; box: Rect; style: VisualStyle;
                      dir: LayoutDirection; measure: TextMeasurer): seq[RichFragment] =
  ## Wraps and lays out styled inline spans into positioned fragments inside box.
  result = @[]
  let contentX = box.x + style.padding.left
  let maxW = max(16.0'f32, box.w - style.padding.left - style.padding.right)
  let lh = style.lineHeight
  let tokens = tokenizeSpans(spans)

  var lines: seq[seq[RichFragment]] = @[@[]]
  var lineWidths: seq[float32] = @[0.0'f32]

  for tk in tokens:
    if tk.isNewline:
      lines.add(@[])
      lineWidths.add(0.0'f32)
      continue
    if tk.isSpace and lines[^1].len == 0:
      continue
    let fw = if tk.span.bold: max(700'i32, style.fontWeight) else: style.fontWeight
    let padCode = if tk.span.code: 6.0'f32 else: 0.0'f32
    let w = measure(tk.text, style.fontSize, fw) + padCode
    if lines[^1].len > 0 and not tk.isSpace and lineWidths[^1] + w > maxW:
      lines.add(@[])
      lineWidths.add(0.0'f32)
    let col = if tk.span.hasColor: tk.span.color else: style.textColor
    let txtLum = int(style.textColor.r) * 299 + int(style.textColor.g) * 587 + int(style.textColor.b) * 114
    let defCodeBg =
      if txtLum < 128000: Color(r: 226'u8, g: 232'u8, b: 240'u8, a: 255'u8)
      else: Color(r: 36'u8, g: 46'u8, b: 64'u8, a: 255'u8)
    let visText =
      if dir == ldRtl or detectParaDirection(tk.text, dir) == ldRtl:
        reorderBidiLine(tk.text, dir).visualText
      else: tk.text
    lines[^1].add(RichFragment(
      rect: Rect(x: 0.0'f32, y: 0.0'f32, w: w, h: lh),
      spanIdx: tk.spanIdx, text: visText, bold: tk.span.bold, italic: tk.span.italic,
      code: tk.span.code, underline: tk.span.underline or tk.span.href.len > 0,
      href: tk.span.href, color: col,
      bgColor: if tk.span.hasBgColor: tk.span.bgColor else: defCodeBg,
      hasBgColor: tk.span.hasBgColor or tk.span.code,
      fontSize: style.fontSize
    ))
    lineWidths[^1] += w

  var yCursor = box.y + style.padding.top
  for lIdx in 0 ..< lines.len:
    let lw = lineWidths[lIdx]
    let effAlign =
      if dir == ldRtl and style.textAlign == taLeft: taRight
      else: style.textAlign
    var xCursor =
      case effAlign
      of taLeft: contentX
      of taCenter: contentX + max(0.0'f32, (maxW - lw) * 0.5'f32)
      of taRight: contentX + max(0.0'f32, maxW - lw)
    if dir == ldRtl:
      # Reverse outer span order for RTL, while preserving contiguous Latin/LTR run order
      var ordered: seq[RichFragment] = @[]
      var idx = lines[lIdx].high
      while idx >= 0:
        if detectParaDirection(lines[lIdx][idx].text, ldRtl) == ldLtr:
          var startLtr = idx
          while startLtr > 0 and detectParaDirection(lines[lIdx][startLtr - 1].text, ldRtl) == ldLtr:
            dec startLtr
          for k in startLtr .. idx: ordered.add(lines[lIdx][k])
          idx = startLtr - 1
        else:
          ordered.add(lines[lIdx][idx])
          dec idx
      for f in ordered:
        var nf = f
        nf.rect.x = xCursor; nf.rect.y = yCursor
        xCursor += nf.rect.w
        result.add(nf)
    else:
      for i in 0 .. lines[lIdx].high:
        var f = lines[lIdx][i]
        f.rect.x = xCursor
        f.rect.y = yCursor
        xCursor += f.rect.w
        result.add(f)
    yCursor += lh

proc hitTestRichLink*(node: InteractiveNode; style: VisualStyle; dir: LayoutDirection;
                      measure: TextMeasurer; px, py: float32): string =
  ## Returns href string under (px, py) or "" if pointer is not over a link fragment.
  if not hasRichLinks(node):
    return ""
  let frags = layoutRichSpans(node.spans, node.rect, style, dir, measure)
  for f in frags:
    if f.href.len > 0 and px >= f.rect.x and px <= f.rect.x + f.rect.w and
       py >= f.rect.y and py <= f.rect.y + f.rect.h:
      return f.href
  result = ""

proc emitRichTextDrawCmds*(node: InteractiveNode; style: VisualStyle; dir: LayoutDirection;
                           effOpacity: float32; measure: TextMeasurer;
                           cmds: var seq[DrawCmd]) =
  ## Emits DrawCmds for rich inline spans (shadows, gradients, code pills, links, bold/italic text).
  const Trans = Color(r: 0'u8, g: 0'u8, b: 0'u8, a: 0'u8)
  let radii =
    if style.hasRadii: style.radii
    else: CornerRadii(topLeft: style.radius, topRight: style.radius,
                      bottomRight: style.radius, bottomLeft: style.radius)
  let ew =
    if style.hasEdgeBorders: style.edgeWidths
    else: EdgeInsets(top: style.borderWidth, right: style.borderWidth,
                     bottom: style.borderWidth, left: style.borderWidth)
  let ec =
    if style.hasEdgeBorders:
      EdgeColors(
        top: scaleAlphaRt(style.edgeColors.top, effOpacity),
        right: scaleAlphaRt(style.edgeColors.right, effOpacity),
        bottom: scaleAlphaRt(style.edgeColors.bottom, effOpacity),
        left: scaleAlphaRt(style.edgeColors.left, effOpacity)
      )
    else:
      let bc = scaleAlphaRt(style.borderColor, effOpacity)
      EdgeColors(top: bc, right: bc, bottom: bc, left: bc)

  if style.shadow.color.a > 0'u8:
    let sc = scaleAlphaRt(style.shadow.color, effOpacity)
    if sc.a > 0'u8:
      cmds.add(DrawCmd(
        kind: cmdShadow, shadowRect: node.rect, shadowRadii: radii,
        offsetX: style.shadow.offsetX, offsetY: style.shadow.offsetY,
        blurRadius: style.shadow.blurRadius, spreadRadius: style.shadow.spreadRadius,
        shadowColor: sc, inset: style.shadow.inset
      ))

  if style.gradient.kind != gkNone and style.gradient.stops.len >= 2:
    var scaledStops = newSeqOfCap[GradientStop](style.gradient.stops.len)
    for st in style.gradient.stops:
      scaledStops.add(GradientStop(offset: st.offset, color: scaleAlphaRt(st.color, effOpacity)))
    let sg = GradientSpec(kind: style.gradient.kind, angleDeg: style.gradient.angleDeg,
                          cx: style.gradient.cx, cy: style.gradient.cy, stops: scaledStops)
    cmds.add(DrawCmd(kind: cmdGradient, gradRect: node.rect, gradRadii: radii,
                     gradient: sg, gradEdgeWidths: ew, gradEdgeColors: ec))
  else:
    cmds.add(DrawCmd(
      kind: cmdRect, rect: node.rect,
      fillColor: scaleAlphaRt(style.bgColor, effOpacity),
      borderColor: scaleAlphaRt(style.borderColor, effOpacity),
      borderWidth: style.borderWidth, radius: style.radius,
      radii: radii, hasRadii: style.hasRadii,
      edgeWidths: ew, edgeColors: ec, hasEdgeBorders: style.hasEdgeBorders
    ))
  let frags = layoutRichSpans(node.spans, node.rect, style, dir, measure)
  cmds.add(DrawCmd(kind: cmdClipPush, clipRect: node.rect))
  for f in frags:
    if f.hasBgColor and f.text.strip().len > 0:
      let pill = Rect(x: f.rect.x + 1.0'f32, y: f.rect.y + 1.0'f32,
                      w: max(2.0'f32, f.rect.w - 2.0'f32), h: max(2.0'f32, f.rect.h - 2.0'f32))
      cmds.add(DrawCmd(kind: cmdRect, rect: pill, fillColor: scaleAlphaRt(f.bgColor, effOpacity),
                       borderColor: Trans, borderWidth: 0.0'f32, radius: 4.0'f32))
    let fw = if f.bold: max(700'i32, style.fontWeight) else: style.fontWeight
    let textX = if f.code: f.rect.x + 3.0'f32 else: f.rect.x
    cmds.add(DrawCmd(
      kind: cmdText, x: textX, y: f.rect.y, lineHeight: style.lineHeight,
      text: f.text, fontSize: f.fontSize, fontWeight: fw,
      color: scaleAlphaRt(f.color, effOpacity), italic: f.italic, monospace: f.code
    ))
    if f.underline and f.text.strip().len > 0:
      cmds.add(DrawCmd(
        kind: cmdRect,
        rect: Rect(x: f.rect.x, y: f.rect.y + style.lineHeight - 2.0'f32, w: f.rect.w, h: 1.0'f32),
        fillColor: scaleAlphaRt(f.color, effOpacity),
        borderColor: Trans, borderWidth: 0.0'f32, radius: 0.0'f32
      ))
  cmds.add(DrawCmd(kind: cmdClipPop))
