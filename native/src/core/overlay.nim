## Pure z-layer overlay stack, focus trapping, Esc/outside dismissal, and tooltip controller.
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 8 & spec/ir_schema_v2.json.

import std/tables
import contracts/[animation_types, events, nodes]
import ./[animator, interaction]

const
  TooltipHoverDelaySec* = 0.35'f32

type
  OverlayState* = object
    openIds*: seq[string]
    prevFocusByOverlay*: Table[string, string]
    hoverTriggerId*: string
    hoverElapsed*: float32

func isOverlayOpen*(overlays: OverlayState; id: string): bool {.inline.} =
  id in overlays.openIds

func rootOverlayForNode*(nodes: openArray[InteractiveNode]; nodeIdx: int): string =
  ## Walks parentId/parentClipId chain upward and returns owning overlay node ID, or "".
  var curIdx = nodeIdx
  var steps = 0
  while curIdx >= 0 and curIdx < nodes.len and steps <= nodes.len:
    if nodes[curIdx].overlay.kind != okNone:
      return nodes[curIdx].id
    let pid =
      if nodes[curIdx].parentId.len > 0: nodes[curIdx].parentId
      else: nodes[curIdx].parentClipId
    if pid.len == 0:
      return ""
    curIdx = findNodeIndex(nodes, pid)
    inc steps
  result = ""

func belongsToOverlay*(nodes: openArray[InteractiveNode]; nodeIdx: int; overlayId: string): bool =
  rootOverlayForNode(nodes, nodeIdx) == overlayId

func isFocusableInOverlay(nodes: openArray[InteractiveNode]; idx: int;
                          overlayId: string): bool {.inline.} =
  let n = nodes[idx]
  let canFocus = n.kind in {nkButton, nkTextInput, nkTextArea, nkViewport} or
    n.a11yRole in ["button", "textbox", "list", "link"]
  canFocus and not n.disabled and isAncestorTreeVisible(nodes, idx) and
    belongsToOverlay(nodes, idx, overlayId)

func topBlockingOverlayIdx*(nodes: openArray[InteractiveNode]; overlays: OverlayState): int =
  for i in countdown(overlays.openIds.high, 0):
    let idx = findNodeIndex(nodes, overlays.openIds[i])
    if idx >= 0 and nodes[idx].overlay.kind in {okModal, okDrawer, okPopover}:
      return idx
  result = -1

func topTrapOverlayIdx*(nodes: openArray[InteractiveNode]; overlays: OverlayState): int =
  for i in countdown(overlays.openIds.high, 0):
    let idx = findNodeIndex(nodes, overlays.openIds[i])
    if idx >= 0 and nodes[idx].overlay.kind != okNone and nodes[idx].overlay.trapFocus:
      return idx
  result = -1

func initOverlays*(screen: ScreenIR): OverlayState =
  result = OverlayState(
    openIds: @[],
    prevFocusByOverlay: initTable[string, string](),
    hoverTriggerId: "",
    hoverElapsed: 0.0'f32
  )
  for n in screen.nodes:
    if n.overlay.kind != okNone and n.overlayInitialOpen and n.visible:
      result.openIds.add(n.id)

proc setFocus(input: var UiInputState; newId: string; events: var seq[UiEvent]) =
  if input.focusedId == newId:
    return
  if input.focusedId.len > 0:
    events.add(UiEvent(kind: evBlur, targetId: input.focusedId, rowIndex: NoRow))
  input.focusedId = newId
  if newId.len > 0:
    events.add(UiEvent(kind: evFocus, targetId: newId, rowIndex: NoRow))
    input.caretBlinkTimer = 0.0'f32
    input.caretVisible = true

proc openOverlay*(overlays: var OverlayState; nodes: openArray[InteractiveNode];
                  id: string; input: var UiInputState; events: var seq[UiEvent]) =
  let idx = findNodeIndex(nodes, id)
  if idx < 0 or nodes[idx].overlay.kind == okNone:
    return
  let existing = overlays.openIds.find(id)
  if existing >= 0:
    overlays.openIds.delete(existing)
    overlays.openIds.add(id)
    return
  overlays.prevFocusByOverlay[id] = input.focusedId
  overlays.openIds.add(id)
  events.add(UiEvent(kind: evOverlayOpen, targetId: id, rowIndex: NoRow))
  if nodes[idx].overlay.trapFocus:
    var firstIdx = -1
    for i in 0 .. nodes.high:
      if isFocusableInOverlay(nodes, i, id):
        if firstIdx < 0: firstIdx = i
        if nodes[i].kind == nkTextInput:
          firstIdx = i
          break
    if firstIdx >= 0:
      setFocus(input, nodes[firstIdx].id, events)
    elif input.focusedId.len > 0:
      setFocus(input, "", events)

proc closeOverlay*(overlays: var OverlayState; nodes: openArray[InteractiveNode];
                   id: string; input: var UiInputState; events: var seq[UiEvent]) =
  let pos = overlays.openIds.find(id)
  if pos < 0:
    return
  overlays.openIds.delete(pos)
  events.add(UiEvent(kind: evOverlayClose, targetId: id, rowIndex: NoRow))

  let focIdx = if input.focusedId.len > 0: findNodeIndex(nodes, input.focusedId) else: -1
  let shouldRestore = (focIdx >= 0 and belongsToOverlay(nodes, focIdx, id)) or
    (input.focusedId.len == 0 and id in overlays.prevFocusByOverlay)
  if shouldRestore:
    let prevId = if id in overlays.prevFocusByOverlay: overlays.prevFocusByOverlay[id] else: ""
    let pIdx = if prevId.len > 0: findNodeIndex(nodes, prevId) else: -1
    if pIdx >= 0 and not nodes[pIdx].disabled and nodes[pIdx].visible:
      setFocus(input, prevId, events)
    else:
      setFocus(input, "", events)
  overlays.prevFocusByOverlay.del(id)

  if input.activeId.len > 0:
    let aIdx = findNodeIndex(nodes, input.activeId)
    if aIdx >= 0 and belongsToOverlay(nodes, aIdx, id):
      input.activeId = ""
  if input.hoveredId.len > 0:
    let hIdx = findNodeIndex(nodes, input.hoveredId)
    if hIdx >= 0 and belongsToOverlay(nodes, hIdx, id):
      events.add(UiEvent(kind: evMouseLeave, targetId: input.hoveredId, rowIndex: NoRow))
      input.hoveredId = ""

proc toggleOverlay*(overlays: var OverlayState; nodes: openArray[InteractiveNode];
                    id: string; input: var UiInputState; events: var seq[UiEvent]) =
  if overlays.isOverlayOpen(id):
    closeOverlay(overlays, nodes, id, input, events)
  else:
    openOverlay(overlays, nodes, id, input, events)

proc cycleFocusInTrap(nodes: openArray[InteractiveNode]; overlayId: string;
                      shiftDown: bool; input: var UiInputState;
                      events: var seq[UiEvent]): bool =
  var targets: seq[string] = @[]
  var curPos = -1
  for i in 0 .. nodes.high:
    if isFocusableInOverlay(nodes, i, overlayId):
      if nodes[i].id == input.focusedId:
        curPos = targets.len
      targets.add(nodes[i].id)
  if targets.len == 0:
    return true
  let nextPos =
    if curPos < 0: (if shiftDown: targets.high else: 0)
    elif shiftDown: (curPos + targets.len - 1) mod targets.len
    else: (curPos + 1) mod targets.len
  setFocus(input, targets[nextPos], events)
  result = true

func isHitCandidate(n: InteractiveNode): bool {.inline.} =
  if n.disabled or n.kind == nkPanel: return false
  if n.kind == nkRichText:
    for sp in n.spans:
      if sp.href.len > 0: return true
    return false
  result = true

func isMotionClipVisible(screen: ScreenIR; animator: AnimatorState; input: UiInputState;
                         nodeIdx: int; px, py: float32): bool =
  var cid = screen.nodes[nodeIdx].parentClipId
  var steps = 0
  while cid.len > 0 and steps <= screen.nodes.len:
    let cIdx = findNodeIndex(screen.nodes, cid)
    if cIdx < 0: return false
    let cm = resolveNodeMotion(animator, screen, cIdx, input)
    if not cm.visible or not rectContains(cm.rect, px, py): return false
    cid = screen.nodes[cIdx].parentClipId
    inc steps
  result = cid.len == 0

proc hitTestWithOverlays*(screen: ScreenIR; overlays: OverlayState;
                          animator: AnimatorState; input: UiInputState;
                          px, py: float32): string =
  ## Reverse Z-order hit-testing across active overlay layers first, blocking background behind modals.
  for oIdx in countdown(overlays.openIds.high, 0):
    let ovId = overlays.openIds[oIdx]
    let ovNodeIdx = findNodeIndex(screen.nodes, ovId)
    if ovNodeIdx < 0: continue
    for i in countdown(screen.nodes.high, 0):
      let n = screen.nodes[i]
      if not isHitCandidate(n) or not belongsToOverlay(screen.nodes, i, ovId):
        continue
      if not isAncestorTreeVisible(screen.nodes, i): continue
      let rm = resolveNodeMotion(animator, screen, i, input)
      if not rm.visible or not rectContains(rm.rect, px, py):
        continue
      if not isMotionClipVisible(screen, animator, input, i, px, py): continue
      return n.id
    if screen.nodes[ovNodeIdx].overlay.kind in {okModal, okDrawer, okPopover}:
      return ""

  for i in countdown(screen.nodes.high, 0):
    let n = screen.nodes[i]
    if not isHitCandidate(n) or rootOverlayForNode(screen.nodes, i).len > 0:
      continue
    if not isAncestorTreeVisible(screen.nodes, i): continue
    let rm = resolveNodeMotion(animator, screen, i, input)
    if not rm.visible or not rectContains(rm.rect, px, py):
      continue
    if not isMotionClipVisible(screen, animator, input, i, px, py): continue
    return n.id
  result = ""

proc updateTooltips(screen: ScreenIR; overlays: var OverlayState;
                    input: var UiInputState; dt: float32; events: var seq[UiEvent]) =
  if input.hoveredId != overlays.hoverTriggerId:
    overlays.hoverTriggerId = input.hoveredId
    overlays.hoverElapsed = 0.0'f32
  elif overlays.hoverTriggerId.len > 0:
    overlays.hoverElapsed += dt

  for n in screen.nodes:
    if n.overlay.kind != okTooltip or n.overlay.triggerId.len == 0:
      continue
    let onTrigger = input.hoveredId == n.overlay.triggerId
    let onTooltip = input.hoveredId == n.id
    if onTrigger and overlays.hoverElapsed >= TooltipHoverDelaySec and not overlays.isOverlayOpen(n.id):
      openOverlay(overlays, screen.nodes, n.id, input, events)
    elif not onTrigger and not onTooltip and overlays.isOverlayOpen(n.id):
      closeOverlay(overlays, screen.nodes, n.id, input, events)

func hasPendingTooltip*(screen: ScreenIR; overlays: OverlayState): bool =
  if overlays.hoverTriggerId.len == 0 or overlays.hoverElapsed >= TooltipHoverDelaySec:
    return false
  for n in screen.nodes:
    if n.overlay.kind == okTooltip and n.overlay.triggerId == overlays.hoverTriggerId and
       not overlays.isOverlayOpen(n.id):
      return true
  result = false

proc updateOverlaysAndInteraction*(screen: ScreenIR; overlays: var OverlayState;
                                   animator: AnimatorState; input: var UiInputState;
                                   keyEv: TextInputEvent; dt: float32;
                                   events: var seq[UiEvent]): tuple[consumedKey, consumedClick: bool] =
  ## Steps Escape/Tab overlay shortcuts, outside-click dismissal, hover tooltips, and overlay-scoped pointer hits.
  if keyEv.keyAction == kaEscape and overlays.openIds.len > 0:
    let topId = overlays.openIds[^1]
    let topIdx = findNodeIndex(screen.nodes, topId)
    if topIdx >= 0 and screen.nodes[topIdx].overlay.closeOnEsc:
      closeOverlay(overlays, screen.nodes, topId, input, events)
      result.consumedKey = true

  if keyEv.keyAction == kaTab and not result.consumedKey:
    let trapIdx = topTrapOverlayIdx(screen.nodes, overlays)
    if trapIdx >= 0:
      result.consumedKey = cycleFocusInTrap(
        screen.nodes, screen.nodes[trapIdx].id, keyEv.shiftDown, input, events
      )

  var hitId = hitTestWithOverlays(screen, overlays, animator, input, input.mouseX, input.mouseY)
  if input.mouseJustPressed and hitId.len == 0:
    let topBlockIdx = topBlockingOverlayIdx(screen.nodes, overlays)
    if topBlockIdx >= 0:
      let topOv = screen.nodes[topBlockIdx]
      let topRect = resolveNodeMotion(animator, screen, topBlockIdx, input).rect
      if not rectContains(topRect, input.mouseX, input.mouseY):
        result.consumedClick = true
        if topOv.overlay.closeOnClickOutside:
          closeOverlay(overlays, screen.nodes, topOv.id, input, events)
          hitId = ""

  if input.mouseDown and input.activeId.len > 0 and hitId != input.activeId:
    let aIdx = findNodeIndex(screen.nodes, input.activeId)
    hitId =
      if aIdx >= 0 and rectContains(resolveNodeMotion(animator, screen, aIdx, input).rect, input.mouseX, input.mouseY):
        input.activeId
      else: ""

  if hitId != input.hoveredId:
    if input.hoveredId.len > 0:
      events.add(UiEvent(kind: evMouseLeave, targetId: input.hoveredId, rowIndex: NoRow))
    if hitId.len > 0:
      events.add(UiEvent(kind: evMouseEnter, targetId: hitId, rowIndex: NoRow))
    input.hoveredId = hitId

  if input.mouseJustPressed and not result.consumedClick:
    input.activeId = hitId
    if hitId != input.focusedId:
      setFocus(input, hitId, events)
    input.caretBlinkTimer = 0.0'f32
    input.caretVisible = true

  if input.mouseJustReleased:
    if input.activeId.len > 0 and input.activeId == hitId:
      events.add(UiEvent(kind: evClick, targetId: input.activeId, rowIndex: NoRow))
      for n in screen.nodes:
        if n.overlay.kind in {okModal, okDrawer, okPopover} and n.overlay.triggerId == input.activeId:
          toggleOverlay(overlays, screen.nodes, n.id, input, events)
    input.activeId = ""

  updateTooltips(screen, overlays, input, dt, events)
