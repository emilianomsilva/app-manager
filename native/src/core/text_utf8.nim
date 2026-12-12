## Pure UTF-8 rune indexing, UAX #29 grapheme clusters, and word-boundary helpers.
## Layer 2 (core): guarantees zero byte-slicing corruption on multi-byte strings.

import std/unicode

func runeByteOffset*(s: string; targetRune: int32): int =
  ## Converts a 0-based Unicode code-point index into a UTF-8 byte offset.
  if targetRune <= 0'i32:
    return 0
  var rIdx = 0'i32
  var bIdx = 0
  while bIdx < s.len and rIdx < targetRune:
    bIdx += runeLenAt(s, bIdx)
    inc rIdx
  result = bIdx

func runeSlice*(s: string; startRune, endRune: int32): string =
  ## Extracts the half-open rune interval [startRune, endRune) safely.
  if endRune <= startRune:
    return ""
  let sByte = runeByteOffset(s, startRune)
  let eByte = runeByteOffset(s, endRune)
  if sByte >= eByte:
    return ""
  result = s[sByte ..< eByte]

func isWordRune*(r: Rune): bool {.inline.} =
  let u = int32(r)
  if u == int32('_') or (u >= int32('0') and u <= int32('9')):
    return true
  result = isAlpha(r)

func runeAtIndex*(s: string; targetRune: int32): Rune =
  let bIdx = runeByteOffset(s, targetRune)
  result = s.runeAt(bIdx)

func isExtendOrMark*(r: Rune): bool {.inline.} =
  ## Combining marks, variation selectors, and zero-width extenders (UAX #29 Extend).
  let cp = uint32(r)
  (cp >= 0x0300'u32 and cp <= 0x036F'u32) or (cp >= 0x0483'u32 and cp <= 0x0489'u32) or
    (cp >= 0x0591'u32 and cp <= 0x05C7'u32) or (cp >= 0x0610'u32 and cp <= 0x061A'u32) or
    (cp >= 0x064B'u32 and cp <= 0x065F'u32) or cp == 0x0670'u32 or
    (cp >= 0x0900'u32 and cp <= 0x0903'u32) or (cp >= 0x093A'u32 and cp <= 0x094F'u32) or
    (cp >= 0x1AB0'u32 and cp <= 0x1AFF'u32) or (cp >= 0x1DC0'u32 and cp <= 0x1DFF'u32) or
    (cp >= 0x20D0'u32 and cp <= 0x20FF'u32) or (cp >= 0xFE00'u32 and cp <= 0xFE0F'u32) or
    (cp >= 0xFE20'u32 and cp <= 0xFE2F'u32) or (cp >= 0x1F3FB'u32 and cp <= 0x1F3FF'u32)

func isRegionalIndicator*(r: Rune): bool {.inline.} =
  let cp = uint32(r)
  cp >= 0x1F1E6'u32 and cp <= 0x1F1FF'u32

func isZwj(r: Rune): bool {.inline.} =
  uint32(r) == 0x200D'u32

func nextGraphemeBoundary*(s: string; runeIdx: int32): int32 =
  ## Steps forward one UAX #29 extended grapheme cluster from runeIdx.
  let total = int32(s.runeLen)
  var pos = clamp(runeIdx, 0'i32, total)
  if pos >= total:
    return total
  let first = runeAtIndex(s, pos)
  inc pos
  if int32(first) == int32('\r') and pos < total and int32(runeAtIndex(s, pos)) == int32('\n'):
    return pos + 1'i32
  if isRegionalIndicator(first):
    var prevRi = 0'i32
    var back = runeIdx - 1'i32
    while back >= 0'i32 and isRegionalIndicator(runeAtIndex(s, back)):
      inc prevRi
      dec back
    if (prevRi mod 2) == 0 and pos < total and isRegionalIndicator(runeAtIndex(s, pos)):
      inc pos
  while pos < total:
    let nxt = runeAtIndex(s, pos)
    if isExtendOrMark(nxt):
      inc pos
    elif isZwj(nxt):
      inc pos
      if pos < total:
        inc pos
    else:
      break
  result = pos

func prevGraphemeBoundary*(s: string; runeIdx: int32): int32 =
  ## Steps backward one UAX #29 extended grapheme cluster before runeIdx.
  let total = int32(s.runeLen)
  var pos = clamp(runeIdx, 0'i32, total)
  if pos <= 0'i32:
    return 0'i32
  var cur = 0'i32
  var prev = 0'i32
  while cur < pos:
    prev = cur
    cur = nextGraphemeBoundary(s, cur)
  result = prev

func graphemeCount*(s: string): int32 =
  ## Returns the total count of UAX #29 grapheme clusters in UTF-8 string s.
  let total = int32(s.runeLen)
  var cur = 0'i32
  while cur < total:
    cur = nextGraphemeBoundary(s, cur)
    inc result

func prevWordBoundary*(s: string; caretRune: int32): int32 =
  ## Returns the rune index of the start of the previous word (for Ctrl+Left).
  let total = int32(s.runeLen)
  var pos = clamp(caretRune, 0'i32, total)
  if pos == 0'i32:
    return 0'i32
  while pos > 0'i32 and isWhiteSpace(runeAtIndex(s, pos - 1'i32)):
    dec pos
  if pos > 0'i32:
    let wordMode = isWordRune(runeAtIndex(s, pos - 1'i32))
    while pos > 0'i32:
      let r = runeAtIndex(s, pos - 1'i32)
      if isWhiteSpace(r) or isWordRune(r) != wordMode:
        break
      dec pos
  result = pos

func nextWordBoundary*(s: string; caretRune: int32): int32 =
  ## Returns the rune index past the end of the next word (for Ctrl+Right).
  let total = int32(s.runeLen)
  var pos = clamp(caretRune, 0'i32, total)
  if pos >= total:
    return total
  if isWordRune(runeAtIndex(s, pos)):
    while pos < total and isWordRune(runeAtIndex(s, pos)):
      inc pos
  elif not isWhiteSpace(runeAtIndex(s, pos)):
    while pos < total:
      let r = runeAtIndex(s, pos)
      if isWhiteSpace(r) or isWordRune(r):
        break
      inc pos
  while pos < total and isWhiteSpace(runeAtIndex(s, pos)):
    inc pos
  result = pos

func wordRangeAt*(s: string; caretRune: int32): tuple[startRune, endRune: int32] =
  ## Returns the contiguous word or whitespace span around caretRune (double-click).
  let total = int32(s.runeLen)
  if total == 0'i32:
    return (0'i32, 0'i32)
  let probe = clamp(caretRune, 0'i32, total - 1'i32)
  let r0 = runeAtIndex(s, probe)
  let isWs = isWhiteSpace(r0)
  let isWd = isWordRune(r0)
  var startR = probe
  var endR = probe + 1'i32
  while startR > 0'i32:
    let r = runeAtIndex(s, startR - 1'i32)
    if isWhiteSpace(r) != isWs or isWordRune(r) != isWd:
      break
    dec startR
  while endR < total:
    let r = runeAtIndex(s, endR)
    if isWhiteSpace(r) != isWs or isWordRune(r) != isWd:
      break
    inc endR
  result = (startR, endR)
