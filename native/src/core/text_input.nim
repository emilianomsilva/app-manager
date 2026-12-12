## Pure UTF-8 rune text input engine: caret, selection, clipboard, shortcuts, click/drag.
## Specification: docs/05_INTERACTION_AND_TEXT_ENGINE.md Section 2.

import std/[strutils, unicode]
import contracts/[events, i18n_types, nodes]
import ./text_utf8

func hasSelection*(field: InteractiveNode): bool {.inline.} =
  field.selectionAnchor != field.caretRuneIdx

func selectionRange*(field: InteractiveNode): tuple[startRune, endRune: int32] {.inline.} =
  if field.selectionAnchor <= field.caretRuneIdx:
    result = (field.selectionAnchor, field.caretRuneIdx)
  else:
    result = (field.caretRuneIdx, field.selectionAnchor)

func getSelectedText*(field: InteractiveNode): string =
  if not field.hasSelection():
    return ""
  let (sRune, eRune) = field.selectionRange()
  result = runeSlice(field.text, sRune, eRune)

func deleteSelection*(field: var InteractiveNode): bool =
  ## Deletes the active selection on UTF-8 rune boundaries and collapses caret.
  if not field.hasSelection():
    return false
  let (sRune, eRune) = field.selectionRange()
  let sByte = runeByteOffset(field.text, sRune)
  let eByte = runeByteOffset(field.text, eRune)
  field.text.delete(sByte ..< eByte)
  field.caretRuneIdx = sRune
  field.selectionAnchor = sRune
  result = true

func moveCaretTo*(field: var InteractiveNode; newRuneIdx: int32; keepSelection: bool) =
  let clamped = clamp(newRuneIdx, 0'i32, int32(field.text.runeLen))
  field.caretRuneIdx = clamped
  if not keepSelection:
    field.selectionAnchor = clamped

proc runeIndexAtX*(field: InteractiveNode; mouseX, paddingLeft: float32;
                   measure: TextMeasurer): int32 =
  ## Maps a logical X pointer coordinate to the nearest Unicode rune boundary.
  let localX = (mouseX - field.rect.x - paddingLeft) + field.scrollOffsetX
  if localX <= 0.0'f32:
    return 0'i32
  let totalRunes = int32(field.text.runeLen)
  var prevWidth = 0.0'f32
  for r in 1'i32 .. totalRunes:
    let sub = runeSlice(field.text, 0'i32, r)
    let w = measure(sub, field.styleNormal.fontSize, field.styleNormal.fontWeight)
    if localX < (prevWidth + w) * 0.5'f32:
      return r - 1'i32
    prevWidth = w
  result = totalRunes

proc updateTextMouseSelection*(field: var InteractiveNode; state: UiInputState;
                                 paddingLeft: float32; measure: TextMeasurer) =
  ## Updates caret and drag selection from pointer press/hold events.
  if field.kind != nkTextInput or field.disabled or not field.visible:
    return
  if state.mouseJustPressed and state.hoveredId == field.id:
    let idx = runeIndexAtX(field, state.mouseX, paddingLeft, measure)
    field.moveCaretTo(idx, keepSelection = false)
  elif state.mouseDown and not state.mouseJustPressed and state.activeId == field.id:
    let idx = runeIndexAtX(field, state.mouseX, paddingLeft, measure)
    field.moveCaretTo(idx, keepSelection = true)

proc processTextInput*(nodes: var openArray[InteractiveNode];
                       state: var UiInputState;
                       keyEv: TextInputEvent;
                       clipboard: ClipboardOps;
                       dt: float32;
                       events: var seq[UiEvent]) =
  ## Processes caret blink, keyboard navigation, clipboard shortcuts, and UTF-8 input.
  if state.focusedId.len == 0:
    state.caretVisible = false
    return

  state.caretBlinkTimer += dt
  if state.caretBlinkTimer >= CaretBlinkPeriod:
    state.caretBlinkTimer = 0.0'f32
    state.caretVisible = not state.caretVisible

  var idx = -1
  for i in 0 .. nodes.high:
    if nodes[i].id == state.focusedId and nodes[i].kind == nkTextInput and
       not nodes[i].disabled and nodes[i].visible:
      idx = i
      break
  if idx < 0:
    return

  let totalRunes = int32(nodes[idx].text.runeLen)
  nodes[idx].caretRuneIdx = clamp(nodes[idx].caretRuneIdx, 0'i32, totalRunes)
  nodes[idx].selectionAnchor = clamp(nodes[idx].selectionAnchor, 0'i32, totalRunes)

  var cursorMoved = false
  var textChanged = false

  case keyEv.keyAction
  of kaLeft:
    if not keyEv.shiftDown and nodes[idx].hasSelection():
      let (sRune, _) = nodes[idx].selectionRange()
      nodes[idx].moveCaretTo(sRune, keepSelection = false)
    else:
      let step =
        if keyEv.ctrlDown: prevWordBoundary(nodes[idx].text, nodes[idx].caretRuneIdx)
        else: prevGraphemeBoundary(nodes[idx].text, nodes[idx].caretRuneIdx)
      nodes[idx].moveCaretTo(step, keepSelection = keyEv.shiftDown)
    cursorMoved = true
  of kaRight:
    if not keyEv.shiftDown and nodes[idx].hasSelection():
      let (_, eRune) = nodes[idx].selectionRange()
      nodes[idx].moveCaretTo(eRune, keepSelection = false)
    else:
      let step =
        if keyEv.ctrlDown: nextWordBoundary(nodes[idx].text, nodes[idx].caretRuneIdx)
        else: nextGraphemeBoundary(nodes[idx].text, nodes[idx].caretRuneIdx)
      nodes[idx].moveCaretTo(step, keepSelection = keyEv.shiftDown)
    cursorMoved = true
  of kaHome:
    nodes[idx].moveCaretTo(0'i32, keepSelection = keyEv.shiftDown)
    cursorMoved = true
  of kaEnd:
    nodes[idx].moveCaretTo(totalRunes, keepSelection = keyEv.shiftDown)
    cursorMoved = true
  of kaSelectAll:
    nodes[idx].selectionAnchor = 0'i32
    nodes[idx].caretRuneIdx = totalRunes
    cursorMoved = true
  of kaCopy:
    let sel = nodes[idx].getSelectedText()
    if sel.len > 0 and clipboard.setText != nil:
      clipboard.setText(sel)
  of kaCut:
    let sel = nodes[idx].getSelectedText()
    if sel.len > 0:
      if clipboard.setText != nil:
        clipboard.setText(sel)
      discard nodes[idx].deleteSelection()
      textChanged = true
  of kaPaste:
    if clipboard.getText != nil:
      var pasted = clipboard.getText()
      pasted = pasted.multiReplace([("\r\n", " "), ("\n", " "), ("\r", " ")])
      if pasted.len > 0:
        discard nodes[idx].deleteSelection()
        let insertByte = runeByteOffset(nodes[idx].text, nodes[idx].caretRuneIdx)
        nodes[idx].text.insert(pasted, insertByte)
        nodes[idx].moveCaretTo(nodes[idx].caretRuneIdx + int32(pasted.runeLen), keepSelection = false)
        textChanged = true
  of kaBackspace:
    if nodes[idx].deleteSelection():
      textChanged = true
    elif nodes[idx].caretRuneIdx > 0'i32:
      let prevR = prevGraphemeBoundary(nodes[idx].text, nodes[idx].caretRuneIdx)
      let sByte = runeByteOffset(nodes[idx].text, prevR)
      let eByte = runeByteOffset(nodes[idx].text, nodes[idx].caretRuneIdx)
      nodes[idx].text.delete(sByte ..< eByte)
      nodes[idx].moveCaretTo(prevR, keepSelection = false)
      textChanged = true
  of kaDelete:
    if nodes[idx].deleteSelection():
      textChanged = true
    elif nodes[idx].caretRuneIdx < int32(nodes[idx].text.runeLen):
      let nextR = nextGraphemeBoundary(nodes[idx].text, nodes[idx].caretRuneIdx)
      let sByte = runeByteOffset(nodes[idx].text, nodes[idx].caretRuneIdx)
      let eByte = runeByteOffset(nodes[idx].text, nextR)
      nodes[idx].text.delete(sByte ..< eByte)
      nodes[idx].selectionAnchor = nodes[idx].caretRuneIdx
      textChanged = true
  of kaEnter:
    events.add(UiEvent(kind: evSubmit, targetId: nodes[idx].id, rowIndex: NoRow))
  of kaTab:
    for offset in 1 .. nodes.len:
      let nextIdx = (idx + offset) mod nodes.len
      if nextIdx != idx and nodes[nextIdx].kind == nkTextInput and
         not nodes[nextIdx].disabled and nodes[nextIdx].visible:
        let oldId = state.focusedId
        let newId = nodes[nextIdx].id
        events.add(UiEvent(kind: evBlur, targetId: oldId, rowIndex: NoRow))
        state.focusedId = newId
        let endRune = int32(nodes[nextIdx].text.runeLen)
        nodes[nextIdx].caretRuneIdx = endRune
        nodes[nextIdx].selectionAnchor = endRune
        events.add(UiEvent(kind: evFocus, targetId: newId, rowIndex: NoRow))
        cursorMoved = true
        break
  of kaUp, kaDown, kaUndo, kaRedo, kaEscape, kaNone:
    discard

  if keyEv.textInput.len > 0:
    discard nodes[idx].deleteSelection()
    let insertByte = runeByteOffset(nodes[idx].text, nodes[idx].caretRuneIdx)
    nodes[idx].text.insert(keyEv.textInput, insertByte)
    nodes[idx].moveCaretTo(nodes[idx].caretRuneIdx + int32(keyEv.textInput.runeLen), keepSelection = false)
    textChanged = true

  if cursorMoved or textChanged:
    state.caretBlinkTimer = 0.0'f32
    state.caretVisible = true
  if textChanged:
    events.add(UiEvent(kind: evChange, targetId: nodes[idx].id, rowIndex: NoRow))

proc processTextInput*(nodes: var openArray[InteractiveNode];
                       state: var UiInputState;
                       keyEv: TextInputEvent;
                       clipboard: ClipboardOps;
                       dt: float32): seq[UiEvent] =
  result = @[]
  processTextInput(nodes, state, keyEv, clipboard, dt, result)
