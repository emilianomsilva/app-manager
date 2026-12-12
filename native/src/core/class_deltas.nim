## Pure Compiled CSS Class State Toggling over pre-baked numeric StyleDeltas (Phase 12).
## Zero CSS parser at runtime: composes baked Chrome style deltas on baseStyleNormal.

import contracts/[nodes, reactive_types, style]

func hasClass*(node: InteractiveNode; cls: string): bool {.inline.} =
  cls in node.activeClasses

proc applyActiveDeltasToStyle*(st: var VisualStyle; node: InteractiveNode) =
  for cls in node.activeClasses:
    for d in node.classDeltas:
      if d.className == cls:
        if d.hasBgColor: st.bgColor = d.bgColor
        if d.hasBorderColor: st.borderColor = d.borderColor
        if d.hasTextColor: st.textColor = d.textColor
        if d.hasBorderWidth: st.borderWidth = d.borderWidth
        if d.hasRadius: st.radius = d.radius
        if d.hasOpacity: st.opacity = d.opacity

proc applyClassDeltas*(node: var InteractiveNode) =
  ## Recomputes styleNormal (and visible if any delta controls visibility) from compiled class deltas.
  var st = node.baseStyleNormal
  applyActiveDeltasToStyle(st, node)
  node.styleNormal = st

  var anyVisDelta = false
  for d in node.classDeltas:
    if d.hasVisible:
      anyVisDelta = true
      break
  if not anyVisDelta: return

  var vis = node.baseVisible
  for cls in node.activeClasses:
    for d in node.classDeltas:
      if d.className == cls and d.hasVisible:
        vis = d.visible
  node.visible = vis

proc addClass*(node: var InteractiveNode; cls: string): bool =
  if cls.len == 0 or cls in node.activeClasses: return false
  node.activeClasses.add(cls)
  node.applyClassDeltas()
  result = true

proc removeClass*(node: var InteractiveNode; cls: string): bool =
  let idx = node.activeClasses.find(cls)
  if idx < 0: return false
  node.activeClasses.delete(idx)
  node.applyClassDeltas()
  result = true

proc toggleClass*(node: var InteractiveNode; cls: string): bool =
  if cls.len == 0: return false
  if node.hasClass(cls):
    discard node.removeClass(cls)
  else:
    discard node.addClass(cls)
  result = true
