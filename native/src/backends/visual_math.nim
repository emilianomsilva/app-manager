## Shared pure visual SDF, shadow blur, and vector geometry math for GPU & CPU renderers.
## Layer 3 (backends): imports contracts/geometry and std/math ONLY.

import std/math
import contracts/geometry

func colorF4*(c: Color): array[4, float32] {.inline.} =
  [float32(c.r) / 255.0'f32, float32(c.g) / 255.0'f32,
   float32(c.b) / 255.0'f32, float32(c.a) / 255.0'f32]

func sdBox4*(px, py, hw, hh: float32; radii: CornerRadii): float32 {.inline.} =
  ## Signed distance to rounded box centered at origin (+y downward).
  let rTop = if px > 0.0'f32: radii.topRight else: radii.topLeft
  let rBot = if px > 0.0'f32: radii.bottomRight else: radii.bottomLeft
  let rRaw = if py > 0.0'f32: rBot else: rTop
  let r = min(rRaw, min(hw, hh))
  let qx = abs(px) - hw + r
  let qy = abs(py) - hh + r
  result = min(max(qx, qy), 0.0'f32) + sqrt(max(0.0'f32, qx) * max(0.0'f32, qx) +
             max(0.0'f32, qy) * max(0.0'f32, qy)) - r

func erfApproxF32(x: float32): float32 {.inline.} =
  let s = if x >= 0.0'f32: 1.0'f32 else: -1.0'f32
  let a = abs(x)
  let t = 1.0'f32 + (0.278393'f32 + (0.230389'f32 + 0.078108'f32 * a * a) * a) * a
  let t4 = t * t * t * t
  result = s - s / t4

func boxShadowCoverage*(lx, ly, hw, hh, rad, blurRadius: float32): float32 =
  ## Analytical Gaussian integral for rounded-box shadow matching ShadowFragSrc.
  let r = min(rad, min(hw, hh))
  let sigma = max(0.5'f32, blurRadius * 0.5'f32)
  let low = -hh - 3.0'f32 * sigma
  let high = hh + 3.0'f32 * sigma
  let stepY = (high - low) / 8.0'f32
  var acc = 0.0'f32
  for i in 0 ..< 8:
    let sampleY = low + (float32(i) + 0.5'f32) * stepY
    if abs(sampleY) <= hh:
      let delta = min(hh - r - abs(sampleY), 0.0'f32)
      let curved = hw - r + sqrt(max(0.0'f32, r * r - delta * delta))
      let invRoot2Sig = 0.70710678'f32 / sigma
      let bx0 = 0.5'f32 + 0.5'f32 * erfApproxF32((lx - curved) * invRoot2Sig)
      let bx1 = 0.5'f32 + 0.5'f32 * erfApproxF32((lx + curved) * invRoot2Sig)
      let rowCov = bx1 - bx0
      let dy = ly - sampleY
      let weight = exp(-0.5'f32 * (dy * dy) / (sigma * sigma)) / (2.506628'f32 * sigma)
      acc += rowCov * weight * stepY
  result = clamp(acc, 0.0'f32, 1.0'f32)

func cross2d(ax, ay, bx, by, cx, cy: float32): float32 {.inline.} =
  (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

func ptInTri(px, py, ax, ay, bx, by, cx, cy: float32): bool {.inline.} =
  let c1 = cross2d(ax, ay, bx, by, px, py)
  let c2 = cross2d(bx, by, cx, cy, px, py)
  let c3 = cross2d(cx, cy, ax, ay, px, py)
  (c1 >= 0.0'f32 and c2 >= 0.0'f32 and c3 >= 0.0'f32) or
    (c1 <= 0.0'f32 and c2 <= 0.0'f32 and c3 <= 0.0'f32)

proc triangulatePolygon*(pts: openArray[float32]): seq[float32] =
  ## Ear-clipping triangulation returning flat triangle vertices (x0,y0,x1,y1,x2,y2,...).
  let nVerts = pts.len div 2
  if nVerts < 3:
    return @[]
  var verts: seq[int] = @[]
  var area = 0.0'f32
  for i in 0 ..< nVerts:
    verts.add(i)
    let j = (i + 1) mod nVerts
    area += pts[i * 2] * pts[j * 2 + 1] - pts[j * 2] * pts[i * 2 + 1]
  # Remove closing duplicate vertex if last == first
  if nVerts > 3 and abs(pts[0] - pts[(nVerts - 1) * 2]) < 0.01'f32 and
     abs(pts[1] - pts[(nVerts - 1) * 2 + 1]) < 0.01'f32:
    verts.setLen(nVerts - 1)
  if verts.len < 3:
    return @[]

  let windingSign = if area >= 0.0'f32: 1.0'f32 else: -1.0'f32
  result = newSeqOfCap[float32]((verts.len - 2) * 6)
  var guard = 0
  while verts.len > 3 and guard < verts.len * verts.len:
    inc guard
    var clipped = false
    for idx in 0 ..< verts.len:
      let iPrev = verts[(idx + verts.len - 1) mod verts.len]
      let iCurr = verts[idx]
      let iNext = verts[(idx + 1) mod verts.len]
      let ax = pts[iPrev * 2]; let ay = pts[iPrev * 2 + 1]
      let bx = pts[iCurr * 2]; let by = pts[iCurr * 2 + 1]
      let cx = pts[iNext * 2]; let cy = pts[iNext * 2 + 1]
      if cross2d(ax, ay, bx, by, cx, cy) * windingSign <= 0.0'f32:
        continue
      var hasInside = false
      for k in verts:
        if k == iPrev or k == iCurr or k == iNext:
          continue
        if ptInTri(pts[k * 2], pts[k * 2 + 1], ax, ay, bx, by, cx, cy):
          hasInside = true
          break
      if not hasInside:
        result.add([ax, ay, bx, by, cx, cy])
        verts.delete(idx)
        clipped = true
        break
    if not clipped:
      break
  if verts.len == 3:
    let a = verts[0]; let b = verts[1]; let c = verts[2]
    result.add([pts[a * 2], pts[a * 2 + 1], pts[b * 2], pts[b * 2 + 1], pts[c * 2], pts[c * 2 + 1]])

proc buildStrokeQuads*(pts: openArray[float32]; closed: bool; strokeW: float32): seq[float32] =
  ## Builds thick line segment triangles for polyline/closed polygon strokes.
  let nVerts = pts.len div 2
  if nVerts < 2 or strokeW <= 0.0'f32:
    return @[]
  let halfW = strokeW * 0.5'f32
  let segCount = if closed: nVerts else: nVerts - 1
  result = newSeqOfCap[float32](segCount * 12)
  for i in 0 ..< segCount:
    let j = (i + 1) mod nVerts
    let x0 = pts[i * 2]; let y0 = pts[i * 2 + 1]
    let x1 = pts[j * 2]; let y1 = pts[j * 2 + 1]
    let dx = x1 - x0; let dy = y1 - y0
    let len = sqrt(dx * dx + dy * dy)
    if len <= 0.0001'f32:
      continue
    let nx = (-dy / len) * halfW
    let ny = (dx / len) * halfW
    result.add([
      x0 + nx, y0 + ny, x1 + nx, y1 + ny, x1 - nx, y1 - ny,
      x0 + nx, y0 + ny, x1 - nx, y1 - ny, x0 - nx, y0 - ny
    ])
