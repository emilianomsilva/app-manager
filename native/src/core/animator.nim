## Deterministic per-node CSS transition retargeting, @keyframes stepping, and ancestor cascading.
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 8 & spec/ir_schema_v2.json.

import contracts/[animation_types, geometry, events, nodes, style]
import ./[easing, interaction]

export easing.solveCubicBezier, easing.lerpF32, easing.lerpColor, easing.lerpTransform,
       easing.effectiveTransform, easing.composeTransform, easing.applyTransformToRect

type
  NodeMotionState* = object
    bg*, border*, text*: ColorTrack
    opacity*, radius*: F32Track
    shadow*: ShadowTrack
    transform*: TransformTrack
    overlayProg*: F32Track
    animElapsed*: float32
    animRunning*: bool

  AnimatorState* = object
    tracks*: seq[NodeMotionState]

  ResolvedNode* = object
    visible*: bool
    rect*: Rect
    style*: VisualStyle
    transform*: Transform2D
    effOpacity*: float32

func sameTransform(a, b: Transform2D): bool {.inline.} =
  abs(a.translateX - b.translateX) < 0.001'f32 and abs(a.translateY - b.translateY) < 0.001'f32 and
    abs(a.scaleX - b.scaleX) < 0.0005'f32 and abs(a.scaleY - b.scaleY) < 0.0005'f32

func eqCol(a, b: Color): bool {.inline.} = a == b
func eqF32(a, b: float32): bool {.inline.} = abs(a - b) < 0.0005'f32
func eqShd(a, b: BoxShadow): bool {.inline.} =
  a.color == b.color and abs(a.offsetX - b.offsetX) < 0.005'f32 and
    abs(a.offsetY - b.offsetY) < 0.005'f32 and abs(a.blurRadius - b.blurRadius) < 0.005'f32 and
    abs(a.spreadRadius - b.spreadRadius) < 0.005'f32 and a.inset == b.inset

func findTransition(node: InteractiveNode; prop: TransitionProperty): tuple[found: bool, spec: TransitionSpec] =
  var allSpec = TransitionSpec()
  var hasAll = false
  for tr in node.transitions:
    if tr.property == prop:
      return (true, tr)
    elif tr.property == tpAll and not hasAll:
      allSpec = tr; hasAll = true
  result = (hasAll, allSpec)

template retargetTrack(tr, newVal, trSpec, eqFn) =
  if not eqFn(tr.targetVal, newVal):
    let sp = trSpec
    if sp.found and sp.spec.durationSec > 0.0'f32:
      tr.fromVal = tr.curVal; tr.targetVal = newVal
      tr.elapsed = 0.0'f32; tr.duration = sp.spec.durationSec
      tr.delay = sp.spec.delaySec; tr.timing = sp.spec.timing; tr.active = true
    else:
      tr.fromVal = newVal; tr.curVal = newVal; tr.targetVal = newVal; tr.active = false

func progressOf(elapsed, duration, delay: float32; timing: CubicBezier;
                done: var bool): float32 =
  if duration <= 0.0'f32 or elapsed >= delay + duration:
    done = true
    return 1.0'f32
  done = false
  if elapsed <= delay:
    return 0.0'f32
  result = solveCubicBezier(timing, clamp((elapsed - delay) / duration, 0.0'f32, 1.0'f32))

proc stepTracks(m: var NodeMotionState; dt: float32) =
  template advance(tr, lerpFn) =
    if tr.active:
      tr.elapsed += dt
      var done = false
      let e = progressOf(tr.elapsed, tr.duration, tr.delay, tr.timing, done)
      tr.curVal = if done: tr.targetVal else: lerpFn(tr.fromVal, tr.targetVal, e)
      if done: tr.active = false

  advance(m.bg, lerpColor); advance(m.border, lerpColor); advance(m.text, lerpColor)
  advance(m.opacity, lerpF32); advance(m.radius, lerpF32)
  advance(m.transform, lerpTransform); advance(m.overlayProg, lerpF32)
  if m.shadow.active:
    m.shadow.elapsed += dt
    var done = false
    let e = progressOf(m.shadow.elapsed, m.shadow.duration, m.shadow.delay, m.shadow.timing, done)
    if done:
      m.shadow.curVal = m.shadow.targetVal; m.shadow.active = false
    else:
      let a = m.shadow.fromVal; let b = m.shadow.targetVal
      m.shadow.curVal = BoxShadow(
        offsetX: lerpF32(a.offsetX, b.offsetX, e), offsetY: lerpF32(a.offsetY, b.offsetY, e),
        blurRadius: max(0.0'f32, lerpF32(a.blurRadius, b.blurRadius, e)),
        spreadRadius: lerpF32(a.spreadRadius, b.spreadRadius, e),
        color: lerpColor(a.color, b.color, e), inset: b.inset
      )

proc initAnimator*(screen: ScreenIR; openOverlayIds: openArray[string] = @[]): AnimatorState =
  result = AnimatorState(tracks: newSeq[NodeMotionState](screen.nodes.len))
  for i in 0 .. screen.nodes.high:
    let n = screen.nodes[i]
    let st = n.styleNormal
    let isOverlay = n.overlay.kind != okNone
    let isOpen = if isOverlay: (if openOverlayIds.len > 0: n.id in openOverlayIds else: n.overlayInitialOpen) else: true
    let initT =
      if isOverlay: (if isOpen: composeTransform(effectiveTransform(st), n.overlay.openTransform) else: n.overlay.closedTransform)
      else: effectiveTransform(st)
    let initOp = if isOpen: st.opacity else: 0.0'f32
    let prog = if isOpen: 1.0'f32 else: 0.0'f32
    result.tracks[i] = NodeMotionState(
      bg: ColorTrack(fromVal: st.bgColor, curVal: st.bgColor, targetVal: st.bgColor),
      border: ColorTrack(fromVal: st.borderColor, curVal: st.borderColor, targetVal: st.borderColor),
      text: ColorTrack(fromVal: st.textColor, curVal: st.textColor, targetVal: st.textColor),
      opacity: F32Track(fromVal: initOp, curVal: initOp, targetVal: initOp),
      radius: F32Track(fromVal: st.radius, curVal: st.radius, targetVal: st.radius),
      shadow: ShadowTrack(fromVal: st.shadow, curVal: st.shadow, targetVal: st.shadow),
      transform: TransformTrack(fromVal: initT, curVal: initT, targetVal: initT),
      overlayProg: F32Track(fromVal: prog, curVal: prog, targetVal: prog),
      animElapsed: 0.0'f32,
      animRunning: n.animation.name.len > 0 and n.animation.durationSec > 0.0'f32 and
        not n.animation.paused and n.animation.iterationCount != 0.0'f32
    )

proc stepAnimations*(animator: var AnimatorState; screen: ScreenIR; input: UiInputState;
                     openOverlayIds: openArray[string]; dt: float32) =
  if animator.tracks.len != screen.nodes.len:
    animator = initAnimator(screen, openOverlayIds)
  for i in 0 .. screen.nodes.high:
    let n = screen.nodes[i]
    let st = resolveStyle(n, input)
    let isOverlay = n.overlay.kind != okNone
    let isOpen = if isOverlay: n.id in openOverlayIds else: true
    let targetT =
      if isOverlay: (if isOpen: composeTransform(effectiveTransform(st), n.overlay.openTransform) else: n.overlay.closedTransform)
      else: effectiveTransform(st)
    let targetOp = if isOpen: st.opacity else: 0.0'f32
    let targetProg = if isOpen: 1.0'f32 else: 0.0'f32
    retargetTrack(animator.tracks[i].bg, st.bgColor, findTransition(n, tpBackgroundColor), eqCol)
    retargetTrack(animator.tracks[i].border, st.borderColor, findTransition(n, tpBorderColor), eqCol)
    retargetTrack(animator.tracks[i].text, st.textColor, findTransition(n, tpColor), eqCol)
    retargetTrack(animator.tracks[i].opacity, targetOp, findTransition(n, tpOpacity), eqF32)
    retargetTrack(animator.tracks[i].radius, st.radius, findTransition(n, tpBorderRadius), eqF32)
    retargetTrack(animator.tracks[i].shadow, st.shadow, findTransition(n, tpBoxShadow), eqShd)
    retargetTrack(animator.tracks[i].transform, targetT, findTransition(n, tpTransform), sameTransform)
    let ovSpec = findTransition(n, tpTransform)
    let ovSpec2 = if ovSpec.found: ovSpec else: findTransition(n, tpOpacity)
    retargetTrack(animator.tracks[i].overlayProg, targetProg, ovSpec2, eqF32)
    animator.tracks[i].stepTracks(dt)
    if animator.tracks[i].animRunning and not n.animation.paused:
      animator.tracks[i].animElapsed += dt
      if n.animation.iterationCount > 0.0'f32:
        let totalDur = n.animation.durationSec * n.animation.iterationCount
        if animator.tracks[i].animElapsed - n.animation.delaySec >= totalDur:
          animator.tracks[i].animRunning = false

func hasActiveAnimations*(animator: AnimatorState): bool =
  for t in animator.tracks:
    if t.bg.active or t.border.active or t.text.active or t.opacity.active or
       t.radius.active or t.shadow.active or t.transform.active or
       t.overlayProg.active or t.animRunning:
      return true
  result = false

func findKfIdx(defs: openArray[KeyframeDef]; name: string): int =
  for i in 0 .. defs.high:
    if defs[i].name == name: return i
  result = -1

proc resolveNodeMotion*(animator: AnimatorState; screen: ScreenIR; idx: int;
                        input: UiInputState): ResolvedNode =
  let n = screen.nodes[idx]
  var st = resolveStyle(n, input)
  var localT = effectiveTransform(st)
  if idx < animator.tracks.len:
    let m = animator.tracks[idx]
    st.bgColor = m.bg.curVal; st.borderColor = m.border.curVal; st.textColor = m.text.curVal
    st.opacity = m.opacity.curVal; st.radius = m.radius.curVal; st.shadow = m.shadow.curVal
    localT = m.transform.curVal
    if n.animation.name.len > 0:
      let kfIdx = findKfIdx(screen.animations, n.animation.name)
      if kfIdx >= 0:
        var animT = IdentityTransform
        var hasAnimT = false
        sampleKeyframes(screen.animations[kfIdx], n.animation, m.animElapsed, st, animT, hasAnimT)
        if hasAnimT: localT = composeTransform(localT, animT)

  var vis = n.visible
  if n.overlay.kind != okNone:
    vis = vis and (idx >= animator.tracks.len or animator.tracks[idx].overlayProg.curVal > 0.002'f32)
  var worldRect = applyTransformToRect(n.rect, localT)
  var worldT = localT
  var ancOp = 1.0'f32
  var ancId = n.parentId
  var steps = 0
  while ancId.len > 0 and steps < screen.nodes.len:
    let aIdx = findNodeIndex(screen.nodes, ancId)
    if aIdx < 0: break
    let ancNode = screen.nodes[aIdx]
    if not ancNode.visible or (ancNode.overlay.kind != okNone and aIdx < animator.tracks.len and animator.tracks[aIdx].overlayProg.curVal <= 0.002'f32):
      vis = false
    if aIdx < animator.tracks.len:
      let am = animator.tracks[aIdx]
      ancOp *= am.opacity.curVal
      let pt = am.transform.curVal
      let aCx = ancNode.rect.x + ancNode.rect.w * 0.5'f32
      let aCy = ancNode.rect.y + ancNode.rect.h * 0.5'f32
      let cCx = worldRect.x + worldRect.w * 0.5'f32
      let cCy = worldRect.y + worldRect.h * 0.5'f32
      let newCx = aCx + pt.translateX + (cCx - aCx) * pt.scaleX
      let newCy = aCy + pt.translateY + (cCy - aCy) * pt.scaleY
      let nw = worldRect.w * max(0.001'f32, pt.scaleX)
      let nh = worldRect.h * max(0.001'f32, pt.scaleY)
      worldRect = Rect(x: newCx - nw * 0.5'f32, y: newCy - nh * 0.5'f32, w: nw, h: nh)
      worldT = composeTransform(pt, worldT)
    ancId = ancNode.parentId
    inc steps

  let effOp = (if n.disabled: st.opacity * 0.5'f32 else: st.opacity) * ancOp
  result = ResolvedNode(visible: vis, rect: worldRect,
                        style: scaleStyleByTransform(st, worldT), transform: worldT, effOpacity: effOp)
