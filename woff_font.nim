## WOFF 1.0 -> sfnt (TTF) decoder for the embedded UI fonts.
##
## The Ubuntu faces are shipped as WOFF in the binary: zlib-deflated tables
## take 328 KB instead of 672 KB of raw TTF, and decoding happens once at
## startup (a few milliseconds) before `initFontEngine`. Decompression uses
## the system zlib through a dynamic binding, so the executable gains no
## link-time dependency (libz.so.1 is present wherever FreeType is).

import std/bitops

type
  WoffError* = object of ValueError ## malformed WOFF input

proc zlibUncompress(dest: ptr uint8; destLen: ptr csize_t;
                    source: ptr uint8; sourceLen: csize_t): cint
  {.importc: "uncompress", dynlib: "libz.so.1".}

func be16(data: string; pos: int): int {.inline.} =
  (int(uint8(data[pos])) shl 8) or int(uint8(data[pos + 1]))

func be32(data: string; pos: int): int {.inline.} =
  (int(uint8(data[pos])) shl 24) or (int(uint8(data[pos + 1])) shl 16) or
    (int(uint8(data[pos + 2])) shl 8) or int(uint8(data[pos + 3]))

func put16(dst: var string; pos, value: int) {.inline.} =
  dst[pos] = char((value shr 8) and 0xFF)
  dst[pos + 1] = char(value and 0xFF)

func put32(dst: var string; pos, value: int) {.inline.} =
  dst[pos] = char((value shr 24) and 0xFF)
  dst[pos + 1] = char((value shr 16) and 0xFF)
  dst[pos + 2] = char((value shr 8) and 0xFF)
  dst[pos + 3] = char(value and 0xFF)

func fail(msg: string) {.noreturn.} =
  raise newException(WoffError, "WOFF decode: " & msg)

proc decodeWoff*(data: string): string =
  ## Converts one WOFF 1.0 file into a standalone sfnt (TTF/OTF) byte string
  ## accepted by FreeType/stb_truetype. Raises WoffError on malformed input.
  if data.len < 44 or data[0 .. 3] != "wOFF":
    fail("missing wOFF signature")
  let flavor = be32(data, 4)
  let numTables = be16(data, 12)
  if numTables <= 0 or 44 + numTables * 20 > data.len:
    fail("bad table count " & $numTables)

  # sfnt offset table + table record array.
  var outLen = 12 + numTables * 16
  var records = newSeq[(string, int, int, int)](numTables) # tag, off, comp, orig
  for i in 0 ..< numTables:
    let rec = 44 + i * 20
    let tag = data[rec .. rec + 3]
    let offset = be32(data, rec + 4)
    let compLen = be32(data, rec + 8)
    let origLen = be32(data, rec + 12)
    if offset < 0 or compLen < 0 or origLen < 0 or offset + compLen > data.len:
      fail("table " & tag & " out of bounds")
    if compLen > origLen:
      fail("table " & tag & " compressed larger than original")
    records[i] = (tag, offset, compLen, origLen)
    outLen += (origLen + 3) and not 3

  result = newString(outLen)
  let entrySelector = 31 - countLeadingZeroBits(uint32(numTables))
  let searchRange = (1 shl entrySelector) * 16
  put32(result, 0, flavor)
  put16(result, 4, numTables)
  put16(result, 6, searchRange)
  put16(result, 8, entrySelector)
  put16(result, 10, numTables * 16 - searchRange)

  var dataPos = 12 + numTables * 16
  for i in 0 ..< numTables:
    let (tag, offset, compLen, origLen) = records[i]
    let rec = 12 + i * 16
    for k in 0 .. 3: result[rec + k] = tag[k]
    # Checksum is copied verbatim from the WOFF directory; sfnt consumers
    # (FreeType, stb_truetype, HarfBuzz) do not validate it.
    put32(result, rec + 4, be32(data, 44 + i * 20 + 16))
    put32(result, rec + 8, dataPos)
    put32(result, rec + 12, origLen)
    if compLen == origLen:
      if origLen > 0:
        copyMem(addr result[dataPos], unsafeAddr data[offset], origLen)
    else:
      var destLen = csize_t(origLen)
      let rc = zlibUncompress(cast[ptr uint8](addr result[dataPos]), addr destLen,
                              cast[ptr uint8](unsafeAddr data[offset]),
                              csize_t(compLen))
      if rc != 0 or destLen != csize_t(origLen):
        fail("zlib error " & $rc & " in table " & tag)
    dataPos += (origLen + 3) and not 3
