## Pure Unicode UAX #9 BiDi line reordering, glyph mirroring, and RTL layout mirroring.
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 9 & spec/conformance/test_phase9_typography_bidi_v2.json.

import std/unicode
import contracts/[geometry, nodes, style]

type
  BidiClass* = enum
    bcL
    bcR
    bcAL
    bcEN
    bcAN
    bcWS
    bcON

  BidiRun* = object
    startRune*, endRune*: int32
    rtl*: bool
    visualText*: string

func classifyBidi*(r: Rune): BidiClass {.inline.} =
  let cp = uint32(r)
  if (cp >= 0x0590'u32 and cp <= 0x05FF'u32) or (cp >= 0xFB1D'u32 and cp <= 0xFB4F'u32):
    return bcR
  if (cp >= 0x0600'u32 and cp <= 0x06FF'u32) or (cp >= 0x0750'u32 and cp <= 0x077F'u32) or
     (cp >= 0x08A0'u32 and cp <= 0x08FF'u32) or (cp >= 0xFB50'u32 and cp <= 0xFDFF'u32) or
     (cp >= 0xFE70'u32 and cp <= 0xFEFF'u32):
    if (cp >= 0x0660'u32 and cp <= 0x0669'u32) or (cp >= 0x06F0'u32 and cp <= 0x06F9'u32):
      return bcAN
    return bcAL
  if cp >= uint32('0') and cp <= uint32('9'):
    return bcEN
  if isWhiteSpace(r):
    return bcWS
  if isAlpha(r):
    return bcL
  result = bcON

func mirrorBidiRune*(r: Rune): Rune {.inline.} =
  case uint32(r)
  of uint32('('): Rune(')')
  of uint32(')'): Rune('(')
  of uint32('['): Rune(']')
  of uint32(']'): Rune('[')
  of uint32('{'): Rune('}')
  of uint32('}'): Rune('{')
  of uint32('<'): Rune('>')
  of uint32('>'): Rune('<')
  of 0x00AB'u32: Rune(0x00BB'u32)
  of 0x00BB'u32: Rune(0x00AB'u32)
  of 0x2039'u32: Rune(0x203A'u32)
  of 0x203A'u32: Rune(0x2039'u32)
  else: r

func detectParaDirection*(s: string; defaultDir = ldLtr): LayoutDirection =
  ## UAX #9 P2/P3 first-strong directional character detection.
  for r in runes(s):
    case classifyBidi(r)
    of bcR, bcAL: return ldRtl
    of bcL: return ldLtr
    of bcEN, bcAN, bcWS, bcON: discard
  result = defaultDir

proc reorderBidiLine*(line: string; baseDir: LayoutDirection): tuple[
    visualText: string, visualToLogical: seq[int32], runs: seq[BidiRun]] =
  ## Reorders logical UTF-8 line to visual order following UAX #9 levels + mirroring.
  var rList: seq[Rune] = @[]
  var classes: seq[BidiClass] = @[]
  for r in runes(line):
    rList.add(r)
    classes.add(classifyBidi(r))
  if rList.len == 0:
    return ("", @[], @[])

  let baseLevel = if baseDir == ldRtl: 1'i32 else: 0'i32
  var levels = newSeq[int32](rList.len)
  for i in 0 ..< rList.len:
    case classes[i]
    of bcR, bcAL: levels[i] = 1'i32
    of bcL: levels[i] = if baseLevel == 1'i32: 2'i32 else: 0'i32
    of bcEN, bcAN: levels[i] = if baseLevel == 1'i32: 2'i32 else: 0'i32
    of bcWS, bcON:
      var prevL = baseLevel
      for p in countdown(i - 1, 0):
        if classes[p] in {bcR, bcAL}: prevL = 1'i32; break
        elif classes[p] == bcL: prevL = 0'i32; break
      var nextL = baseLevel
      for n in i + 1 ..< rList.len:
        if classes[n] in {bcR, bcAL}: nextL = 1'i32; break
        elif classes[n] == bcL: nextL = 0'i32; break
      levels[i] = if prevL == 1'i32 and nextL == 1'i32: 1'i32 else: baseLevel

  var indices = newSeq[int32](rList.len)
  for i in 0 ..< rList.len:
    indices[i] = int32(i)

  # Level L2: reverse contiguous subsequences >= level 2, then >= level 1
  for targetLvl in countdown(2'i32, 1'i32):
    var i = 0
    while i < indices.len:
      if levels[int(indices[i])] >= targetLvl:
        var j = i
        while j < indices.len and levels[int(indices[j])] >= targetLvl:
          inc j
        var lo = i
        var hi = j - 1
        while lo < hi:
          swap(indices[lo], indices[hi])
          inc lo; dec hi
        i = j
      else:
        inc i

  var visText = newStringOfCap(line.len)
  var runs: seq[BidiRun] = @[]
  var curStart = 0'i32
  var curRtl = (levels[int(indices[0])] mod 2) == 1
  var curBuf = ""
  for k, logIdx in indices:
    let isRtl = (levels[int(logIdx)] mod 2) == 1
    let ch = if isRtl: mirrorBidiRune(rList[int(logIdx)]) else: rList[int(logIdx)]
    let uStr = $ch
    visText.add(uStr)
    if isRtl != curRtl:
      runs.add(BidiRun(startRune: curStart, endRune: int32(k), rtl: curRtl, visualText: curBuf))
      curStart = int32(k)
      curRtl = isRtl
      curBuf = uStr
    else:
      curBuf.add(uStr)
  runs.add(BidiRun(startRune: curStart, endRune: int32(indices.len), rtl: curRtl, visualText: curBuf))
  result = (visText, indices, runs)

func mirrorRectRtl*(r: Rect; windowW: float32): Rect {.inline.} =
  Rect(x: windowW - (r.x + r.w), y: r.y, w: r.w, h: r.h)

proc flipStyleAlign(st: var VisualStyle) =
  case st.textAlign
  of taLeft: st.textAlign = taRight
  of taRight: st.textAlign = taLeft
  of taCenter: discard
  swap(st.padding.left, st.padding.right)
  if st.hasRadii:
    swap(st.radii.topLeft, st.radii.topRight)
    swap(st.radii.bottomLeft, st.radii.bottomRight)
  if st.hasEdgeBorders:
    swap(st.edgeWidths.left, st.edgeWidths.right)
    swap(st.edgeColors.left, st.edgeColors.right)

proc syncScreenDirection*(screen: var ScreenIR; targetDir: LayoutDirection; windowW: float32) =
  ## Mirrors resolved rects & directional edges/text alignment when active direction flips LTR<->RTL.
  if screen.direction == targetDir:
    return
  for i in 0 .. screen.nodes.high:
    screen.nodes[i].rect = mirrorRectRtl(screen.nodes[i].rect, windowW)
    flipStyleAlign(screen.nodes[i].styleNormal)
    flipStyleAlign(screen.nodes[i].styleHover)
    flipStyleAlign(screen.nodes[i].styleActive)
    flipStyleAlign(screen.nodes[i].styleFocus)
  screen.direction = targetDir
  screen.mirroredRtl = (screen.direction != screen.baseDirection)
