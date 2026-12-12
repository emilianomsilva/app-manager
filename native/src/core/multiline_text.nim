## Multi-line <textarea> engine: soft word-wrap, line gutter, Undo/Redo, click streaks & scroll.
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 9 & spec/ir_schema_v2.json.

import std/[math, strutils, unicode]
import contracts/[draw_cmd, events, geometry, i18n_types, nodes, style, typography_types]
import ./[text_input, text_utf8]

const
  MaxUndoHistory* = 200
  DoubleClickSec* = 0.42'f32

type
  VisualLine* = object
    logicalIdx*: int32
    startRune*: int32
    endRune*: int32
    isFirstInLogical*: bool
    text*: string

func scaleAlphaTa(c: Color; op: float32): Color {.inline.} =
  Color(r: c.r, g: c.g, b: c.b,
        a: uint8(clamp(int(round(float32(c.a) * clamp(op, 0.0'f32, 1.0'f32))), 0, 255)))

func gutterWidthFor*(node: InteractiveNode): float32 {.inline.} =
  if not node.textArea.showLineNumbers: 0.0'f32
  elif node.textArea.gutterWidth > 0.0'f32: node.textArea.gutterWidth
  else: 40.0'f32

proc wrapTextLines*(text: string; maxWidth, fontSize: float32; fontWeight: int32;
                    wordWrap: bool; measure: TextMeasurer): seq[VisualLine] =
  ## Breaks text on '\n' and wraps softly to maxWidth when wordWrap is enabled.
  result = @[]
  var logicalIdx = 0'i32
  var runeIdx = 0'i32
  let totalRunes = int32(text.runeLen)

  while true:
    var logEnd = runeIdx
    while logEnd < totalRunes and int32(runeAtIndex(text, logEnd)) != int32('\n'):
      inc logEnd
    let logSlice = runeSlice(text, runeIdx, logEnd)
    if not wordWrap or maxWidth <= 8.0'f32 or measure(logSlice, fontSize, fontWeight) <= maxWidth:
      result.add(VisualLine(logicalIdx: logicalIdx, startRune: runeIdx, endRune: logEnd,
                            isFirstInLogical: true, text: logSlice))
    else:
      var pos = runeIdx
      var first = true
      while pos < logEnd:
        var bestEnd = pos
        var lastSpaceEnd = -1'i32
        var cur = pos
        while cur < logEnd:
          let nxt = nextGraphemeBoundary(text, cur)
          let cand = runeSlice(text, pos, nxt)
          if measure(cand, fontSize, fontWeight) > maxWidth:
            break
          bestEnd = nxt
          if int32(runeAtIndex(text, cur)) == int32(' '):
            lastSpaceEnd = nxt
          cur = nxt
        if bestEnd == pos:
          bestEnd = nextGraphemeBoundary(text, pos)
        elif bestEnd < logEnd and lastSpaceEnd > pos:
          bestEnd = lastSpaceEnd
        result.add(VisualLine(logicalIdx: logicalIdx, startRune: pos, endRune: bestEnd,
                              isFirstInLogical: first, text: runeSlice(text, pos, bestEnd)))
        pos = bestEnd
        first = false
      if logEnd == runeIdx:
        result.add(VisualLine(logicalIdx: logicalIdx, startRune: runeIdx, endRune: runeIdx,
                              isFirstInLogical: true, text: ""))

    if logEnd >= totalRunes:
      break
    runeIdx = logEnd + 1'i32
    inc logicalIdx
    if runeIdx == totalRunes:
      result.add(VisualLine(logicalIdx: logicalIdx, startRune: totalRunes, endRune: totalRunes,
                            isFirstInLogical: true, text: ""))
      break

proc visualLineForCaret*(vLines: openArray[VisualLine]; caretRune: int32): int =
  for i in 0 .. vLines.high:
    let vl = vLines[i]
    if caretRune >= vl.startRune and caretRune <= vl.endRune:
      if caretRune == vl.endRune and i < vLines.high and
         vLines[i + 1].logicalIdx == vl.logicalIdx and vLines[i + 1].startRune == caretRune:
        continue
      return i
  result = max(0, vLines.high)

proc caretAtLineX(vLine: VisualLine; fullText: string; relX, fontSize: float32;
                  fontWeight: int32; measure: TextMeasurer): int32 =
  if relX <= 0.0'f32: return vLine.startRune
  var prevW = 0.0'f32
  var cur = vLine.startRune
  while cur < vLine.endRune:
    let nxt = nextGraphemeBoundary(fullText, cur)
    let w = measure(runeSlice(fullText, vLine.startRune, nxt), fontSize, fontWeight)
    if relX < (prevW + w) * 0.5'f32:
      return cur
    prevW = w
    cur = nxt
  result = vLine.endRune

proc pushUndo*(node: var InteractiveNode) =
  node.taState.undoStack.add(UndoSnapshot(text: node.text, caretRuneIdx: node.caretRuneIdx, selectionAnchor: node.selectionAnchor))
  if node.taState.undoStack.len > MaxUndoHistory:
    node.taState.undoStack.delete(0)
  node.taState.redoStack.setLen(0)

proc swapHistory(node: var InteractiveNode; src, dst: var seq[UndoSnapshot]): bool =
  if src.len == 0: return false
  dst.add(UndoSnapshot(text: node.text, caretRuneIdx: node.caretRuneIdx, selectionAnchor: node.selectionAnchor))
  let snap = src[^1]
  src.setLen(src.len - 1)
  node.text = snap.text; node.caretRuneIdx = snap.caretRuneIdx; node.selectionAnchor = snap.selectionAnchor
  result = true

proc undoTextArea*(node: var InteractiveNode): bool = swapHistory(node, node.taState.undoStack, node.taState.redoStack)
proc redoTextArea*(node: var InteractiveNode): bool = swapHistory(node, node.taState.redoStack, node.taState.undoStack)

proc insertTextTa(node: var InteractiveNode; payload: string) =
  pushUndo(node)
  discard node.deleteSelection()
  node.text.insert(payload, runeByteOffset(node.text, node.caretRuneIdx))
  node.moveCaretTo(node.caretRuneIdx + int32(payload.runeLen), keepSelection = false)

proc clampTaScroll*(node: var InteractiveNode; lineCount: int; lineHeight: float32) =
  let viewH = max(1.0'f32, node.rect.h - node.styleNormal.padding.top - node.styleNormal.padding.bottom)
  let totalH = float32(max(1, lineCount)) * lineHeight
  let maxY = max(0.0'f32, totalH - viewH)
  node.taState.scrollY = clamp(node.taState.scrollY, 0.0'f32, maxY)

proc ensureTaCaretVisible*(node: var InteractiveNode; vLines: openArray[VisualLine];
                           measure: TextMeasurer) =
  let st = node.styleNormal
  let gw = gutterWidthFor(node)
  let viewW = max(8.0'f32, node.rect.w - gw - st.padding.left - st.padding.right)
  let viewH = max(8.0'f32, node.rect.h - st.padding.top - st.padding.bottom)
  let vIdx = visualLineForCaret(vLines, node.caretRuneIdx)
  let topY = float32(vIdx) * st.lineHeight
  if topY < node.taState.scrollY:
    node.taState.scrollY = topY
  elif topY + st.lineHeight > node.taState.scrollY + viewH:
    node.taState.scrollY = topY + st.lineHeight - viewH
  clampTaScroll(node, vLines.len, st.lineHeight)
  let cx = measure(runeSlice(node.text, vLines[vIdx].startRune, node.caretRuneIdx), st.fontSize, st.fontWeight)
  if not node.textArea.wordWrap:
    if cx - node.taState.scrollX > viewW: node.taState.scrollX = cx - viewW
    elif cx < node.taState.scrollX: node.taState.scrollX = cx
  else:
    node.taState.scrollX = 0.0'f32

proc logicalLineSpan(s: string; caretRune: int32): tuple[sR, eR: int32] =
  let total = int32(s.runeLen)
  var lo = clamp(caretRune, 0'i32, total)
  while lo > 0'i32 and int32(runeAtIndex(s, lo - 1'i32)) != int32('\n'): dec lo
  var hi = clamp(caretRune, 0'i32, total)
  while hi < total and int32(runeAtIndex(s, hi)) != int32('\n'): inc hi
  result = (lo, hi)

proc updateTextAreaMouse*(node: var InteractiveNode; state: UiInputState;
                          dt: float32; measure: TextMeasurer) =
  ## Handles wheel scroll, click-to-caret, drag select, double-click word, and triple-click line.
  if node.kind != nkTextArea or node.disabled or not node.visible:
    return
  node.taState.clickTimer += dt
  let st = node.styleNormal
  let gw = gutterWidthFor(node)
  let contentX = node.rect.x + gw + st.padding.left
  let contentW = max(8.0'f32, node.rect.w - gw - st.padding.left - st.padding.right)
  let vLines = wrapTextLines(node.text, contentW, st.fontSize, st.fontWeight, node.textArea.wordWrap, measure)
  if state.hoveredId == node.id and state.wheelDeltaY != 0.0'f32:
    node.taState.scrollY -= state.wheelDeltaY * st.lineHeight * 2.0'f32
    clampTaScroll(node, vLines.len, st.lineHeight)
  if not (state.hoveredId == node.id and state.mouseJustPressed) and
     not (state.mouseDown and not state.mouseJustPressed and state.activeId == node.id):
    return
  let relY = state.mouseY - (node.rect.y + st.padding.top) + node.taState.scrollY
  let vIdx = clamp(int(floor(relY / st.lineHeight)), 0, max(0, vLines.high))
  let relX = state.mouseX - contentX + node.taState.scrollX
  let targetRune = caretAtLineX(vLines[vIdx], node.text, relX, st.fontSize, st.fontWeight, measure)
  node.taState.preferredX = measure(runeSlice(node.text, vLines[vIdx].startRune, targetRune), st.fontSize, st.fontWeight)
  if state.mouseJustPressed:
    let nearPrev = abs(state.mouseX - node.taState.lastClickX) <= 6.0'f32 and
                   abs(state.mouseY - node.taState.lastClickY) <= 6.0'f32
    if node.taState.clickTimer <= DoubleClickSec and nearPrev:
      inc node.taState.clickStreak
    else:
      node.taState.clickStreak = 1'i32
    node.taState.clickTimer = 0.0'f32
    node.taState.lastClickX = state.mouseX
    node.taState.lastClickY = state.mouseY
    if node.taState.clickStreak == 2'i32:
      let (w0, w1) = wordRangeAt(node.text, targetRune)
      node.selectionAnchor = w0
      node.caretRuneIdx = w1
    elif node.taState.clickStreak >= 3'i32:
      let (l0, l1) = logicalLineSpan(node.text, targetRune)
      node.selectionAnchor = l0
      node.caretRuneIdx = l1
    else:
      node.moveCaretTo(targetRune, keepSelection = false)
  else:
    node.moveCaretTo(targetRune, keepSelection = true)

proc processTextAreaInput*(node: var InteractiveNode; state: var UiInputState;
                           keyEv: TextInputEvent; clipboard: ClipboardOps;
                           measure: TextMeasurer; events: var seq[UiEvent]) =
  if node.kind != nkTextArea or node.disabled or not node.visible:
    return
  let st = node.styleNormal
  let gw = gutterWidthFor(node)
  let contentW = max(8.0'f32, node.rect.w - gw - st.padding.left - st.padding.right)
  var vLines = wrapTextLines(node.text, contentW, st.fontSize, st.fontWeight, node.textArea.wordWrap, measure)
  let vIdx = visualLineForCaret(vLines, node.caretRuneIdx)
  let total = int32(node.text.runeLen)
  var moved, changed = false

  case keyEv.keyAction
  of kaLeft:
    if not keyEv.shiftDown and node.hasSelection(): node.moveCaretTo(node.selectionRange().startRune, false)
    else:
      node.moveCaretTo(if keyEv.ctrlDown: prevWordBoundary(node.text, node.caretRuneIdx)
                       else: prevGraphemeBoundary(node.text, node.caretRuneIdx), keyEv.shiftDown)
    moved = true
  of kaRight:
    if not keyEv.shiftDown and node.hasSelection(): node.moveCaretTo(node.selectionRange().endRune, false)
    else:
      node.moveCaretTo(if keyEv.ctrlDown: nextWordBoundary(node.text, node.caretRuneIdx)
                       else: nextGraphemeBoundary(node.text, node.caretRuneIdx), keyEv.shiftDown)
    moved = true
  of kaUp, kaDown:
    let dst = if keyEv.keyAction == kaUp: max(0, vIdx - 1) else: min(vLines.high, vIdx + 1)
    if dst != vIdx:
      node.moveCaretTo(caretAtLineX(vLines[dst], node.text, node.taState.preferredX, st.fontSize, st.fontWeight, measure), keyEv.shiftDown)
      moved = true
  of kaHome:
    let t = if keyEv.ctrlDown: 0'i32 else: vLines[vIdx].startRune
    node.moveCaretTo(t, keepSelection = keyEv.shiftDown); moved = true
  of kaEnd:
    let t = if keyEv.ctrlDown: total else: vLines[vIdx].endRune
    node.moveCaretTo(t, keepSelection = keyEv.shiftDown); moved = true
  of kaEnter:
    insertTextTa(node, "\n"); changed = true
  of kaBackspace:
    if node.hasSelection():
      pushUndo(node); discard node.deleteSelection(); changed = true
    elif node.caretRuneIdx > 0'i32:
      pushUndo(node)
      let prevR = prevGraphemeBoundary(node.text, node.caretRuneIdx)
      node.text.delete(runeByteOffset(node.text, prevR) ..< runeByteOffset(node.text, node.caretRuneIdx))
      node.moveCaretTo(prevR, keepSelection = false); changed = true
  of kaDelete:
    if node.hasSelection():
      pushUndo(node); discard node.deleteSelection(); changed = true
    elif node.caretRuneIdx < total:
      pushUndo(node)
      let nextR = nextGraphemeBoundary(node.text, node.caretRuneIdx)
      node.text.delete(runeByteOffset(node.text, node.caretRuneIdx) ..< runeByteOffset(node.text, nextR))
      node.selectionAnchor = node.caretRuneIdx; changed = true
  of kaSelectAll:
    node.selectionAnchor = 0'i32; node.caretRuneIdx = total; moved = true
  of kaCopy:
    let sel = node.getSelectedText()
    if sel.len > 0 and clipboard.setText != nil: clipboard.setText(sel)
  of kaCut:
    let sel = node.getSelectedText()
    if sel.len > 0:
      if clipboard.setText != nil: clipboard.setText(sel)
      pushUndo(node); discard node.deleteSelection(); changed = true
  of kaPaste:
    if clipboard.getText != nil:
      let pasted = clipboard.getText().replace("\r\n", "\n").replace("\r", "\n")
      if pasted.len > 0:
        insertTextTa(node, pasted); changed = true
  of kaUndo:
    if undoTextArea(node): changed = true
  of kaRedo:
    if redoTextArea(node): changed = true
  of kaTab, kaEscape, kaNone: discard

  if keyEv.textInput.len > 0:
    insertTextTa(node, keyEv.textInput); changed = true

  if moved or changed:
    vLines = wrapTextLines(node.text, contentW, st.fontSize, st.fontWeight, node.textArea.wordWrap, measure)
    let nv = visualLineForCaret(vLines, node.caretRuneIdx)
    if keyEv.keyAction notin {kaUp, kaDown}:
      node.taState.preferredX = measure(runeSlice(node.text, vLines[nv].startRune, node.caretRuneIdx), st.fontSize, st.fontWeight)
    ensureTaCaretVisible(node, vLines, measure)
    state.caretBlinkTimer = 0.0'f32; state.caretVisible = true
  if changed:
    events.add(UiEvent(kind: evChange, targetId: node.id, rowIndex: NoRow))

proc emitTaRect(rect: Rect; fill: Color; radius = 0.0'f32; cmds: var seq[DrawCmd]) {.inline.} =
  const Trans = Color(r: 0'u8, g: 0'u8, b: 0'u8, a: 0'u8)
  cmds.add(DrawCmd(kind: cmdRect, rect: rect, fillColor: fill, borderColor: Trans, borderWidth: 0.0'f32, radius: radius))

proc emitTextAreaDrawCmds*(node: InteractiveNode; state: UiInputState;
                           style: VisualStyle; effOpacity: float32;
                           measure: TextMeasurer; cmds: var seq[DrawCmd]) =
  cmds.add(DrawCmd(kind: cmdRect, rect: node.rect, fillColor: scaleAlphaTa(style.bgColor, effOpacity),
                   borderColor: scaleAlphaTa(style.borderColor, effOpacity),
                   borderWidth: style.borderWidth, radius: style.radius))
  let gw = gutterWidthFor(node)
  let contentX = node.rect.x + gw + style.padding.left
  let contentW = max(8.0'f32, node.rect.w - gw - style.padding.left - style.padding.right)
  let vLines = wrapTextLines(node.text, contentW, style.fontSize, style.fontWeight, node.textArea.wordWrap, measure)
  cmds.add(DrawCmd(kind: cmdClipPush, clipRect: node.rect))
  if gw > 0.0'f32:
    emitTaRect(Rect(x: node.rect.x, y: node.rect.y, w: gw, h: node.rect.h),
               scaleAlphaTa(node.textArea.lineNumberBgColor, effOpacity), 0.0'f32, cmds)
  let isFoc = (state.focusedId == node.id) and not node.disabled
  let (selS, selE) = node.selectionRange()
  let cVLine = visualLineForCaret(vLines, node.caretRuneIdx)
  let effText = scaleAlphaTa(style.textColor, effOpacity)

  for idx, vl in vLines:
    let ly = node.rect.y + style.padding.top + float32(idx) * style.lineHeight - node.taState.scrollY
    if ly + style.lineHeight < node.rect.y or ly > node.rect.y + node.rect.h: continue
    if gw > 0.0'f32 and vl.isFirstInLogical:
      let numStr = $(vl.logicalIdx + 1'i32)
      let nw = measure(numStr, style.fontSize * 0.85'f32, 400'i32)
      cmds.add(DrawCmd(kind: cmdText, x: node.rect.x + max(2.0'f32, gw - nw - 6.0'f32), y: ly,
                       lineHeight: style.lineHeight, text: numStr, fontSize: style.fontSize * 0.85'f32,
                       fontWeight: 400'i32, color: scaleAlphaTa(node.textArea.lineNumberColor, effOpacity)))
    if isFoc and node.hasSelection() and selE > vl.startRune and selS < vl.endRune:
      let s0 = max(selS, vl.startRune); let e0 = min(selE, vl.endRune)
      let sx = measure(runeSlice(node.text, vl.startRune, s0), style.fontSize, style.fontWeight)
      let ex = measure(runeSlice(node.text, vl.startRune, e0), style.fontSize, style.fontWeight)
      emitTaRect(Rect(x: contentX + sx - node.taState.scrollX, y: ly + 2.0'f32,
                      w: max(3.0'f32, ex - sx), h: max(2.0'f32, style.lineHeight - 4.0'f32)),
                 scaleAlphaTa(style.selectionColor, effOpacity), 2.0'f32, cmds)
    if vl.text.len > 0:
      cmds.add(DrawCmd(kind: cmdText, x: contentX - node.taState.scrollX, y: ly,
                       lineHeight: style.lineHeight, text: vl.text, fontSize: style.fontSize,
                       fontWeight: style.fontWeight, color: effText))
    elif idx == 0 and node.text.len == 0 and node.placeholder.len > 0:
      cmds.add(DrawCmd(kind: cmdText, x: contentX, y: ly, lineHeight: style.lineHeight,
                       text: node.placeholder, fontSize: style.fontSize,
                       fontWeight: style.fontWeight, color: scaleAlphaTa(node.placeholderColor, effOpacity)))
    if isFoc and state.caretVisible and idx == cVLine:
      let cx = measure(runeSlice(node.text, vl.startRune, node.caretRuneIdx), style.fontSize, style.fontWeight)
      emitTaRect(Rect(x: contentX + cx - node.taState.scrollX, y: ly + 2.0'f32,
                      w: 1.5'f32, h: max(2.0'f32, style.lineHeight - 4.0'f32)),
                 effText, 0.0'f32, cmds)
  cmds.add(DrawCmd(kind: cmdClipPop))
