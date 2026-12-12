## Pure Formatted Multi-Column Table Engine (O(visible) rows, sortable headers, aligned cells, scrollbar drag).
## Layer 2 (core): imports contracts/*, i18n, interaction, virtual_list, and std/* ONLY.

import std/[algorithm, math, strutils, unicode]
import contracts/[draw_cmd, events, geometry, i18n_types, nodes, style, widget_types]
import ./[i18n, interaction, virtual_list]

const
  TransColor = Color(r: 0'u8, g: 0'u8, b: 0'u8, a: 0'u8)

proc scaleWidgetAlpha(c: Color; opacity: float32): Color {.inline.} =
  Color(r: c.r, g: c.g, b: c.b,
        a: uint8(clamp(int(round(float32(c.a) * clamp(opacity, 0.0'f32, 1.0'f32))), 0, 255)))

proc tryParseNumericCell(s: string; val: var float64): bool =
  var t = s.strip()
  if t.len == 0: return false
  for pre in ["$", "€", "£"]:
    if t.startsWith(pre): t = t[pre.len .. ^1].strip(); break
  let tl = toLowerAscii(t)
  for suf in ["fps", "deg", "ms", "kb", "mb", "gb", "hz", "px", "%", "s"]:
    if tl.endsWith(suf) and t.len > suf.len:
      t = t[0 ..< (t.len - suf.len)].strip()
      break
  t = t.replace(",", "")
  if t.len == 0 or (t[0] notin {'0'..'9', '+', '-'}): return false
  var dots = 0; var digits = 0
  for idx, ch in t:
    if ch in {'+', '-'}:
      if idx != 0: return false
    elif ch == '.':
      inc dots
      if dots > 1: return false
    elif ch in {'0'..'9'}:
      inc digits
    else:
      return false
  if digits == 0: return false
  try:
    val = parseFloat(t)
    result = classify(val) notin {fcNan, fcInf, fcNegInf}
  except ValueError:
    result = false

proc computeTableColBounds(node: InteractiveNode; barReserve: float32): seq[tuple[x0, w: float32]] =
  let cols = node.table.columns
  if cols.len == 0: return @[]
  let availW = max(1.0'f32, node.rect.w - barReserve)
  var sumSpec = 0.0'f32
  for c in cols: sumSpec += max(1.0'f32, c.width)
  let scale = availW / max(1.0'f32, sumSpec)
  result = newSeqOfCap[tuple[x0, w: float32]](cols.len)
  var curX = node.rect.x
  for i in 0 .. cols.high:
    let cw = if i == cols.high: max(1.0'f32, (node.rect.x + availW) - curX)
             else: max(1.0'f32, cols[i].width * scale)
    result.add((x0: curX, w: cw))
    curX += cw

proc initTableRows*(node: var InteractiveNode; rows: seq[seq[string]]) =
  node.tableState.rows = rows
  let hdrH = max(20.0'f32, node.table.headerHeight)
  let bodyRect = Rect(x: node.rect.x, y: node.rect.y + hdrH,
                      w: node.rect.w, h: max(0.0'f32, node.rect.h - hdrH))
  let m = computeVirtualListMetrics(bodyRect, max(16.0'f32, node.table.rowHeight),
                                    int32(rows.len), node.tableState.scrollY, node.table.scrollbarWidth)
  node.tableState.scrollY = clamp(node.tableState.scrollY, 0.0'f32, m.maxScroll)
  if node.tableState.selectedRow >= int32(rows.len):
    node.tableState.selectedRow = NoRow

proc sortTableByColumn*(node: var InteractiveNode; colIdx: int32) =
  if colIdx < 0'i32 or int(colIdx) >= node.table.columns.len: return
  if node.tableState.sortCol == colIdx:
    node.tableState.sortDescending = not node.tableState.sortDescending
  else:
    node.tableState.sortCol = colIdx
    node.tableState.sortDescending = false
  let desc = node.tableState.sortDescending
  let ci = int(colIdx)
  let hadSel = node.tableState.selectedRow >= 0'i32 and int(node.tableState.selectedRow) < node.tableState.rows.len
  let selRowCopy = if hadSel: node.tableState.rows[int(node.tableState.selectedRow)] else: @[]
  node.tableState.rows.sort(proc (a, b: seq[string]): int =
    let sa = if ci < a.len: a[ci] else: ""
    let sb = if ci < b.len: b[ci] else: ""
    var na, nb: float64 = 0.0
    let isA = tryParseNumericCell(sa, na); let isB = tryParseNumericCell(sb, nb)
    var c =
      if isA and isB: (if na < nb: -1 elif na > nb: 1 else: 0)
      elif isA != isB: (if isA: -1 else: 1)
      else: cmp(toLower(sa), toLower(sb))
    if desc: c = -c
    c
  )
  if hadSel:
    node.tableState.selectedRow = NoRow
    for newIdx, r in node.tableState.rows:
      if r == selRowCopy:
        node.tableState.selectedRow = int32(newIdx); break

proc updateTable*(node: var InteractiveNode; state: UiInputState; events: var seq[UiEvent]) =
  if node.kind != nkTable or node.disabled or not node.visible:
    node.tableState.hoveredRow = NoRow
    node.tableState.scrollbarHovered = false
    if not state.mouseDown: node.tableState.draggingScrollbar = false
    return

  let hdrH = max(20.0'f32, node.table.headerHeight)
  let rowH = max(16.0'f32, node.table.rowHeight)
  let bodyRect = Rect(x: node.rect.x, y: node.rect.y + hdrH,
                      w: node.rect.w, h: max(0.0'f32, node.rect.h - hdrH))
  let count = int32(node.tableState.rows.len)
  var m = computeVirtualListMetrics(bodyRect, rowH, count, node.tableState.scrollY, node.table.scrollbarWidth)
  node.tableState.scrollY = clamp(node.tableState.scrollY, 0.0'f32, m.maxScroll)

  let blocked = state.hoveredId.len > 0 and state.hoveredId != node.id and not node.tableState.draggingScrollbar
  if blocked:
    node.tableState.hoveredRow = NoRow
    node.tableState.scrollbarHovered = false
    if not state.mouseDown: node.tableState.draggingScrollbar = false
    return

  let inBox = rectContains(node.rect, state.mouseX, state.mouseY)
  if inBox and abs(state.wheelDeltaY) > 0.001'f32:
    node.tableState.scrollY = clamp(node.tableState.scrollY - state.wheelDeltaY * rowH * WheelLinesPerNotch,
                                    0.0'f32, m.maxScroll)
    m = computeVirtualListMetrics(bodyRect, rowH, count, node.tableState.scrollY, node.table.scrollbarWidth)

  if m.hasScrollbar:
    node.tableState.scrollbarHovered = rectContains(m.trackRect, state.mouseX, state.mouseY) or
                                       rectContains(m.thumbRect, state.mouseX, state.mouseY)
    if state.mouseJustPressed and node.tableState.scrollbarHovered:
      if rectContains(m.thumbRect, state.mouseX, state.mouseY):
        node.tableState.draggingScrollbar = true
        node.tableState.scrollbarGrabOffsetY = state.mouseY - m.thumbRect.y
      else:
        node.tableState.draggingScrollbar = true
        node.tableState.scrollbarGrabOffsetY = m.thumbRect.h * 0.5'f32
  else:
    node.tableState.scrollbarHovered = false
    node.tableState.draggingScrollbar = false

  if node.tableState.draggingScrollbar:
    if state.mouseDown:
      let availSpan = max(1.0'f32, m.trackRect.h - m.thumbRect.h)
      let relTop = clamp(state.mouseY - node.tableState.scrollbarGrabOffsetY - m.trackRect.y, 0.0'f32, availSpan)
      node.tableState.scrollY = clamp((relTop / availSpan) * m.maxScroll, 0.0'f32, m.maxScroll)
    else:
      node.tableState.draggingScrollbar = false
    node.tableState.hoveredRow = NoRow
    return

  if state.mouseJustPressed and inBox and state.mouseY < node.rect.y + hdrH:
    node.tableState.hoveredRow = NoRow
    let barReserve = if m.hasScrollbar: m.trackRect.w + ScrollbarMarginRight + 2.0'f32 else: 0.0'f32
    let colRects = computeTableColBounds(node, barReserve)
    for ci, cr in colRects:
      if state.mouseX >= cr.x0 and state.mouseX <= cr.x0 + cr.w:
        if node.table.columns[ci].sortable:
          sortTableByColumn(node, int32(ci))
          events.add(UiEvent(kind: evChange, targetId: node.id, rowIndex: int32(ci)))
        break
    return

  if rectContains(bodyRect, state.mouseX, state.mouseY) and count > 0'i32 and not node.tableState.scrollbarHovered:
    let rowIdx = int32(floor((node.tableState.scrollY + (state.mouseY - bodyRect.y)) / rowH))
    if rowIdx >= 0'i32 and rowIdx < count:
      node.tableState.hoveredRow = rowIdx
      if state.mouseJustPressed:
        node.tableState.selectedRow = rowIdx
        events.add(UiEvent(kind: evListSelect, targetId: node.id, rowIndex: rowIdx))
    else:
      node.tableState.hoveredRow = NoRow
  else:
    node.tableState.hoveredRow = NoRow

proc emitAlignedCell(text: string; x, y, w, h, padX, fontSize, lineHeight: float32;
                     fontWeight: int32; align: TextAlign; col: Color;
                     measure: TextMeasurer; cmds: var seq[DrawCmd]) =
  if text.len == 0 or w <= padX * 2.0'f32: return
  let avail = max(1.0'f32, w - padX * 2.0'f32)
  let fitted = fitTextToWidth(text, avail, fontSize, fontWeight, opEllipsis, fontSize, measure)
  if fitted.fittedText.len == 0: return
  let tw = measure(fitted.fittedText, fitted.fittedFontSize, fontWeight)
  let tx =
    case align
    of taLeft: x + padX
    of taCenter: x + max(padX, (w - tw) * 0.5'f32)
    of taRight: x + max(padX, w - padX - tw)
  let ty = y + max(0.0'f32, (h - lineHeight) * 0.5'f32)
  cmds.add(DrawCmd(kind: cmdText, x: tx, y: ty, lineHeight: lineHeight, text: fitted.fittedText,
                   fontSize: fitted.fittedFontSize, fontWeight: fontWeight, color: col))

proc emitTableDrawCmds*(node: InteractiveNode; style: VisualStyle; effOpacity: float32;
                        measure: TextMeasurer; cmds: var seq[DrawCmd]) =
  let ts = node.table
  let hdrH = max(20.0'f32, ts.headerHeight)
  let rowH = max(16.0'f32, ts.rowHeight)
  cmds.add(DrawCmd(kind: cmdRect, rect: node.rect,
                   fillColor: scaleWidgetAlpha(style.bgColor, effOpacity),
                   borderColor: scaleWidgetAlpha(style.borderColor, effOpacity),
                   borderWidth: style.borderWidth, radius: style.radius))
  cmds.add(DrawCmd(kind: cmdClipPush, clipRect: node.rect))
  let bodyRect = Rect(x: node.rect.x, y: node.rect.y + hdrH,
                      w: node.rect.w, h: max(0.0'f32, node.rect.h - hdrH))
  let count = int32(node.tableState.rows.len)
  let m = computeVirtualListMetrics(bodyRect, rowH, count, node.tableState.scrollY, ts.scrollbarWidth)
  let barReserve = if m.hasScrollbar: m.trackRect.w + ScrollbarMarginRight + 2.0'f32 else: 0.0'f32
  let colBounds = computeTableColBounds(node, barReserve)
  let gridCol = scaleWidgetAlpha(ts.gridLineColor, effOpacity)

  # 1. Header bar + column titles + sort caret
  cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: node.rect.x, y: node.rect.y, w: node.rect.w, h: hdrH),
                   fillColor: scaleWidgetAlpha(ts.headerBgColor, effOpacity), borderColor: TransColor,
                   borderWidth: 0.0'f32, radius: 0.0'f32))
  let hdrTextCol = scaleWidgetAlpha(ts.headerTextColor, effOpacity)
  let hdrFontSz = max(11.0'f32, style.fontSize)
  let hdrLineH = max(14.0'f32, style.lineHeight)
  for ci, col in ts.columns:
    if ci >= colBounds.len: break
    let cb = colBounds[ci]
    var label = col.title
    if node.tableState.sortCol == int32(ci):
      let caret = if node.tableState.sortDescending: " v" else: " ^"
      let caretW = measure(caret, hdrFontSz, 700'i32)
      let titleAvail = max(1.0'f32, cb.w - ts.cellPaddingX * 2.0'f32 - caretW)
      label = fitTextToWidth(col.title, titleAvail, hdrFontSz, 700'i32, opEllipsis, hdrFontSz, measure).fittedText & caret
    emitAlignedCell(label, cb.x0, node.rect.y, cb.w, hdrH, ts.cellPaddingX,
                    hdrFontSz, hdrLineH, 700'i32, col.align, hdrTextCol, measure, cmds)
    if ci > 0 and gridCol.a > 0'u8:
      cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: cb.x0, y: node.rect.y, w: 1.0'f32, h: hdrH),
                       fillColor: gridCol, borderColor: TransColor, borderWidth: 0.0'f32, radius: 0.0'f32))

  if gridCol.a > 0'u8:
    cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: node.rect.x, y: node.rect.y + hdrH - 1.0'f32, w: node.rect.w, h: 1.0'f32),
                     fillColor: gridCol, borderColor: TransColor, borderWidth: 0.0'f32, radius: 0.0'f32))

  # 2. Clipped virtualized multi-column rows
  if bodyRect.w > 0.0'f32 and bodyRect.h > 0.0'f32:
    cmds.add(DrawCmd(kind: cmdClipPush, clipRect: bodyRect))
    let clampedScroll = clamp(node.tableState.scrollY, 0.0'f32, m.maxScroll)
    let textCol = scaleWidgetAlpha(style.textColor, effOpacity)
    let availRowW = if m.hasScrollbar: max(1.0'f32, bodyRect.w - m.trackRect.w - ScrollbarMarginRight) else: bodyRect.w
    if m.lastIdx >= m.firstIdx:
      for rIdx in m.firstIdx .. m.lastIdx:
        let ry = bodyRect.y + (float32(rIdx) * rowH - clampedScroll)
        let rowBg =
          if rIdx == node.tableState.selectedRow: scaleWidgetAlpha(ts.rowSelectedColor, effOpacity)
          elif rIdx == node.tableState.hoveredRow: scaleWidgetAlpha(ts.rowHoverColor, effOpacity)
          elif (rIdx mod 2) == 0: scaleWidgetAlpha(ts.rowEvenBgColor, effOpacity)
          else: scaleWidgetAlpha(ts.rowOddBgColor, effOpacity)
        if rowBg.a > 0'u8:
          cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: bodyRect.x, y: ry, w: availRowW, h: rowH),
                           fillColor: rowBg, borderColor: TransColor, borderWidth: 0.0'f32, radius: 0.0'f32))
        if gridCol.a > 0'u8:
          cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: bodyRect.x, y: ry + rowH - 1.0'f32, w: availRowW, h: 1.0'f32),
                           fillColor: gridCol, borderColor: TransColor, borderWidth: 0.0'f32, radius: 0.0'f32))
        let rowCells = node.tableState.rows[int(rIdx)]
        for ci, col in ts.columns:
          if ci >= colBounds.len or ci >= rowCells.len: break
          emitAlignedCell(rowCells[ci], colBounds[ci].x0, ry, colBounds[ci].w, rowH, ts.cellPaddingX,
                          style.fontSize, style.lineHeight, style.fontWeight, col.align, textCol, measure, cmds)
    if gridCol.a > 0'u8:
      for ci in 1 ..< colBounds.len:
        cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: colBounds[ci].x0, y: bodyRect.y, w: 1.0'f32, h: bodyRect.h),
                         fillColor: gridCol, borderColor: TransColor, borderWidth: 0.0'f32, radius: 0.0'f32))
    if m.hasScrollbar:
      if ts.scrollbarTrackColor.a > 0'u8:
        cmds.add(DrawCmd(kind: cmdRect, rect: m.trackRect,
                         fillColor: scaleWidgetAlpha(ts.scrollbarTrackColor, effOpacity),
                         borderColor: TransColor, borderWidth: 0.0'f32, radius: ts.scrollbarRadius))
      let barAlpha = if node.tableState.draggingScrollbar or node.tableState.scrollbarHovered: 1.0'f32 else: 0.78'f32
      cmds.add(DrawCmd(kind: cmdRect, rect: m.thumbRect,
                       fillColor: scaleWidgetAlpha(ts.scrollbarThumbColor, effOpacity * barAlpha),
                       borderColor: TransColor, borderWidth: 0.0'f32, radius: ts.scrollbarRadius))
    cmds.add(DrawCmd(kind: cmdClipPop))
  cmds.add(DrawCmd(kind: cmdClipPop))
