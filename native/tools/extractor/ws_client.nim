## Minimal, strict RFC 6455 client-only WebSocket over std/net (loopback only).
## Zero external packages; uses sha1_pure for Sec-WebSocket-Accept validation.

import std/[base64, net, strformat, strutils, sysrand]
import ./sha1_pure

const
  MaxHeaderBytes = 16 * 1024
  MaxPayloadBytes = 64 * 1024 * 1024

type
  WsFrame* = object
    fin*: bool
    opcode*: uint8
    payload*: string

  WsClient* = ref object
    sock*: Socket
    timeoutMs*: int
    connected*: bool

func parseWsUrl*(wsUrl: string): tuple[host: string, port: Port, path: string] =
  ## Parses ws://127.0.0.1:<port><path> and enforces loopback-only targets.
  if not wsUrl.startsWith("ws://"):
    raise newException(ValueError, fmt"Only plain ws:// loopback URLs are supported, got: {wsUrl}")
  let rest = wsUrl[5 .. ^1]
  let slashIdx = rest.find('/')
  let hostPort = if slashIdx >= 0: rest[0 ..< slashIdx] else: rest
  let path = if slashIdx >= 0: rest[slashIdx .. ^1] else: "/"
  let colonIdx = hostPort.rfind(':')
  if colonIdx <= 0:
    raise newException(ValueError, fmt"Missing TCP port in WebSocket URL: {wsUrl}")
  let host = hostPort[0 ..< colonIdx]
  if host != "127.0.0.1" and host != "localhost":
    raise newException(ValueError, fmt"Refusing non-loopback WebSocket host: {host}")
  let portNum = parseInt(hostPort[colonIdx + 1 .. ^1])
  if portNum <= 0 or portNum > 65535:
    raise newException(ValueError, fmt"Invalid TCP port in WebSocket URL: {portNum}")
  result = (host: host, port: Port(portNum), path: path)

func encodeWsFrameWithMask*(opcode: uint8; payload: string; masked: bool;
                            maskKey: array[4, uint8]; fin = true): string =
  ## Encodes a single RFC 6455 frame supporting 7-bit, 16-bit, and 64-bit lengths.
  let plen = uint64(payload.len)
  var header = newStringOfCap(14)
  let b0 = (if fin: 0x80'u8 else: 0x00'u8) or (opcode and 0x0F'u8)
  header.add(char(b0))
  let maskBit = if masked: 0x80'u8 else: 0x00'u8

  if plen <= 125'u64:
    header.add(char(maskBit or uint8(plen)))
  elif plen <= 65535'u64:
    header.add(char(maskBit or 126'u8))
    header.add(char((plen shr 8) and 0xFF'u64))
    header.add(char(plen and 0xFF'u64))
  else:
    header.add(char(maskBit or 127'u8))
    for shift in countdown(56, 0, 8):
      header.add(char((plen shr shift) and 0xFF'u64))

  if masked:
    for b in maskKey:
      header.add(char(b))

  result = newStringOfCap(header.len + payload.len)
  result.add(header)
  if masked:
    for i in 0 ..< payload.len:
      let raw = uint8(ord(payload[i])) xor maskKey[i and 3]
      result.add(char(raw))
  else:
    result.add(payload)

proc encodeClientFrame*(opcode: uint8; payload: string; fin = true): string =
  ## Encodes a client->server masked RFC 6455 frame using OS CSPRNG mask bytes.
  let rnd = urandom(4)
  let maskKey = [uint8(rnd[0]), uint8(rnd[1]), uint8(rnd[2]), uint8(rnd[3])]
  result = encodeWsFrameWithMask(opcode, payload, masked = true, maskKey, fin)

proc readHttpHeaders(sock: Socket; timeoutMs: int): string =
  ## Reads byte-by-byte until CRLFCRLF so frame bytes after headers stay untouched.
  var buf = newStringOfCap(512)
  var ch = ""
  while buf.len < MaxHeaderBytes:
    let got = sock.recv(ch, 1, timeoutMs)
    if got <= 0:
      raise newException(IOError, "Unexpected EOF during WebSocket HTTP upgrade handshake.")
    buf.add(ch[0])
    if buf.endsWith("\r\n\r\n"):
      return buf
  raise newException(IOError, "WebSocket HTTP upgrade response exceeded 16 KB.")

proc readExactBytes(sock: Socket; nBytes, timeoutMs: int): string =
  if nBytes == 0:
    return ""
  var buf = newStringOfCap(nBytes)
  var chunk = ""
  while buf.len < nBytes:
    let got = sock.recv(chunk, nBytes - buf.len, timeoutMs)
    if got <= 0:
      raise newException(IOError, "Unexpected EOF reading WebSocket frame payload.")
    buf.add(chunk)
  result = buf

proc readRawFrame*(sock: Socket; timeoutMs: int): WsFrame =
  ## Decodes one RFC 6455 frame (7-bit, 16-bit, or 64-bit length; masked or unmasked).
  let hdr = readExactBytes(sock, 2, timeoutMs)
  let b0 = uint8(ord(hdr[0]))
  let b1 = uint8(ord(hdr[1]))
  let fin = (b0 and 0x80'u8) != 0'u8
  let opcode = b0 and 0x0F'u8
  let masked = (b1 and 0x80'u8) != 0'u8
  let lenCode = uint64(b1 and 0x7F'u8)

  var payloadLen: uint64 = 0'u64
  if lenCode <= 125'u64:
    payloadLen = lenCode
  elif lenCode == 126'u64:
    let ext = readExactBytes(sock, 2, timeoutMs)
    payloadLen = (uint64(ord(ext[0])) shl 8) or uint64(ord(ext[1]))
  else:
    let ext = readExactBytes(sock, 8, timeoutMs)
    for i in 0 ..< 8:
      payloadLen = (payloadLen shl 8) or uint64(ord(ext[i]))

  if payloadLen > uint64(MaxPayloadBytes):
    raise newException(IOError, fmt"WebSocket frame too large: {payloadLen} bytes.")

  var maskKey: array[4, uint8] = [0'u8, 0'u8, 0'u8, 0'u8]
  if masked:
    let mBytes = readExactBytes(sock, 4, timeoutMs)
    for i in 0 ..< 4:
      maskKey[i] = uint8(ord(mBytes[i]))

  var payload = readExactBytes(sock, int(payloadLen), timeoutMs)
  if masked:
    for i in 0 ..< payload.len:
      payload[i] = char(uint8(ord(payload[i])) xor maskKey[i and 3])

  result = WsFrame(fin: fin, opcode: opcode, payload: payload)

proc close*(ws: WsClient) =
  if ws != nil and ws.connected:
    ws.connected = false
    try:
      ws.sock.close()
    except CatchableError:
      discard

proc wsConnect*(wsUrl: string; timeoutMs = 5000): WsClient =
  ## Opens a loopback WebSocket connection and completes the RFC 6455 handshake.
  let parsed = parseWsUrl(wsUrl)
  let sock = newSocket()
  var ok = false
  defer:
    if not ok:
      try:
        sock.close()
      except CatchableError:
        discard

  sock.connect(parsed.host, parsed.port, timeout = timeoutMs)
  let keyBytes = urandom(16)
  let clientKey = encode(keyBytes)
  let req =
    "GET " & parsed.path & " HTTP/1.1\r\n" &
    "Host: " & parsed.host & ":" & $int(parsed.port) & "\r\n" &
    "Upgrade: websocket\r\n" &
    "Connection: Upgrade\r\n" &
    "Sec-WebSocket-Key: " & clientKey & "\r\n" &
    "Sec-WebSocket-Version: 13\r\n\r\n"
  sock.send(req)

  let rawHeaders = readHttpHeaders(sock, timeoutMs)
  let headerLines = splitLines(rawHeaders)
  if headerLines.len == 0 or " 101 " notin headerLines[0]:
    let statusLine = if headerLines.len > 0: headerLines[0] else: "<empty>"
    raise newException(IOError, fmt"WebSocket upgrade rejected: {statusLine}")

  let expectedAccept = computeWebSocketAccept(clientKey)
  var acceptMatch = false
  for line in headerLines:
    let colon = line.find(':')
    if colon > 0:
      let name = line[0 ..< colon].strip().toLowerAscii()
      if name == "sec-websocket-accept":
        if line[colon + 1 .. ^1].strip() == expectedAccept:
          acceptMatch = true
          break

  if not acceptMatch:
    raise newException(IOError, "Invalid or missing Sec-WebSocket-Accept header from server.")

  ok = true
  result = WsClient(sock: sock, timeoutMs: timeoutMs, connected: true)

proc sendText*(ws: WsClient; text: string) =
  if ws == nil or not ws.connected:
    raise newException(IOError, "Cannot send on closed WebSocket client.")
  ws.sock.send(encodeClientFrame(0x1'u8, text, fin = true))

proc recvText*(ws: WsClient): string =
  ## Reads a complete UTF-8 text message, assembling fragmented frames and
  ## automatically replying to server Ping control frames with masked Pong frames.
  if ws == nil or not ws.connected:
    raise newException(IOError, "Cannot read from closed WebSocket client.")
  var assembled = ""
  var inFragment = false
  while true:
    let frame = readRawFrame(ws.sock, ws.timeoutMs)
    case frame.opcode
    of 0x9'u8:
      ws.sock.send(encodeClientFrame(0xA'u8, frame.payload, fin = true))
    of 0xA'u8:
      discard
    of 0x8'u8:
      try:
        ws.sock.send(encodeClientFrame(0x8'u8, "", fin = true))
      except CatchableError:
        discard
      ws.close()
      raise newException(IOError, "WebSocket closed by browser.")
    of 0x1'u8, 0x2'u8:
      if inFragment:
        raise newException(IOError, "Unexpected non-continuation data frame during fragmented message.")
      assembled = frame.payload
      if frame.fin:
        return assembled
      inFragment = true
    of 0x0'u8:
      if not inFragment:
        raise newException(IOError, "Unexpected continuation frame without initial frame.")
      assembled.add(frame.payload)
      if frame.fin:
        return assembled
    else:
      raise newException(IOError, fmt"Unsupported WebSocket opcode: 0x{frame.opcode:02x}")
