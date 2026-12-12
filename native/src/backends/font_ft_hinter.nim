## Optional runtime FreeType light auto-hinted glyph rasterizer (dynlib, zero -dev headers).
## Falls back cleanly when libfreetype.so.6 / freetype.dll is absent so stb_truetype always works.
## Layer 3 (backends): imports std/* ONLY.

import std/dynlib

const
  FtLoadRender* = 0x4'i32
  FtLoadForceAutohint* = 0x20'i32
  FtLoadTargetLight* = 0x10000'i32

type
  FtGenericObj {.bycopy.} = object
    data, finalizer: pointer

  FtVectorObj {.bycopy.} = object
    x, y: clong

  FtBBoxObj {.bycopy.} = object
    xMin, yMin, xMax, yMax: clong

  FtGlyphMetricsObj {.bycopy.} = object
    width, height, horiBearingX, horiBearingY, horiAdvance,
      vertBearingX, vertBearingY, vertAdvance: clong

  FtBitmapObj {.bycopy.} = object
    rows*, width*: uint32
    pitch*: int32
    buffer*: ptr uint8
    numGrays*: uint16
    pixelMode*, paletteMode*: uint8
    palette*: pointer

  FtFaceRecHeader {.bycopy.} = object
    numFaces, faceIndex, faceFlags, styleFlags, numGlyphs: clong
    familyName, styleName: pointer
    numFixedSizes: cint
    availableSizes: pointer
    numCharmaps: cint
    charmaps: pointer
    generic: FtGenericObj
    bbox: FtBBoxObj
    unitsPerEm: uint16
    ascender, descender, height, maxAdvanceWidth, maxAdvanceHeight,
      underlinePosition, underlineThickness: int16
    glyph, size, charmap: pointer

  FtGlyphSlotRecHeader {.bycopy.} = object
    library, face, next: pointer
    glyphIndex: cuint
    generic: FtGenericObj
    metrics: FtGlyphMetricsObj
    linearHoriAdvance, linearVertAdvance: clong
    advance: FtVectorObj
    format: cuint
    bitmap: FtBitmapObj
    bitmapLeft, bitmapTop: cint

  FtInitProc = proc (alibrary: ptr pointer): cint {.cdecl.}
  FtDoneProc = proc (library: pointer): cint {.cdecl, raises: [].}
  FtNewMemFaceProc = proc (library: pointer; fileBase: ptr uint8; fileSize, faceIdx: clong; aface: ptr pointer): cint {.cdecl.}
  FtDoneFaceProc = proc (face: pointer): cint {.cdecl, raises: [].}
  FtSetPixelSizesProc = proc (face: pointer; w, h: uint32): cint {.cdecl.}
  FtGetCharIdxProc = proc (face: pointer; charCode: culong): cuint {.cdecl.}
  FtLoadGlyphProc = proc (face: pointer; glyphIdx: cuint; flags: int32): cint {.cdecl.}
  FtEmboldenProc = proc (slot: pointer) {.cdecl.}
  FtRenderGlyphProc = proc (slot: pointer; renderMode: cint): cint {.cdecl.}

  FtHinterObj = object
    libHandle: LibHandle
    ftLib: pointer
    faces: seq[pointer]
    doneFace: FtDoneFaceProc
    doneLib: FtDoneProc
    setPixelSizes: FtSetPixelSizesProc
    getCharIdx: FtGetCharIdxProc
    loadGlyph: FtLoadGlyphProc
    newMemFace: FtNewMemFaceProc
    emboldenSlot: FtEmboldenProc
    renderGlyph: FtRenderGlyphProc

  FtHinter* = ref FtHinterObj

proc `=destroy`(h: var FtHinterObj) =
  if h.ftLib != nil:
    if h.doneFace != nil:
      for f in h.faces:
        if f != nil: discard h.doneFace(f)
    h.faces.setLen(0)
    if h.doneLib != nil: discard h.doneLib(h.ftLib)
    h.ftLib = nil
  if h.libHandle != nil:
    unloadLib(h.libHandle)
    h.libHandle = nil

proc initFtHinter*(): FtHinter =
  const LibName =
    when defined(windows): "freetype.dll"
    elif defined(macosx): "libfreetype.6.dylib"
    else: "libfreetype.so.6"
  let lib = loadLib(LibName)
  if lib == nil: return nil
  let initFn = cast[FtInitProc](lib.symAddr("FT_Init_FreeType"))
  let doneFn = cast[FtDoneProc](lib.symAddr("FT_Done_FreeType"))
  let newFace = cast[FtNewMemFaceProc](lib.symAddr("FT_New_Memory_Face"))
  let doneFace = cast[FtDoneFaceProc](lib.symAddr("FT_Done_Face"))
  let setPx = cast[FtSetPixelSizesProc](lib.symAddr("FT_Set_Pixel_Sizes"))
  let getIdx = cast[FtGetCharIdxProc](lib.symAddr("FT_Get_Char_Index"))
  let loadG = cast[FtLoadGlyphProc](lib.symAddr("FT_Load_Glyph"))
  let emb = cast[FtEmboldenProc](lib.symAddr("FT_GlyphSlot_Embolden"))
  let renG = cast[FtRenderGlyphProc](lib.symAddr("FT_Render_Glyph"))
  if initFn == nil or doneFn == nil or newFace == nil or doneFace == nil or
     setPx == nil or getIdx == nil or loadG == nil:
    unloadLib(lib); return nil
  var ftL: pointer = nil
  if initFn(addr ftL) != 0 or ftL == nil:
    unloadLib(lib); return nil
  result = FtHinter(
    libHandle: lib, ftLib: ftL, faces: @[], doneFace: doneFace, doneLib: doneFn,
    setPixelSizes: setPx, getCharIdx: getIdx, loadGlyph: loadG, newMemFace: newFace,
    emboldenSlot: emb, renderGlyph: renG
  )

proc addMemoryFace*(h: FtHinter; bytes: var string): int =
  ## Caller MUST guarantee `bytes` remains alive and un-reallocated while FtHinter lives.
  if h == nil or h.ftLib == nil or bytes.len == 0: return -1
  var f: pointer = nil
  if h.newMemFace(h.ftLib, cast[ptr uint8](addr bytes[0]), clong(bytes.len), 0, addr f) != 0 or f == nil:
    return -1
  h.faces.add(f)
  result = h.faces.high

proc rasterizeHintedGlyph*(h: FtHinter; faceIdx: int; codepoint, pxHeight: int32;
                           bold: bool; offX, offY, bw, bh: var int32;
                           outPixels: var seq[uint8]; didEmbolden: var bool): bool =
  ## Renders full-grid-fitted (X+Y) auto-hinted grayscale glyph with outline-level bold when requested.
  didEmbolden = false
  if h == nil or faceIdx < 0 or faceIdx > h.faces.high or pxHeight <= 0'i32: return false
  let face = h.faces[faceIdx]
  if face == nil: return false
  let gIdx = h.getCharIdx(face, culong(codepoint))
  if gIdx == 0'u32: return false
  discard h.setPixelSizes(face, 0'u32, uint32(pxHeight))
  let faceHdr = cast[ptr FtFaceRecHeader](face)
  if bold and h.emboldenSlot != nil and h.renderGlyph != nil:
    if h.loadGlyph(face, gIdx, FtLoadForceAutohint) != 0:
      return false
    let slotRaw = faceHdr.glyph
    if slotRaw == nil: return false
    h.emboldenSlot(slotRaw)
    if h.renderGlyph(slotRaw, 0'i32) != 0:
      return false
    didEmbolden = true
  else:
    if h.loadGlyph(face, gIdx, FtLoadRender or FtLoadForceAutohint) != 0:
      return false
  let slotPtr = faceHdr.glyph
  if slotPtr == nil: return false
  let slot = cast[ptr FtGlyphSlotRecHeader](slotPtr)
  let bmp = slot.bitmap
  if bmp.pixelMode != 2'u8: return false # 8-bit grayscale FT_PIXEL_MODE_GRAY
  offX = int32(slot.bitmapLeft)
  offY = -int32(slot.bitmapTop)
  bw = int32(bmp.width)
  bh = int32(bmp.rows)
  if bw <= 0'i32 or bh <= 0'i32 or bmp.buffer == nil:
    outPixels.setLen(0)
    return true
  outPixels.setLen(int(bw * bh))
  let pitchAbs = abs(bmp.pitch)
  let srcBase = cast[uint](bmp.buffer)
  for r in 0 ..< int(bh):
    let srcRow = if bmp.pitch < 0'i32: int(bh) - 1 - r else: r
    let rowPtr = cast[pointer](srcBase + uint(srcRow * pitchAbs))
    copyMem(addr outPixels[r * int(bw)], rowPtr, int(bw))
  result = true
