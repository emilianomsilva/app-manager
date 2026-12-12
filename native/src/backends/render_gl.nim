## OpenGL 3.3 Core batched renderer for Phase 7 rich visuals, media, and glyphs.
## Layer 3 (backends): imports contracts/* and sibling backend modules ONLY.

import std/[math, tables, unicode]
import contracts/[draw_cmd, geometry, nodes, style]
import ./[font_stb, gl_loader, gl_shaders, image_stb, visual_math]

const
  RectFloats = 34
  ShadowFloats = 12
  GradFloats = 4
  ImageFloats = 16
  TextFloats = 8
  PathFloats = 6

type
  GlImageTex = object
    texId: GlUint
    w, h: int32

  GlRenderer* = ref object
    gl: GlProcs
    font: FontEngine
    rectProg, shadowProg, gradProg, imageProg, textProg, pathProg: GlUint
    rectVao, rectVbo, shadowVao, shadowVbo, gradVao, gradVbo: GlUint
    imageVao, imageVbo, textVao, textVbo, pathVao, pathVbo: GlUint
    atlasTex: GlUint
    images: Table[string, GlImageTex]
    uRectVp, uShadowVp, uTextVp, uTextAtlas, uImageVp, uImageTex, uPathVp: GlInt
    uGradVp, uGradHalf, uGradRadii, uGradKind, uGradAngle, uGradCenter: GlInt
    uGradCount, uGradOffsets, uGradColors: GlInt
    rectVerts, shadowVerts, textVerts, pathVerts: seq[float32]
    clipStack: seq[Rect]
    logicalW, logicalH, dpiScale, dpiScaleY: float32

func intersectRect*(a, b: Rect): Rect =
  let x0 = max(a.x, b.x); let y0 = max(a.y, b.y)
  let x1 = min(a.x + a.w, b.x + b.w); let y1 = min(a.y + a.h, b.y + b.h)
  result = Rect(x: x0, y: y0, w: max(0.0'f32, x1 - x0), h: max(0.0'f32, y1 - y0))

proc setupVao(gl: GlProcs; vao, vbo: var GlUint; totalFloats: int; comps: openArray[int]) =
  gl.genVertexArrays(1, addr vao); gl.genBuffers(1, addr vbo)
  gl.bindVertexArray(vao); gl.bindBuffer(GlArrayBuffer, vbo)
  let strideBytes = GlSizei(totalFloats * sizeof(float32))
  var off = 0
  for idx, c in comps:
    gl.enableVertexAttribArray(GlUint(idx))
    # OpenGL vertexAttribPointer encodes VBO byte offset as void* pointer.
    gl.vertexAttribPointer(GlUint(idx), GlInt(c), GlFloatType, GlFalse, strideBytes, cast[pointer](off * sizeof(float32)))
    off += c

proc flushBuf(r: GlRenderer; prog, vao, vbo: GlUint; uVp: GlInt;
              verts: var seq[float32]; floatsPerVert: int) =
  if verts.len == 0: return
  r.gl.useProgram(prog)
  r.gl.uniform2f(uVp, r.logicalW, r.logicalH)
  r.gl.bindVertexArray(vao); r.gl.bindBuffer(GlArrayBuffer, vbo)
  r.gl.bufferData(GlArrayBuffer, verts.len * sizeof(float32), addr verts[0], GlDynamicDraw)
  r.gl.drawArrays(GlTriangles, 0, GlSizei(verts.len div floatsPerVert))
  verts.setLen(0)

proc flushText(r: GlRenderer) =
  if r.textVerts.len == 0: return
  r.gl.useProgram(r.textProg); r.gl.uniform1i(r.uTextAtlas, 0)
  r.gl.activeTexture(GlTexture0); r.gl.bindTexture(GlTexture2D, r.atlasTex)
  r.flushBuf(r.textProg, r.textVao, r.textVbo, r.uTextVp, r.textVerts, TextFloats)

proc flushAll(r: GlRenderer) =
  r.flushBuf(r.shadowProg, r.shadowVao, r.shadowVbo, r.uShadowVp, r.shadowVerts, ShadowFloats)
  r.flushBuf(r.rectProg, r.rectVao, r.rectVbo, r.uRectVp, r.rectVerts, RectFloats)
  r.flushBuf(r.pathProg, r.pathVao, r.pathVbo, r.uPathVp, r.pathVerts, PathFloats)
  r.flushText()

proc applyScissor(r: GlRenderer; rect: Rect) =
  r.gl.enable(GlScissorTest)
  r.gl.scissor(GlInt(floor(rect.x * r.dpiScale)),
               GlInt(floor((r.logicalH - (rect.y + rect.h)) * r.dpiScaleY)),
               GlSizei(max(0.0'f32, ceil(rect.w * r.dpiScale))),
               GlSizei(max(0.0'f32, ceil(rect.h * r.dpiScaleY))))

proc registerImages*(r: GlRenderer; assets: openArray[ImageAsset]) =
  for _, info in r.images:
    var tid = info.texId
    r.gl.deleteTextures(1, addr tid)
  r.images.clear()
  for a in assets:
    if a.dataBase64.len == 0: continue
    let decoded = decodeBase64Image(a.dataBase64)
    var tid: GlUint = 0
    r.gl.genTextures(1, addr tid); r.gl.bindTexture(GlTexture2D, tid)
    r.gl.pixelStorei(GlUnpackAlignment, 1)
    # Phase 18.2: trilinear minification (mipmaps generated after upload);
    # magnification stays plain LINEAR so integer-upscaled pixel art is unchanged.
    r.gl.texParameteri(GlTexture2D, GlTextureMinFilter, GlLinearMipmapLinear)
    r.gl.texParameteri(GlTexture2D, GlTextureMagFilter, GlLinear)
    r.gl.texParameteri(GlTexture2D, GlTextureWrapS, GlClampToEdge)
    r.gl.texParameteri(GlTexture2D, GlTextureWrapT, GlClampToEdge)
    r.gl.texImage2D(GlTexture2D, 0, GlRgba8, decoded.width, decoded.height, 0, GlRgba, GlUnsignedByte, unsafeAddr decoded.rgba[0])
    r.gl.generateMipmap(GlTexture2D)
    r.images[a.id] = GlImageTex(texId: tid, w: decoded.width, h: decoded.height)

proc initGlRenderer*(getProc: GlGetProc; font: FontEngine): GlRenderer =
  let gl = loadGlProcs(getProc)
  let r = GlRenderer(
    gl: gl, font: font,
    rectProg: linkGlProgram(gl, RectVertSrc, RectFragSrc), shadowProg: linkGlProgram(gl, ShadowVertSrc, ShadowFragSrc),
    gradProg: linkGlProgram(gl, GradVertSrc, GradFragSrc), imageProg: linkGlProgram(gl, ImageVertSrc, ImageFragSrc),
    textProg: linkGlProgram(gl, TextVertSrc, TextFragSrc), pathProg: linkGlProgram(gl, PathVertSrc, PathFragSrc),
    images: initTable[string, GlImageTex](),
    rectVerts: newSeqOfCap[float32](1024), shadowVerts: newSeqOfCap[float32](256),
    textVerts: newSeqOfCap[float32](2048), pathVerts: newSeqOfCap[float32](512), clipStack: @[],
    logicalW: 1000.0'f32, logicalH: 700.0'f32, dpiScale: 1.0'f32, dpiScaleY: 1.0'f32
  )
  r.uRectVp = gl.getUniformLocation(r.rectProg, "uViewportSize".cstring)
  r.uShadowVp = gl.getUniformLocation(r.shadowProg, "uViewportSize".cstring)
  r.uTextVp = gl.getUniformLocation(r.textProg, "uViewportSize".cstring)
  r.uTextAtlas = gl.getUniformLocation(r.textProg, "uAtlas".cstring)
  r.uImageVp = gl.getUniformLocation(r.imageProg, "uViewportSize".cstring)
  r.uImageTex = gl.getUniformLocation(r.imageProg, "uImage".cstring)
  r.uPathVp = gl.getUniformLocation(r.pathProg, "uViewportSize".cstring)
  r.uGradVp = gl.getUniformLocation(r.gradProg, "uViewportSize".cstring)
  r.uGradHalf = gl.getUniformLocation(r.gradProg, "uHalfSize".cstring)
  r.uGradRadii = gl.getUniformLocation(r.gradProg, "uRadii".cstring)
  r.uGradKind = gl.getUniformLocation(r.gradProg, "uKind".cstring)
  r.uGradAngle = gl.getUniformLocation(r.gradProg, "uAngleRad".cstring)
  r.uGradCenter = gl.getUniformLocation(r.gradProg, "uCenter".cstring)
  r.uGradCount = gl.getUniformLocation(r.gradProg, "uStopCount".cstring)
  r.uGradOffsets = gl.getUniformLocation(r.gradProg, "uOffsets[0]".cstring)
  r.uGradColors = gl.getUniformLocation(r.gradProg, "uStopColors[0]".cstring)

  setupVao(gl, r.rectVao, r.rectVbo, RectFloats, [2, 2, 2, 4, 4, 4, 4, 4, 4, 4])
  setupVao(gl, r.shadowVao, r.shadowVbo, ShadowFloats, [2, 2, 2, 2, 4])
  setupVao(gl, r.gradVao, r.gradVbo, GradFloats, [2, 2])
  setupVao(gl, r.imageVao, r.imageVbo, ImageFloats, [2, 2, 2, 2, 4, 4])
  setupVao(gl, r.textVao, r.textVbo, TextFloats, [2, 2, 4])
  setupVao(gl, r.pathVao, r.pathVbo, PathFloats, [2, 4])

  gl.genTextures(1, addr r.atlasTex); gl.bindTexture(GlTexture2D, r.atlasTex)
  gl.pixelStorei(GlUnpackAlignment, 1)
  gl.texParameteri(GlTexture2D, GlTextureMinFilter, GlNearest); gl.texParameteri(GlTexture2D, GlTextureMagFilter, GlNearest)
  gl.texParameteri(GlTexture2D, GlTextureWrapS, GlClampToEdge); gl.texParameteri(GlTexture2D, GlTextureWrapT, GlClampToEdge)
  var zeroTex = newSeq[uint8](int(AtlasSize * AtlasSize))
  gl.texImage2D(GlTexture2D, 0, GlR8, AtlasSize, AtlasSize, 0, GlRed, GlUnsignedByte, addr zeroTex[0])

  r.font.setAtlasCallbacks(
    proc (x, y, w, h: int32; pixels: openArray[uint8]) {.gcsafe, raises: [].} =
      if pixels.len > 0:
        r.gl.bindTexture(GlTexture2D, r.atlasTex); r.gl.pixelStorei(GlUnpackAlignment, 1)
        r.gl.texSubImage2D(GlTexture2D, 0, x, y, w, h, GlRed, GlUnsignedByte, unsafeAddr pixels[0]),
    proc () {.gcsafe, raises: [].} =
      r.flushText()
      var blank = newSeq[uint8](int(AtlasSize * AtlasSize))
      r.gl.bindTexture(GlTexture2D, r.atlasTex)
      r.gl.texImage2D(GlTexture2D, 0, GlR8, AtlasSize, AtlasSize, 0, GlRed, GlUnsignedByte, addr blank[0])
  )
  result = r

proc pushRect(r: GlRenderer; rect: Rect; radii: CornerRadii; edges: EdgeInsets; fillColor: Color; ec: EdgeColors) =
  if rect.w <= 0.0'f32 or rect.h <= 0.0'f32: return
  r.flushBuf(r.shadowProg, r.shadowVao, r.shadowVbo, r.uShadowVp, r.shadowVerts, ShadowFloats)
  r.flushBuf(r.pathProg, r.pathVao, r.pathVbo, r.uPathVp, r.pathVerts, PathFloats); r.flushText()
  let sx = round(rect.x * r.dpiScale) / r.dpiScale
  let sy = round(rect.y * r.dpiScaleY) / r.dpiScaleY
  let sw = max(round(rect.w * r.dpiScale), 1.0'f32) / r.dpiScale
  let sh = max(round(rect.h * r.dpiScaleY), 1.0'f32) / r.dpiScaleY
  if sw <= 0.0'f32 or sh <= 0.0'f32: return
  let hw = sw * 0.5'f32; let hh = sh * 0.5'f32; const p = 1.0'f32
  let x0 = sx - p; let y0 = sy - p; let x1 = sx + sw + p; let y1 = sy + sh + p
  let lx0 = -hw - p; let lx1 = hw + p; let ly0 = -hh - p; let ly1 = hh + p
  let fc = colorF4(fillColor); let et = colorF4(ec.top); let er = colorF4(ec.right)
  let eb = colorF4(ec.bottom); let el = colorF4(ec.left)
  for xy in [(x0, y0, lx0, ly0), (x1, y0, lx1, ly0), (x1, y1, lx1, ly1),
             (x0, y0, lx0, ly0), (x1, y1, lx1, ly1), (x0, y1, lx0, ly1)]:
    r.rectVerts.add([xy[0], xy[1], xy[2], xy[3], hw, hh, radii.topLeft, radii.topRight, radii.bottomRight, radii.bottomLeft,
      edges.top, edges.right, edges.bottom, edges.left, fc[0], fc[1], fc[2], fc[3], et[0], et[1], et[2], et[3],
      er[0], er[1], er[2], er[3], eb[0], eb[1], eb[2], eb[3], el[0], el[1], el[2], el[3]])

proc emitShadow(r: GlRenderer; rc: Rect; rad: CornerRadii; offX, offY, blur, spread: float32; col: Color) =
  if rc.w <= 0.0'f32 or rc.h <= 0.0'f32: return
  r.flushBuf(r.rectProg, r.rectVao, r.rectVbo, r.uRectVp, r.rectVerts, RectFloats)
  r.flushBuf(r.pathProg, r.pathVao, r.pathVbo, r.uPathVp, r.pathVerts, PathFloats); r.flushText()
  let hw = max(1.0'f32, rc.w + spread * 2.0'f32) * 0.5'f32
  let hh = max(1.0'f32, rc.h + spread * 2.0'f32) * 0.5'f32
  let pad = ceil(max(1.5'f32, blur * 1.6'f32))
  let cx = rc.x + rc.w * 0.5'f32 + offX; let cy = rc.y + rc.h * 0.5'f32 + offY
  let lx0 = -hw - pad; let lx1 = hw + pad; let ly0 = -hh - pad; let ly1 = hh + pad
  let sc = colorF4(col)
  for xy in [(cx + lx0, cy + ly0, lx0, ly0), (cx + lx1, cy + ly0, lx1, ly0), (cx + lx1, cy + ly1, lx1, ly1),
             (cx + lx0, cy + ly0, lx0, ly0), (cx + lx1, cy + ly1, lx1, ly1), (cx + lx0, cy + ly1, lx0, ly1)]:
    r.shadowVerts.add([xy[0], xy[1], xy[2], xy[3], hw, hh, rad.topLeft, blur, sc[0], sc[1], sc[2], sc[3]])

proc emitGradient(r: GlRenderer; rc: Rect; rad: CornerRadii; g: GradientSpec; ew: EdgeInsets; ec: EdgeColors) =
  if rc.w <= 0.0'f32 or rc.h <= 0.0'f32: return
  r.flushAll()
  let sx = round(rc.x * r.dpiScale) / r.dpiScale
  let sy = round(rc.y * r.dpiScaleY) / r.dpiScaleY
  let sw = max(round(rc.w * r.dpiScale), 1.0'f32) / r.dpiScale
  let sh = max(round(rc.h * r.dpiScaleY), 1.0'f32) / r.dpiScaleY
  let hw = sw * 0.5'f32; let hh = sh * 0.5'f32; const p = 1.0'f32
  var offs: array[8, float32]; var cols: array[32, float32]
  let cnt = min(8, g.stops.len)
  for i in 0 ..< cnt:
    offs[i] = g.stops[i].offset
    let cf = colorF4(g.stops[i].color)
    cols[i * 4 + 0] = cf[0]; cols[i * 4 + 1] = cf[1]; cols[i * 4 + 2] = cf[2]; cols[i * 4 + 3] = cf[3]
  let x0 = sx - p; let y0 = sy - p; let x1 = sx + sw + p; let y1 = sy + sh + p
  let lx0 = -hw - p; let lx1 = hw + p; let ly0 = -hh - p; let ly1 = hh + p
  var verts = [x0, y0, lx0, ly0, x1, y0, lx1, ly0, x1, y1, lx1, ly1,
               x0, y0, lx0, ly0, x1, y1, lx1, ly1, x0, y1, lx0, ly1]
  r.gl.useProgram(r.gradProg); r.gl.uniform2f(r.uGradVp, r.logicalW, r.logicalH)
  r.gl.uniform2f(r.uGradHalf, hw, hh); r.gl.uniform4f(r.uGradRadii, rad.topLeft, rad.topRight, rad.bottomRight, rad.bottomLeft)
  r.gl.uniform1i(r.uGradKind, if g.kind == gkLinear: 1 else: 2)
  r.gl.uniform1f(r.uGradAngle, g.angleDeg * PI / 180.0'f32); r.gl.uniform2f(r.uGradCenter, g.cx, g.cy)
  r.gl.uniform1i(r.uGradCount, GlInt(cnt)); r.gl.uniform1fv(r.uGradOffsets, 8, addr offs[0])
  r.gl.uniform4fv(r.uGradColors, 8, addr cols[0])
  r.gl.bindVertexArray(r.gradVao); r.gl.bindBuffer(GlArrayBuffer, r.gradVbo)
  r.gl.bufferData(GlArrayBuffer, verts.len * sizeof(float32), addr verts[0], GlDynamicDraw)
  r.gl.drawArrays(GlTriangles, 0, 6)
  if ew.top > 0.0'f32 or ew.right > 0.0'f32 or ew.bottom > 0.0'f32 or ew.left > 0.0'f32:
    r.pushRect(rc, rad, ew, Color(), ec)

proc emitImage(r: GlRenderer; rc: Rect; rad: CornerRadii; id: string; tint: Color) =
  if id notin r.images or rc.w <= 0.0'f32 or rc.h <= 0.0'f32: return
  r.flushAll()
  let sx = round(rc.x * r.dpiScale) / r.dpiScale
  let sy = round(rc.y * r.dpiScaleY) / r.dpiScaleY
  let sw = max(round(rc.w * r.dpiScale), 1.0'f32) / r.dpiScale
  let sh = max(round(rc.h * r.dpiScaleY), 1.0'f32) / r.dpiScaleY
  let hw = sw * 0.5'f32; let hh = sh * 0.5'f32; let tc = colorF4(tint); const p = 1.0'f32
  let x0 = sx - p; let y0 = sy - p; let x1 = sx + sw + p; let y1 = sy + sh + p
  let lx0 = -hw - p; let lx1 = hw + p; let ly0 = -hh - p; let ly1 = hh + p
  var verts: seq[float32] = @[]
  for xy in [(x0, y0, -p / sw, -p / sh, lx0, ly0), (x1, y0, 1.0'f32 + p / sw, -p / sh, lx1, ly0),
             (x1, y1, 1.0'f32 + p / sw, 1.0'f32 + p / sh, lx1, ly1), (x0, y0, -p / sw, -p / sh, lx0, ly0),
             (x1, y1, 1.0'f32 + p / sw, 1.0'f32 + p / sh, lx1, ly1), (x0, y1, -p / sw, 1.0'f32 + p / sh, lx0, ly1)]:
    verts.add([xy[0], xy[1], xy[2], xy[3], xy[4], xy[5], hw, hh,
      rad.topLeft, rad.topRight, rad.bottomRight, rad.bottomLeft, tc[0], tc[1], tc[2], tc[3]])
  r.gl.useProgram(r.imageProg); r.gl.uniform1i(r.uImageTex, 0)
  r.gl.activeTexture(GlTexture0); r.gl.bindTexture(GlTexture2D, r.images[id].texId)
  r.flushBuf(r.imageProg, r.imageVao, r.imageVbo, r.uImageVp, verts, ImageFloats)

proc emitPath(r: GlRenderer; pts: openArray[float32]; closed: bool; fillCol, strokeCol: Color; strokeW: float32) =
  if pts.len < 4: return
  r.flushBuf(r.shadowProg, r.shadowVao, r.shadowVbo, r.uShadowVp, r.shadowVerts, ShadowFloats)
  r.flushBuf(r.rectProg, r.rectVao, r.rectVbo, r.uRectVp, r.rectVerts, RectFloats); r.flushText()
  if closed and fillCol.a > 0'u8:
    let fc = colorF4(fillCol); let tris = triangulatePolygon(pts); var i = 0
    while i + 1 < tris.len: r.pathVerts.add([tris[i], tris[i + 1], fc[0], fc[1], fc[2], fc[3]]); i += 2
  if strokeW > 0.0'f32 and strokeCol.a > 0'u8:
    let sc = colorF4(strokeCol); let tris = buildStrokeQuads(pts, closed, strokeW); var i = 0
    while i + 1 < tris.len: r.pathVerts.add([tris[i], tris[i + 1], sc[0], sc[1], sc[2], sc[3]]); i += 2

proc emitTextCmd(r: GlRenderer; x, y, lineHeight: float32; text: string; fontSize: float32;
                 fontWeight: int32; color: Color; italic, monospace: bool) =
  if text.len == 0: return
  r.flushBuf(r.shadowProg, r.shadowVao, r.shadowVbo, r.uShadowVp, r.shadowVerts, ShadowFloats)
  r.flushBuf(r.rectProg, r.rectVao, r.rectVbo, r.uRectVp, r.rectVerts, RectFloats)
  r.flushBuf(r.pathProg, r.pathVao, r.pathVbo, r.uPathVp, r.pathVerts, PathFloats)
  let (asc, desc) = r.font.getVerticalMetrics(fontSize, fontWeight, monospace)
  let rawBaseline = y + (lineHeight - (asc - desc)) * 0.5'f32 + asc
  let baselineY = round(rawBaseline * r.dpiScaleY) / r.dpiScaleY
  let col = colorF4(color)
  var penX = x; var prevCp = 0'i32; var hasPrev = false
  for rune in runes(text):
    let cp = int32(rune)
    if hasPrev: penX += r.font.getKernLogical(prevCp, cp, fontSize, fontWeight, monospace)
    let g = r.font.ensureGlyph(cp, fontSize, fontWeight, r.dpiScale, italic, monospace)
    if g.bmpW > 0'i32 and g.bmpH > 0'i32:
      let snapPen = round(penX * r.dpiScale) / r.dpiScale
      let gx = snapPen + float32(g.offX) / r.dpiScale
      let gy = baselineY + float32(g.offY) / r.dpiScaleY
      let gw = float32(g.bmpW) / r.dpiScale; let gh = float32(g.bmpH) / r.dpiScaleY
      for v in [(gx, gy, g.u0, g.v0), (gx + gw, gy, g.u1, g.v0), (gx + gw, gy + gh, g.u1, g.v1),
                (gx, gy, g.u0, g.v0), (gx + gw, gy + gh, g.u1, g.v1), (gx, gy + gh, g.u0, g.v1)]:
        r.textVerts.add([v[0], v[1], v[2], v[3], col[0], col[1], col[2], col[3]])
    penX += g.advanceLogical; prevCp = cp; hasPrev = true

proc beginPassSetup(r: GlRenderer; logicalW, logicalH, drawableW, drawableH: int32) =
  r.logicalW = max(1.0'f32, float32(logicalW)); r.logicalH = max(1.0'f32, float32(logicalH))
  r.dpiScale = max(0.5'f32, float32(drawableW) / r.logicalW)
  r.dpiScaleY = max(0.5'f32, float32(drawableH) / r.logicalH)
  r.clipStack.setLen(0)
  r.gl.viewport(0, 0, drawableW, drawableH); r.gl.disable(GlScissorTest)

proc applyBlendMode(r: GlRenderer; mode: int32) =
  ## Phase 18.1: DrawCmd.blend (0 normal / 1 additive / 2 multiply) triples.
  case mode
  of 1'i32: r.gl.blendFunc(GlSrcAlpha, GlOne)
  of 2'i32: r.gl.blendFunc(GlDstColor, GlZero)
  else: r.gl.blendFunc(GlSrcAlpha, GlOneMinusSrcAlpha)

proc dispatchCmds(r: GlRenderer; cmds: openArray[DrawCmd]) =
  r.gl.enable(GlBlend); r.gl.blendFunc(GlSrcAlpha, GlOneMinusSrcAlpha)
  var curBlend = 0'i32
  for cmd in cmds:
    let wantBlend =
      case cmd.kind
      of cmdRect, cmdImage, cmdPath: cmd.blend
      of cmdText, cmdClipPush, cmdClipPop, cmdShadow, cmdGradient: 0'i32
    if wantBlend != curBlend:
      r.flushAll()
      r.applyBlendMode(wantBlend)
      curBlend = wantBlend
    case cmd.kind
    of cmdRect:
      let rad = if cmd.hasRadii: cmd.radii else: CornerRadii(topLeft: cmd.radius, topRight: cmd.radius, bottomRight: cmd.radius, bottomLeft: cmd.radius)
      let ew = if cmd.hasEdgeBorders: cmd.edgeWidths else: EdgeInsets(top: cmd.borderWidth, right: cmd.borderWidth, bottom: cmd.borderWidth, left: cmd.borderWidth)
      let ec = if cmd.hasEdgeBorders: cmd.edgeColors else: EdgeColors(top: cmd.borderColor, right: cmd.borderColor, bottom: cmd.borderColor, left: cmd.borderColor)
      r.pushRect(cmd.rect, rad, ew, cmd.fillColor, ec)
    of cmdText: r.emitTextCmd(cmd.x, cmd.y, cmd.lineHeight, cmd.text, cmd.fontSize, cmd.fontWeight, cmd.color, cmd.italic, cmd.monospace)
    of cmdClipPush:
      r.flushAll()
      let eff = if r.clipStack.len == 0: cmd.clipRect else: intersectRect(r.clipStack[^1], cmd.clipRect)
      r.clipStack.add(eff); r.applyScissor(eff)
    of cmdClipPop:
      r.flushAll()
      if r.clipStack.len > 0: discard r.clipStack.pop()
      if r.clipStack.len == 0: r.gl.disable(GlScissorTest) else: r.applyScissor(r.clipStack[^1])
    of cmdShadow: r.emitShadow(cmd.shadowRect, cmd.shadowRadii, cmd.offsetX, cmd.offsetY, cmd.blurRadius, cmd.spreadRadius, cmd.shadowColor)
    of cmdGradient: r.emitGradient(cmd.gradRect, cmd.gradRadii, cmd.gradient, cmd.gradEdgeWidths, cmd.gradEdgeColors)
    of cmdImage: r.emitImage(cmd.imageRect, cmd.imageRadii, cmd.imageId, cmd.tint)
    of cmdPath: r.emitPath(cmd.points, cmd.closed, cmd.pathFillColor, cmd.strokeColor, cmd.strokeWidth)
  r.flushAll()
  if r.clipStack.len > 0: r.clipStack.setLen(0); r.gl.disable(GlScissorTest)

proc renderFrame*(r: GlRenderer; logicalW, logicalH, drawableW, drawableH: int32; clearColor: Color; cmds: openArray[DrawCmd]) =
  r.beginPassSetup(logicalW, logicalH, drawableW, drawableH)
  let cc = colorF4(clearColor)
  r.gl.clearColor(cc[0], cc[1], cc[2], cc[3]); r.gl.clear(GlColorBufferBit)
  r.dispatchCmds(cmds)

proc renderOverlayPass*(r: GlRenderer; logicalW, logicalH, drawableW, drawableH: int32; cmds: openArray[DrawCmd]) =
  ## Renders transparent 2D HUD / PixiJS stage / inspector pass without clearing framebuffer.
  if cmds.len == 0: return
  r.beginPassSetup(logicalW, logicalH, drawableW, drawableH)
  r.dispatchCmds(cmds)

proc destroy*(r: GlRenderer) =
  if r == nil: return
  for _, info in r.images:
    var tid = info.texId; r.gl.deleteTextures(1, addr tid)
  r.gl.deleteTextures(1, addr r.atlasTex)
  for v in [r.rectVbo, r.shadowVbo, r.gradVbo, r.imageVbo, r.textVbo, r.pathVbo]:
    var vb = v; r.gl.deleteBuffers(1, addr vb)
  for a in [r.rectVao, r.shadowVao, r.gradVao, r.imageVao, r.textVao, r.pathVao]:
    var va = a; r.gl.deleteVertexArrays(1, addr va)
  for p in [r.rectProg, r.shadowProg, r.gradProg, r.imageProg, r.textProg, r.pathProg]: r.gl.deleteProgram(p)
