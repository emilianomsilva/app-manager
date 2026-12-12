## Viewport (VirtualList) DrawCmd emission, extracted from draw_builder.nim.
## Layer 2 (core): imports draw_builder helpers + contracts + scene2d/virtual_list ONLY.

import std/math
import contracts/[draw_cmd, geometry, i18n_types, nodes, style]
import ./draw_builder {.cyclic.}
import ./[i18n, scene2d, virtual_list]

proc emitViewport*(node: InteractiveNode; style: VisualStyle;
                  effOpacity: float32; rows: openArray[string];
                  measure: TextMeasurer; cmds: var seq[DrawCmd]) =
  emitBoxRect(node.rect, style, effOpacity, cmds)
  if node.hasScene2d and not node.hasScene3d:
    let pad = 1.0'f32
    let inner = Rect(x: node.rect.x + pad, y: node.rect.y + pad,
                     w: max(1.0'f32, node.rect.w - pad * 2.0'f32),
                     h: max(1.0'f32, node.rect.h - pad * 2.0'f32))
    compileScene2DToDrawCmds(node.scene2d, inner, cmds)
    return

  let vp = node.viewport
  let safeCount = min(node.list.itemCount, int32(rows.len))
  let barW = if vp.scrollbarWidth > 0.0'f32: vp.scrollbarWidth else: ScrollbarWidth
  let barRad = if vp.scrollbarWidth > 0.0'f32: vp.scrollbarRadius else: 3.0'f32
  let metrics = computeVirtualListMetrics(node.rect, vp.rowHeight, safeCount, node.list.scrollY, barW)
  let barReserve = if metrics.hasScrollbar: barW + ScrollbarMarginRight else: 0.0'f32
  let maxTextW = max(0.0'f32, node.rect.w - vp.rowPaddingX * 2.0'f32 - barReserve)
  let effText = scaleAlpha(style.textColor, effOpacity)

  cmds.add(DrawCmd(kind: cmdClipPush, clipRect: node.rect))
  if metrics.lastIdx >= metrics.firstIdx:
    for idx in metrics.firstIdx .. metrics.lastIdx:
      let rowY = node.rect.y + float32(idx) * vp.rowHeight - node.list.scrollY
      let rowRect = Rect(x: node.rect.x, y: rowY, w: node.rect.w, h: vp.rowHeight)
      if idx == node.list.selectedIndex:
        emitFlatRect(rowRect, scaleAlpha(vp.rowSelectedColor, effOpacity), 0.0'f32, cmds)
      elif idx == node.list.hoveredIndex:
        emitFlatRect(rowRect, scaleAlpha(vp.rowHoverColor, effOpacity), 0.0'f32, cmds)
      let (fitted, fittedSize, _) = fitTextToWidth(
        rows[idx], maxTextW, style.fontSize, style.fontWeight,
        opEllipsis, node.minFontSize, measure
      )
      if fitted.len > 0:
        emitTextLine(node.rect.x + vp.rowPaddingX, rowY + (vp.rowHeight - style.lineHeight) * 0.5'f32,
                     style, fitted, fittedSize, effText, cmds)

  if metrics.hasScrollbar:
    if vp.scrollbarTrackColor.a > 0'u8:
      emitFlatRect(metrics.trackRect, scaleAlpha(vp.scrollbarTrackColor, effOpacity), barRad, cmds)
    var thumbCol = vp.scrollbarThumbColor
    if node.list.draggingScrollbar or node.list.scrollbarHovered:
      let d = if int(style.bgColor.r) * 299 + int(style.bgColor.g) * 587 + int(style.bgColor.b) * 114 > 128000: -32 else: 45
      thumbCol = Color(r: uint8(clamp(int(thumbCol.r) + d, 0, 255)), g: uint8(clamp(int(thumbCol.g) + d, 0, 255)), b: uint8(clamp(int(thumbCol.b) + d, 0, 255)), a: 255'u8)
    emitFlatRect(metrics.thumbRect, scaleAlpha(thumbCol, effOpacity), barRad, cmds)
  cmds.add(DrawCmd(kind: cmdClipPop))
