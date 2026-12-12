## Pure-Nim FIPS 180-4 SHA-1 implementation for RFC 6455 Sec-WebSocket-Accept.
## Avoids deprecated std/sha1 so --warningAsError:Deprecated:on remains enforced.

import std/[base64, bitops]

const
  WsMagicGuid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

func sha1Digest*(data: string): array[20, uint8] =
  ## Computes the raw 20-byte FIPS 180-4 SHA-1 digest of data.
  let msgLen = data.len
  let bitLen = uint64(msgLen) * 8'u64
  var buf = newSeq[uint8](msgLen + 1)
  for i in 0 ..< msgLen:
    buf[i] = uint8(ord(data[i]))
  buf[msgLen] = 0x80'u8
  while (buf.len mod 64) != 56:
    buf.add(0'u8)
  for shift in countdown(56, 0, 8):
    buf.add(uint8((bitLen shr shift) and 0xFF'u64))

  var
    h0 = 0x67452301'u32
    h1 = 0xEFCDAB89'u32
    h2 = 0x98BADCFE'u32
    h3 = 0x10325476'u32
    h4 = 0xC3D2E1F0'u32
    w: array[80, uint32]

  var offset = 0
  while offset < buf.len:
    for i in 0 ..< 16:
      let p = offset + i * 4
      w[i] = (uint32(buf[p]) shl 24) or (uint32(buf[p + 1]) shl 16) or
             (uint32(buf[p + 2]) shl 8) or uint32(buf[p + 3])
    for i in 16 ..< 80:
      w[i] = rotateLeftBits(w[i - 3] xor w[i - 8] xor w[i - 14] xor w[i - 16], 1)

    var
      a = h0
      b = h1
      c = h2
      d = h3
      e = h4
    for i in 0 ..< 80:
      var f, k: uint32
      if i < 20:
        f = (b and c) or ((not b) and d)
        k = 0x5A827999'u32
      elif i < 40:
        f = b xor c xor d
        k = 0x6ED9EBA1'u32
      elif i < 60:
        f = (b and c) or (b and d) or (c and d)
        k = 0x8F1BBCDC'u32
      else:
        f = b xor c xor d
        k = 0xCA62C1D6'u32
      let temp = rotateLeftBits(a, 5) + f + e + k + w[i]
      e = d
      d = c
      c = rotateLeftBits(b, 30)
      b = a
      a = temp

    h0 += a
    h1 += b
    h2 += c
    h3 += d
    h4 += e
    offset += 64

  let words = [h0, h1, h2, h3, h4]
  for i in 0 ..< 5:
    result[i * 4 + 0] = uint8((words[i] shr 24) and 0xFF'u32)
    result[i * 4 + 1] = uint8((words[i] shr 16) and 0xFF'u32)
    result[i * 4 + 2] = uint8((words[i] shr 8) and 0xFF'u32)
    result[i * 4 + 3] = uint8(words[i] and 0xFF'u32)

func computeWebSocketAccept*(clientKey: string): string =
  ## RFC 6455 Section 4.2.2: base64(sha1(clientKey & WsMagicGuid)).
  let digest = sha1Digest(clientKey & WsMagicGuid)
  result = encode(digest)
