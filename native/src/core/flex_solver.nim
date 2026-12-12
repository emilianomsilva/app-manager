## Pure Flexbox + Hybrid Anchor/Grid/Breakpoint runtime layout solver (zero C dependencies).
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 10 & spec/conformance/test_flex_solver_v2.json.

import std/algorithm
import contracts/[geometry, layout_types, nodes]
import ./[anchor_solver, breakpoint_solver, grid_solver]

export breakpoint_solver, grid_solver

func isRowDir(d: FlexDirection): bool {.inline.} = d in {fdRow, fdRowReverse}
func isReverseDir(d: FlexDirection): bool {.inline.} = d in {fdRowReverse, fdColumnReverse}

func clampDim(v, minV, maxV: float32): float32 {.inline.} =
  var res = max(minV, v)
  if maxV > 0.0'f32: res = min(res, maxV)
  res

proc solveFlexContainer*(nodes: var openArray[InteractiveNode]; containerIdx: int;
                         childIndices: openArray[int]) =
  ## Executes CSS Flexbox layout (direction, wrap, grow/shrink, justify, align, autoHeight).
  let parent = nodes[containerIdx]
  let lay = parent.layout
  let pad = parent.styleNormal.padding
  let innerX = parent.rect.x + pad.left
  let innerY = parent.rect.y + pad.top
  let innerW = max(0.0'f32, parent.rect.w - pad.left - pad.right)
  let innerH = max(0.0'f32, parent.rect.h - pad.top - pad.bottom)
  let rowAxis = isRowDir(lay.flexDirection)
  let rev = isReverseDir(lay.flexDirection)
  let mainSize = if rowAxis: innerW else: innerH
  let crossSize = if rowAxis: innerH else: innerW
  let mainGap = if rowAxis: lay.columnGap else: lay.rowGap
  let crossGap = if rowAxis: lay.rowGap else: lay.columnGap

  var visPairs: seq[tuple[order: int32; idx: int]] = @[]
  for idx in childIndices:
    if nodes[idx].visible: visPairs.add((nodes[idx].flexItem.order, idx))
  if visPairs.len == 0:
    if lay.autoHeight:
      nodes[containerIdx].rect.h = max(parent.anchor.minH, pad.top + pad.bottom)
    return
  visPairs.sort()
  var vis = newSeqOfCap[int](visPairs.len)
  for p in visPairs: vis.add(p.idx)

  type ItemMeasure = object
    idx: int
    baseMain, baseCross, mainSz, crossSz: float32
    frozen: bool

  var items = newSeqOfCap[ItemMeasure](vis.len)
  for nIdx in vis:
    let ch = nodes[nIdx]
    let fi = ch.flexItem
    let defMain = if rowAxis: ch.rect.w else: ch.rect.h
    let minM = if rowAxis: max(ch.anchor.minW, fi.minW) else: max(ch.anchor.minH, fi.minH)
    let maxM = if rowAxis: fi.maxW else: fi.maxH
    let rawBase = if fi.basis >= 0.0'f32: max(0.0'f32, fi.basis) else: clampDim(defMain, minM, maxM)
    let bMain =
      if fi.grow == 0.0'f32 and fi.shrink == 0.0'f32: clampDim(rawBase, minM, maxM)
      else: rawBase
    let baseC = if rowAxis: ch.rect.h else: ch.rect.w
    items.add(ItemMeasure(idx: nIdx, baseMain: bMain, baseCross: baseC,
                          mainSz: bMain, frozen: fi.grow == 0.0'f32 and fi.shrink == 0.0'f32))

  var lines: seq[seq[int]] = @[@[]]
  var lineMainSum = 0.0'f32
  for i in 0 .. items.high:
    let addGap = if lines[^1].len > 0: mainGap else: 0.0'f32
    let ch = nodes[items[i].idx]
    let fi = ch.flexItem
    let minM = if rowAxis: max(ch.anchor.minW, fi.minW) else: max(ch.anchor.minH, fi.minH)
    let wrapSz = max(items[i].baseMain, minM)
    if lay.flexWrap == fwWrap and lines[^1].len > 0 and
       lineMainSum + addGap + wrapSz > mainSize + 0.01'f32:
      lines.add(@[i])
      lineMainSum = wrapSz
    else:
      lines[^1].add(i)
      lineMainSum += addGap + wrapSz

  var lineCrossSizes = newSeq[float32](lines.len)
  var crossCursor = 0.0'f32
  for lIdx in 0 .. lines.high:
    let ln = lines[lIdx]
    let gaps = mainGap * float32(max(0, ln.len - 1))
    let indefiniteMain = (not rowAxis) and lay.autoHeight
    # Iterative CSS Flexbox 9.7 freeze loop for min/max bounds
    for _ in 0 .. ln.len:
      var usedFixed = gaps
      var sumBaseFlex = 0.0'f32
      var sumGrow = 0.0'f32
      var sumShrinkW = 0.0'f32
      for ii in ln:
        if items[ii].frozen:
          usedFixed += items[ii].mainSz
        else:
          let chNode = nodes[items[ii].idx]
          let fi = chNode.flexItem
          let autoColChild = (not rowAxis) and chNode.layout.mode != lmNone and chNode.layout.autoHeight
          let effShrink = if autoColChild: 0.0'f32 else: fi.shrink
          sumBaseFlex += items[ii].baseMain
          sumGrow += fi.grow
          sumShrinkW += effShrink * items[ii].baseMain
      let freeSpace = if indefiniteMain: 0.0'f32 else: mainSize - usedFixed - sumBaseFlex
      var newlyFrozen = false
      for ii in ln:
        if items[ii].frozen: continue
        let ch = nodes[items[ii].idx]
        let fi = ch.flexItem
        let autoColChild = (not rowAxis) and ch.layout.mode != lmNone and ch.layout.autoHeight
        let effShrink = if autoColChild: 0.0'f32 else: fi.shrink
        let minM = if rowAxis: max(ch.anchor.minW, fi.minW) else: max(ch.anchor.minH, fi.minH)
        let maxM = if rowAxis: fi.maxW else: fi.maxH
        var sz = items[ii].baseMain
        if freeSpace > 0.0'f32 and sumGrow > 0.0'f32:
          sz += freeSpace * (fi.grow / sumGrow)
        elif freeSpace < 0.0'f32 and sumShrinkW > 0.0'f32:
          sz += freeSpace * ((effShrink * items[ii].baseMain) / sumShrinkW)
        let clamped = clampDim(sz, minM, maxM)
        items[ii].mainSz = clamped
        if indefiniteMain or autoColChild or abs(clamped - sz) > 0.01'f32 or
           (freeSpace >= 0.0'f32 and fi.grow == 0.0'f32) or
           (freeSpace <= 0.0'f32 and effShrink == 0.0'f32):
          items[ii].frozen = true
          newlyFrozen = true
      if not newlyFrozen: break

    var maxCross = 0.0'f32
    let definiteCross = not (rowAxis and lay.autoHeight)
    if lines.len == 1 and definiteCross:
      if lay.alignItems == aiStretch:
        maxCross = crossSize
      else:
        for ii in ln: maxCross = max(maxCross, items[ii].baseCross)
        if lay.flexWrap == fwNowrap:
          maxCross = max(maxCross, crossSize)
    else:
      for ii in ln: maxCross = max(maxCross, items[ii].baseCross)
    lineCrossSizes[lIdx] = maxCross

    var totalLineMain = gaps
    for ii in ln: totalLineMain += items[ii].mainSz
    let spare = max(0.0'f32, mainSize - totalLineMain)
    var mCursor = 0.0'f32
    var stepGap = mainGap
    case lay.justifyContent
    of jcFlexStart: discard
    of jcFlexEnd: mCursor = spare
    of jcCenter: mCursor = spare * 0.5'f32
    of jcSpaceBetween:
      if ln.len > 1: stepGap = mainGap + spare / float32(ln.len - 1)
    of jcSpaceAround:
      let padSide = spare / float32(ln.len * 2)
      mCursor = padSide
      stepGap = mainGap + padSide * 2.0'f32
    of jcSpaceEvenly:
      let slice = spare / float32(ln.len + 1)
      mCursor = slice
      stepGap = mainGap + slice

    var orderedLn = ln
    if rev: orderedLn.reverse()
    for ii in orderedLn:
      let nIdx = items[ii].idx
      let ch = nodes[nIdx]
      let fi = ch.flexItem
      let minC = if rowAxis: max(ch.anchor.minH, fi.minH) else: max(ch.anchor.minW, fi.minW)
      let maxC = if rowAxis: fi.maxH else: fi.maxW
      let cSz =
        case lay.alignItems
        of aiStretch: clampDim(maxCross, minC, maxC)
        of aiFlexStart, aiFlexEnd, aiCenter: clampDim(items[ii].baseCross, minC, maxC)
      var cOff = crossCursor
      case lay.alignItems
      of aiFlexEnd: cOff += max(0.0'f32, maxCross - cSz)
      of aiCenter: cOff += max(0.0'f32, (maxCross - cSz) * 0.5'f32)
      of aiStretch, aiFlexStart: discard

      if rowAxis:
        nodes[nIdx].rect = Rect(x: innerX + mCursor, y: innerY + cOff, w: items[ii].mainSz, h: cSz)
      else:
        nodes[nIdx].rect = Rect(x: innerX + cOff, y: innerY + mCursor, w: cSz, h: items[ii].mainSz)
      mCursor += items[ii].mainSz + stepGap
    crossCursor += maxCross + crossGap

  if lay.autoHeight:
    var parentStretchedH = false
    if parent.parentId.len > 0:
      for pIdx in 0 .. nodes.high:
        if nodes[pIdx].id == parent.parentId and nodes[pIdx].layout.mode == lmFlex and
           isRowDir(nodes[pIdx].layout.flexDirection) and nodes[pIdx].layout.alignItems == aiStretch:
          parentStretchedH = true; break
    if not parentStretchedH:
      var totalH = pad.top + pad.bottom
      if rowAxis:
        for lc in lineCrossSizes: totalH += lc
        if lines.len > 1: totalH += crossGap * float32(lines.len - 1)
      else:
        var mainSpan = mainGap * float32(max(0, vis.len - 1))
        for ii in 0 .. items.high: mainSpan += items[ii].mainSz
        totalH += mainSpan
      nodes[containerIdx].rect.h = clampDim(totalH, max(parent.anchor.minH, parent.flexItem.minH), parent.flexItem.maxH)

proc directChildrenOf(nodes: openArray[InteractiveNode]; containerId: string): seq[int] =
  result = @[]
  for i in 0 .. nodes.high:
    if nodes[i].parentId == containerId:
      result.add(i)

proc solveContainerPass(nodes: var openArray[InteractiveNode]; idx: int; childrenMap: openArray[seq[int]]) =
  case nodes[idx].layout.mode
  of lmFlex: solveFlexContainer(nodes, idx, childrenMap[idx])
  of lmGrid: solveGridContainer(nodes, idx, childrenMap[idx])
  of lmNone: discard

proc collectPostOrder(idx: int; childrenMap: openArray[seq[int]]; nodes: openArray[InteractiveNode];
                      visited: var seq[bool]; postList: var seq[int]) =
  if idx < 0 or idx > visited.high or visited[idx]:
    return
  visited[idx] = true
  for c in childrenMap[idx]:
    if nodes[c].layout.mode != lmNone:
      collectPostOrder(c, childrenMap, nodes, visited, postList)
  postList.add(idx)

proc resolveContainerTree*(screen: var ScreenIR; winW: float32) =
  ## Solves Flexbox/Grid container trees over already-positioned root/dock rects.
  var childrenMap = newSeq[seq[int]](screen.nodes.len)
  for i in 0 .. screen.nodes.high:
    if screen.nodes[i].layout.mode != lmNone:
      childrenMap[i] = directChildrenOf(screen.nodes, screen.nodes[i].id)

  var roots: seq[int] = @[]
  for i in 0 .. screen.nodes.high:
    if screen.nodes[i].layout.mode != lmNone:
      var isNestedInLayout = false
      if screen.nodes[i].parentId.len > 0:
        for pIdx in 0 .. screen.nodes.high:
          if screen.nodes[pIdx].id == screen.nodes[i].parentId and screen.nodes[pIdx].layout.mode != lmNone:
            isNestedInLayout = true; break
      if not isNestedInLayout:
        roots.add(i)

  var visited = newSeq[bool](screen.nodes.len)
  var postList: seq[int] = @[]
  for r in roots:
    collectPostOrder(r, childrenMap, screen.nodes, visited, postList)
  for i in 0 .. screen.nodes.high:
    if screen.nodes[i].layout.mode != lmNone and not visited[i]:
      collectPostOrder(i, childrenMap, screen.nodes, visited, postList)

  # Pass 1 (pre-order top-down): size containers within anchors
  for i in countdown(postList.high, 0):
    solveContainerPass(screen.nodes, postList[i], childrenMap)
  # Pass 2 (post-order bottom-up): finalize autoHeight containers bottom-up
  for idx in postList:
    solveContainerPass(screen.nodes, idx, childrenMap)
  # Pass 3 (pre-order top-down): settle stretched/justified descendants cleanly
  for i in countdown(postList.high, 0):
    solveContainerPass(screen.nodes, postList[i], childrenMap)

  if screen.mirroredRtl:
    let effW = max(screen.minWindowW, winW)
    for i in 0 .. screen.nodes.high:
      screen.nodes[i].rect.x = effW - (screen.nodes[i].rect.x + screen.nodes[i].rect.w)

proc resolveHybridLayout*(screen: var ScreenIR; winW, winH: float32) =
  ## Runs Phase 1-9 anchor solver, then @media breakpoints + hybrid Flexbox/Grid container reflow.
  var hasDynamic = false
  for n in screen.nodes:
    if n.layout.mode != lmNone or n.breakpoints.len > 0:
      hasDynamic = true; break
  if not hasDynamic:
    resolveAnchors(screen, winW, winH, applyMirror = true)
    return

  resolveAnchors(screen, winW, winH, applyMirror = false)
  applyBreakpoints(screen, winW, winH)
  resolveContainerTree(screen, winW)
