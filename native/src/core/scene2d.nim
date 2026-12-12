## Pure PixiJS-Style Hierarchical 2D Retained Scene Graph, Camera, Particles & Compiler.
## Layer 2 (core): imports contracts/* and std/* ONLY; outputs DrawCmds usable by GPU & CPU.

import std/[algorithm, math]
import contracts/[draw_cmd, geometry, nodes, scene_types]

type
  Mat2D* = object
    a*, b*, c*, d*, tx*, ty*: float32

func mat2DIdentity*(): Mat2D {.inline.} = Mat2D(a: 1.0'f32, d: 1.0'f32)

func mat2DMul*(p, q: Mat2D): Mat2D {.inline.} =
  Mat2D(
    a: p.a * q.a + p.c * q.b, b: p.b * q.a + p.d * q.b,
    c: p.a * q.c + p.c * q.d, d: p.b * q.c + p.d * q.d,
    tx: p.a * q.tx + p.c * q.ty + p.tx, ty: p.b * q.tx + p.d * q.ty + p.ty
  )

func mat2DApply*(m: Mat2D; x, y: float32): tuple[x, y: float32] {.inline.} =
  (m.a * x + m.c * y + m.tx, m.b * x + m.d * y + m.ty)

func mat2DInverse*(m: Mat2D): tuple[ok: bool; inv: Mat2D] =
  let det = m.a * m.d - m.b * m.c
  if abs(det) <= 1e-6'f32: return (false, mat2DIdentity())
  let invD = 1.0'f32 / det
  result = (true, Mat2D(
    a: m.d * invD, b: -m.b * invD, c: -m.c * invD, d: m.a * invD,
    tx: (m.c * m.ty - m.d * m.tx) * invD, ty: (m.b * m.tx - m.a * m.ty) * invD
  ))

func nodeLocalMatrix(n: Sprite2DNode): Mat2D =
  let c = cos(n.rotationRad); let s = sin(n.rotationRad)
  let sx = if abs(n.scaleX) > 1e-4'f32: n.scaleX else: 1.0'f32
  let sy = if abs(n.scaleY) > 1e-4'f32: n.scaleY else: 1.0'f32
  let tPos = Mat2D(a: c * sx, b: s * sx, c: -s * sy, d: c * sy, tx: n.x, ty: n.y)
  let pivot = Mat2D(a: 1.0'f32, d: 1.0'f32, tx: -n.anchorX * n.width, ty: -n.anchorY * n.height)
  mat2DMul(tPos, pivot)

func sceneCameraMatrix(scene: Scene2D; viewport: Rect): Mat2D =
  let zoom = max(0.05'f32, scene.cameraZoom)
  let c = cos(-scene.cameraRotRad); let s = sin(-scene.cameraRotRad)
  let cx = viewport.x + viewport.w * 0.5'f32
  let cy = viewport.y + viewport.h * 0.5'f32
  let rotScale = Mat2D(a: c * zoom, b: s * zoom, c: -s * zoom, d: c * zoom, tx: cx, ty: cy)
  let camT = Mat2D(a: 1.0'f32, d: 1.0'f32, tx: -scene.cameraX, ty: -scene.cameraY)
  mat2DMul(rotScale, camT)

proc hitTestSubtree(node: Sprite2DNode; parentMat: Mat2D; px, py: float32): string =
  if not node.visible or node.alpha <= 0.01'f32: return ""
  let worldM = mat2DMul(parentMat, nodeLocalMatrix(node))
  var childOrder = newSeqOfCap[int](node.children.len)
  for i in 0 .. node.children.high: childOrder.add(i)
  childOrder.sort(proc (ia, ib: int): int = cmp(node.children[ia].zIndex, node.children[ib].zIndex))
  for ci in countdown(childOrder.high, 0):
    let hit = hitTestSubtree(node.children[childOrder[ci]], worldM, px, py)
    if hit.len > 0: return hit
  if node.kind != s2Container:
    let (ok, invM) = mat2DInverse(worldM)
    if ok:
      let (lx, ly) = mat2DApply(invM, px, py)
      if node.kind == s2Polygon and node.points.len >= 6:
        var inside = false
        let nPts = node.points.len div 2
        var j = nPts - 1
        for k in 0 ..< nPts:
          let xi = node.points[k * 2]; let yi = node.points[k * 2 + 1]
          let xj = node.points[j * 2]; let yj = node.points[j * 2 + 1]
          if ((yi > ly) != (yj > ly)) and (lx < (xj - xi) * (ly - yi) / ((yj - yi) + 1e-6'f32) + xi):
            inside = not inside
          j = k
        if inside: return node.id
      elif node.width > 0.0'f32 and node.height > 0.0'f32 and
           lx >= 0.0'f32 and lx <= node.width and ly >= 0.0'f32 and ly <= node.height:
        if node.kind == s2Circle:
          let rx = node.width * 0.5'f32; let ry = node.height * 0.5'f32
          let dx = (lx - rx) / rx; let dy = (ly - ry) / ry
          if dx * dx + dy * dy <= 1.0'f32: return node.id
        else:
          return node.id
  result = ""

proc hitTestScene2D*(scene: Scene2D; viewport: Rect; px, py: float32): string =
  if px < viewport.x or px > viewport.x + viewport.w or py < viewport.y or py > viewport.y + viewport.h:
    return ""
  hitTestSubtree(scene.root, sceneCameraMatrix(scene, viewport), px, py)

func sc2Alpha(c: Color; alpha: float32): Color {.inline.} =
  Color(r: c.r, g: c.g, b: c.b, a: uint8(clamp(int(round(float32(c.a) * clamp(alpha, 0.0'f32, 1.0'f32))), 0, 255)))

proc emitSpriteCmds(node: Sprite2DNode; worldM: Mat2D; effAlpha: float32; cmds: var seq[DrawCmd]) =
  let fc = sc2Alpha(node.color, effAlpha)
  let sc = sc2Alpha(node.strokeColor, effAlpha)
  let hasRot = abs(worldM.b) > 0.001'f32 or abs(worldM.c) > 0.001'f32
  case node.kind
  of s2Container: discard
  of s2Rect:
    if not hasRot:
      let (x0, y0) = mat2DApply(worldM, 0.0'f32, 0.0'f32)
      let (x1, y1) = mat2DApply(worldM, node.width, node.height)
      cmds.add(DrawCmd(kind: cmdRect, rect: Rect(x: min(x0, x1), y: min(y0, y1), w: abs(x1 - x0), h: abs(y1 - y0)),
                       blend: int32(node.blend), fillColor: fc, borderColor: sc, borderWidth: node.strokeWidth, radius: node.cornerRadius))
    else:
      let p0 = mat2DApply(worldM, 0.0'f32, 0.0'f32); let p1 = mat2DApply(worldM, node.width, 0.0'f32)
      let p2 = mat2DApply(worldM, node.width, node.height); let p3 = mat2DApply(worldM, 0.0'f32, node.height)
      cmds.add(DrawCmd(kind: cmdPath, blend: int32(node.blend), points: @[p0.x, p0.y, p1.x, p1.y, p2.x, p2.y, p3.x, p3.y],
                       closed: true, pathFillColor: fc, strokeColor: sc, strokeWidth: node.strokeWidth))
  of s2Circle:
    let segs = 20
    var pts = newSeqOfCap[float32](segs * 2)
    let rx = node.width * 0.5'f32; let ry = node.height * 0.5'f32
    for s in 0 ..< segs:
      let a = float32(s) * (2.0'f32 * PI.float32 / float32(segs))
      let pt = mat2DApply(worldM, rx + cos(a) * rx, ry + sin(a) * ry)
      pts.add(pt.x); pts.add(pt.y)
    cmds.add(DrawCmd(kind: cmdPath, blend: int32(node.blend), points: pts, closed: true, pathFillColor: fc, strokeColor: sc, strokeWidth: node.strokeWidth))
  of s2Image:
    let (p0x, p0y) = mat2DApply(worldM, 0.0'f32, 0.0'f32)
    let (p1x, p1y) = mat2DApply(worldM, node.width, 0.0'f32)
    let (p2x, p2y) = mat2DApply(worldM, node.width, node.height)
    let (p3x, p3y) = mat2DApply(worldM, 0.0'f32, node.height)
    let minX = min(min(p0x, p1x), min(p2x, p3x)); let maxX = max(max(p0x, p1x), max(p2x, p3x))
    let minY = min(min(p0y, p1y), min(p2y, p3y)); let maxY = max(max(p0y, p1y), max(p2y, p3y))
    let imgTint =
      if node.color.a > 0'u8: Color(r: node.color.r, g: node.color.g, b: node.color.b, a: fc.a)
      else: sc2Alpha(Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 255'u8), effAlpha)
    cmds.add(DrawCmd(kind: cmdImage, imageRect: Rect(x: minX, y: minY, w: maxX - minX, h: maxY - minY),
                     imageRadii: CornerRadii(topLeft: node.cornerRadius, topRight: node.cornerRadius,
                                             bottomRight: node.cornerRadius, bottomLeft: node.cornerRadius),
                     blend: int32(node.blend), imageId: node.imageId, tint: imgTint))
  of s2Polygon, s2LineStrip:
    if node.points.len >= 4:
      var pts = newSeqOfCap[float32](node.points.len)
      var i = 0
      while i + 1 < node.points.len:
        let pt = mat2DApply(worldM, node.points[i], node.points[i + 1])
        pts.add(pt.x); pts.add(pt.y); i += 2
      let isClosed = node.kind == s2Polygon
      cmds.add(DrawCmd(kind: cmdPath, blend: int32(node.blend), points: pts, closed: isClosed,
                       pathFillColor: if isClosed: fc else: Color(a: 0'u8),
                       strokeColor: sc, strokeWidth: max(1.0'f32, node.strokeWidth)))

proc compileSubtree(node: Sprite2DNode; parentMat: Mat2D; parentAlpha: float32; cmds: var seq[DrawCmd]) =
  if not node.visible or node.alpha <= 0.005'f32: return
  let effAlpha = parentAlpha * clamp(node.alpha, 0.0'f32, 1.0'f32)
  let worldM = mat2DMul(parentMat, nodeLocalMatrix(node))
  emitSpriteCmds(node, worldM, effAlpha, cmds)
  if node.children.len > 0:
    var order = newSeqOfCap[int](node.children.len)
    for i in 0 .. node.children.high: order.add(i)
    order.sort(proc (ia, ib: int): int = cmp(node.children[ia].zIndex, node.children[ib].zIndex))
    for idx in order:
      compileSubtree(node.children[idx], worldM, effAlpha, cmds)

proc compileScene2DToDrawCmds*(scene: Scene2D; viewport: Rect; cmds: var seq[DrawCmd]) =
  ## Compiles the retained hierarchical 2D PixiJS-style stage cleanly into DrawCmds.
  if viewport.w <= 0.0'f32 or viewport.h <= 0.0'f32: return
  cmds.add(DrawCmd(kind: cmdRect, rect: viewport, fillColor: scene.clearColor,
                   borderColor: Color(a: 0'u8), borderWidth: 0.0'f32, radius: 0.0'f32))
  cmds.add(DrawCmd(kind: cmdClipPush, clipRect: viewport))
  compileSubtree(scene.root, sceneCameraMatrix(scene, viewport), 1.0'f32, cmds)
  cmds.add(DrawCmd(kind: cmdClipPop))

proc emitDualScene2DOverlayCmds*(nodes: openArray[InteractiveNode]; cmds: var seq[DrawCmd]) =
  ## Emits overlay 2D HUD DrawCmds for nodes declaring BOTH scene3d and scene2d.
  for n in nodes:
    if n.visible and n.hasScene2d and n.hasScene3d and n.rect.w > 2.0'f32 and n.rect.h > 2.0'f32:
      let inner = Rect(x: n.rect.x + 1.0'f32, y: n.rect.y + 1.0'f32,
                       w: max(1.0'f32, n.rect.w - 2.0'f32), h: max(1.0'f32, n.rect.h - 2.0'f32))
      cmds.add(DrawCmd(kind: cmdClipPush, clipRect: inner))
      compileSubtree(n.scene2d.root, sceneCameraMatrix(n.scene2d, inner), 1.0'f32, cmds)
      cmds.add(DrawCmd(kind: cmdClipPop))

proc stepParticles2D*(particles: var seq[Sprite2DNode]; dt: float32; gravity = 140.0'f32) =
  var i = 0
  while i < particles.len:
    particles[i].life -= dt
    if particles[i].life <= 0.0'f32:
      particles.delete(i)
      continue
    particles[i].vy += gravity * dt
    particles[i].x += particles[i].vx * dt
    particles[i].y += particles[i].vy * dt
    particles[i].alpha = clamp(particles[i].life, 0.0'f32, 1.0'f32)
    inc i
