## Pure CSS Grid track sizing & explicit span layout solver (zero C dependencies).
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 10 & spec/ir_schema_v2.json.

import contracts/[geometry, layout_types, nodes]

proc resolveTrackSizes*(tracks: openArray[GridTrack]; totalSpace, gap, fallbackAuto: float32): seq[float32] =
  ## Resolves px, percent, auto, and fr track sizes inside totalSpace.
  if tracks.len == 0:
    return @[max(0.0'f32, totalSpace)]
  let gapTotal = gap * float32(max(0, tracks.len - 1))
  let avail = max(0.0'f32, totalSpace - gapTotal)
  var sizes = newSeq[float32](tracks.len)
  var used = 0.0'f32
  var totalFr = 0.0'f32

  for i, tr in tracks:
    case tr.kind
    of gtkPx:
      sizes[i] = tr.value
      used += tr.value
    of gtkPercent:
      sizes[i] = avail * (tr.value * 0.01'f32)
      used += sizes[i]
    of gtkAuto:
      sizes[i] = fallbackAuto
      used += fallbackAuto
    of gtkFr:
      totalFr += tr.value

  let rem = max(0.0'f32, avail - used)
  if totalFr > 0.0001'f32:
    for i, tr in tracks:
      case tr.kind
      of gtkFr: sizes[i] = rem * (tr.value / totalFr)
      of gtkPx, gtkPercent, gtkAuto: discard
  result = sizes

proc solveGridContainer*(nodes: var openArray[InteractiveNode]; containerIdx: int;
                         childIndices: openArray[int]) =
  ## Places visible grid children into resolved column/row tracks honoring spans and alignment.
  let parent = nodes[containerIdx]
  let lay = parent.layout
  let pad = parent.styleNormal.padding
  let innerX = parent.rect.x + pad.left
  let innerY = parent.rect.y + pad.top
  let innerW = max(0.0'f32, parent.rect.w - pad.left - pad.right)
  let innerH = max(0.0'f32, parent.rect.h - pad.top - pad.bottom)

  let colTracks =
    if lay.gridCols.len > 0: lay.gridCols
    else: @[GridTrack(kind: gtkFr, value: 1.0'f32)]
  let nCols = colTracks.len
  let colW = resolveTrackSizes(colTracks, innerW, lay.columnGap, 80.0'f32)

  var visChildren: seq[int] = @[]
  for idx in childIndices:
    if nodes[idx].visible:
      visChildren.add(idx)

  var occ: seq[seq[bool]] = @[]
  proc isOccupied(r, c: int): bool =
    r < occ.len and c < occ[r].len and occ[r][c]
  proc markOccupied(r, c, rs, cs: int) =
    while occ.len < r + rs:
      occ.add(newSeq[bool](nCols))
    for rr in r ..< (r + rs):
      for cc in c ..< min(nCols, c + cs):
        occ[rr][cc] = true

  var placements = newSeq[tuple[nodeIdx, col, row, cSpan, rSpan: int]](visChildren.len)
  var maxRow = 0
  for i, nIdx in visChildren:
    let cs = clamp(int(nodes[nIdx].flexItem.colSpan), 1, nCols)
    let rs = max(1, int(nodes[nIdx].flexItem.rowSpan))
    var placedR = 0
    var placedC = 0
    var found = false
    var r = 0
    while not found:
      for c in 0 .. (nCols - cs):
        var fits = true
        for rr in r ..< (r + rs):
          for cc in c ..< (c + cs):
            if isOccupied(rr, cc):
              fits = false; break
          if not fits: break
        if fits:
          placedR = r; placedC = c; found = true; break
      inc r
    markOccupied(placedR, placedC, rs, cs)
    maxRow = max(maxRow, placedR + rs)
    placements[i] = (nIdx, placedC, placedR, cs, rs)

  var rowH = newSeq[float32](maxRow)
  for r in 0 ..< maxRow:
    if r < lay.gridRows.len:
      case lay.gridRows[r].kind
      of gtkPx: rowH[r] = lay.gridRows[r].value
      of gtkPercent: rowH[r] = innerH * (lay.gridRows[r].value * 0.01'f32)
      of gtkAuto, gtkFr: discard

  for pl in placements:
    if pl.rSpan == 1 and rowH[pl.row] <= 0.0'f32:
      let chH = nodes[pl.nodeIdx].rect.h
      rowH[pl.row] = max(rowH[pl.row], chH)

  for r in 0 ..< maxRow:
    if rowH[r] <= 0.0'f32: rowH[r] = 40.0'f32
  if lay.gridRows.len > 0:
    let frRes = resolveTrackSizes(lay.gridRows, innerH, lay.rowGap, 40.0'f32)
    for r in 0 ..< min(maxRow, frRes.len):
      if lay.gridRows[r].kind == gtkFr:
        rowH[r] = max(rowH[r], frRes[r])

  var colOffsets = newSeq[float32](nCols)
  var xCur = innerX
  for c in 0 ..< nCols:
    colOffsets[c] = xCur
    xCur += colW[c] + lay.columnGap

  var rowOffsets = newSeq[float32](maxRow)
  var yCur = innerY
  for r in 0 ..< maxRow:
    rowOffsets[r] = yCur
    yCur += rowH[r] + lay.rowGap

  for pl in placements:
    var wSpan = lay.columnGap * float32(pl.cSpan - 1)
    for c in pl.col ..< min(nCols, pl.col + pl.cSpan): wSpan += colW[c]
    var hSpan = lay.rowGap * float32(pl.rSpan - 1)
    for r in pl.row ..< min(maxRow, pl.row + pl.rSpan): hSpan += rowH[r]

    let ch = nodes[pl.nodeIdx]
    let minW = max(ch.anchor.minW, ch.flexItem.minW)
    let minH = max(ch.anchor.minH, ch.flexItem.minH)
    var finalW = max(minW, wSpan)
    if ch.flexItem.maxW > 0.0'f32: finalW = min(finalW, max(minW, ch.flexItem.maxW))
    var finalH =
      case lay.alignItems
      of aiStretch: max(minH, hSpan)
      of aiFlexStart, aiFlexEnd, aiCenter: max(minH, ch.rect.h)
    if ch.flexItem.maxH > 0.0'f32: finalH = min(finalH, max(minH, ch.flexItem.maxH))
    var fy = rowOffsets[pl.row]
    case lay.alignItems
    of aiFlexEnd: fy = rowOffsets[pl.row] + max(0.0'f32, hSpan - finalH)
    of aiCenter: fy = rowOffsets[pl.row] + max(0.0'f32, (hSpan - finalH) * 0.5'f32)
    of aiStretch, aiFlexStart: discard
    nodes[pl.nodeIdx].rect = Rect(x: colOffsets[pl.col], y: fy, w: finalW, h: finalH)

  if lay.autoHeight:
    var usedH = pad.top + pad.bottom
    for r in 0 ..< maxRow: usedH += rowH[r]
    if maxRow > 1: usedH += lay.rowGap * float32(maxRow - 1)
    let minCH = max(parent.anchor.minH, parent.flexItem.minH)
    var clampedH = max(minCH, usedH)
    if parent.flexItem.maxH > 0.0'f32: clampedH = min(clampedH, max(minCH, parent.flexItem.maxH))
    nodes[containerIdx].rect.h = clampedH
