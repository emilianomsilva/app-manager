## Wayland wl_data_device Clipboard (selection source/offer) + wp_cursor_shape.
## Layer 3 (backends): imports platform_wayland (cyclic), wayland_abi, contracts/style, std/* ONLY.
##
## Clipboard ownership follows the protocol: setText creates a wl_data_source,
## offers text/plain, and calls set_selection; the compositor later asks this
## client to serve bytes through the source `send` event (handled during the
## normal poll/dispatch loop in pollEvents). getText receives the current
## selection offer's preferred text mime over a pipe. When no data device was
## advertised, behavior falls back to the in-process clipText cache.
## Cursor shapes use wp_cursor_shape_manager_v1 when advertised.

import std/posix
import contracts/[i18n_types, style]
import ./wayland_abi
import ./platform_wayland {.cyclic.}

var gWlClipPlatform2 {.threadvar.}: WaylandPlatform

proc wlBindDataManager*(wp: WaylandPlatform; name, ver: uint32) =
  let v = min(ver, 3'u32)
  var args = [wlArgU(name), wlArgS(wp.libs.ifaceDataDeviceManager.name), wlArgU(v), wlArgP(nil)]
  wp.dataManager = wp.wlM(wp.reg, WlRegistryBind, wp.libs.ifaceDataDeviceManager, v, 0'u32, addr args[0])

proc wlBindCursorManager*(wp: WaylandPlatform; name, ver: uint32) =
  let v = min(ver, 1'u32)
  var args = [wlArgU(name), wlArgS(wp.libs.ifaceCursorManager.name), wlArgU(v), wlArgP(nil)]
  wp.cursorManager = wp.wlM(wp.reg, WlRegistryBind, wp.libs.ifaceCursorManager, v, 0'u32, addr args[0])

proc onWlDataOffer(data, dev, offer: pointer) {.cdecl.} =
  discard dev
  let wp = gWlClipPlatform2
  if wp == nil or offer == nil: return
  wp.pendingOffer = offer
  wp.dataOfferL = WlDataOfferListener(
    offer: proc (d, o: pointer; mime: cstring) {.cdecl.} =
      let w2 = gWlClipPlatform2
      if w2 != nil and (o == w2.pendingOffer or o == w2.selectionOffer):
        w2.offeredMimes.add($mime),
    sourceActions: proc (d, o: pointer; actions: uint32) {.cdecl.} = discard (d, o, actions),
    action: proc (d, o: pointer; act: uint32) {.cdecl.} = discard (d, o, act))
  discard wp.libs.wlAddListener(offer, addr wp.dataOfferL, offer)

proc onWlDataSelection(data, dev, offer: pointer) {.cdecl.} =
  discard data; discard dev
  let wp = gWlClipPlatform2
  if wp == nil: return
  wp.selectionOffer = offer
  if offer != wp.pendingOffer:
    wp.offeredMimes = @[]
  wp.pendingOffer = offer

proc onWlSourceSend(data, source: pointer; mime: cstring; fd: cint) {.cdecl.} =
  discard source; discard mime
  let wp = gWlClipPlatform2
  if wp == nil:
    discard close(fd)
    return
  let bytes = wp.clipText
  var off = 0
  while off < bytes.len:
    let n = write(fd, unsafeAddr bytes[off], bytes.len - off)
    if n <= 0: break
    off += int(n)
  discard close(fd)

proc onWlSourceCancelled(data, source: pointer) {.cdecl.} =
  discard data
  let wp = gWlClipPlatform2
  if wp != nil and wp.clipSource == source:
    wp.clipSource = nil

proc ensureWlDataDevice*(wp: WaylandPlatform) =
  if wp.dataManager != nil and wp.dataDevice == nil and wp.seat != nil:
    wp.dataDevL = WlDataDeviceListener(
      dataOffer: onWlDataOffer,
      enter: proc (d, dev: pointer; ser: uint32; surf: pointer; x, y: int32; offer: pointer) {.cdecl.} = discard (d, dev, ser, surf, x, y, offer),
      leave: proc (d, dev: pointer) {.cdecl.} = discard (d, dev),
      motion: proc (d, dev: pointer; tm: uint32; x, y: int32) {.cdecl.} = discard (d, dev, tm, x, y),
      drop: proc (d, dev: pointer) {.cdecl.} = discard (d, dev),
      selection: onWlDataSelection)
    var args = [wlArgP(wp.seat)]
    wp.dataDevice = wp.wlM(wp.dataManager, WlDataDeviceManagerGetDataDevice,
                           wp.libs.ifaceDataDevice, wp.libs.wlProxyVersion(wp.dataManager), 0'u32, addr args[0])
    if wp.dataDevice != nil:
      discard wp.libs.wlAddListener(wp.dataDevice, addr wp.dataDevL, cast[pointer](wp))
  if wp.cursorManager != nil and wp.cursorDevice == nil and wp.pointerObj != nil:
    var args = [wlArgP(wp.pointerObj)]
    wp.cursorDevice = wp.wlM(wp.cursorManager, WpCursorShapeManagerGetPointer,
                             wp.libs.ifaceCursorDevice, wp.libs.wlProxyVersion(wp.cursorManager), 0'u32, addr args[0])

proc syncWaylandCursor*(wp: WaylandPlatform; kind: CursorKind) =
  ## Sets the wp_cursor_shape_device_v1 shape when the hover kind changes.
  if wp == nil or wp.cursorDevice == nil or wp.lastSerial == 0'u32: return
  let shape =
    case kind
    of ckText: WpCursorShapeText
    of ckPointer: WpCursorShapePointer
    of ckDefault: WpCursorShapeDefault
  if shape == wp.lastCursorShape: return
  var args = [wlArgU(wp.lastSerial), wlArgU(shape)]
  discard wp.wlM(wp.cursorDevice, WpCursorShapeDeviceSetShape,
                 wp.libs.ifaceCursorDevice, wp.libs.wlProxyVersion(wp.cursorDevice), 0'u32, addr args[0])
  wp.lastCursorShape = shape
  discard wp.libs.wlFlush(wp.dpy)

proc wlClipGet2(): string {.gcsafe, raises: [].} =
  {.cast(gcsafe).}:
    let wp = gWlClipPlatform2
    if wp == nil: return ""
    if wp.selectionOffer == nil or wp.dataDevice == nil:
      return wp.clipText
    let mime = pickWlClipboardMime(wp.offeredMimes)
    if mime.len == 0:
      return wp.clipText
    var fds: array[2, cint]
    if pipe(fds) != 0:
      return wp.clipText
    var args = [wlArgS(mime.cstring), WlArgument(raw: uint64(fds[1]))]
    discard wp.wlM(wp.selectionOffer, WlDataOfferReceive,
                   wp.libs.ifaceDataOffer, wp.libs.wlProxyVersion(wp.selectionOffer), 0'u32, addr args[0])
    discard close(fds[1])
    discard wp.libs.wlFlush(wp.dpy)
    var outText = ""
    var buf = newString(4096)
    var rounds = 0
    while rounds < 50:
      discard wp.libs.wlDispatchPending(wp.dpy)
      var pfd = TPollfd(fd: fds[0], events: POLLIN)
      if poll(addr pfd, 1, 50) > 0:
        let n = read(fds[0], addr buf[0], 4096)
        if n == 0: break
        if n < 0: break
        outText.add(buf[0 ..< int(n)])
      inc rounds
    discard close(fds[0])
    if outText.len > 0:
      wp.clipText = outText
      return outText
    result = wp.clipText

proc wlClipSet2(t: string) {.gcsafe, raises: [].} =
  {.cast(gcsafe).}:
    let wp = gWlClipPlatform2
    if wp == nil: return
    wp.clipText = t
    if wp.dataManager == nil or wp.dataDevice == nil: return
    if wp.clipSource != nil:
      wp.libs.wlProxyDestroy(wp.clipSource)
      wp.clipSource = nil
    let source = wp.wlM(wp.dataManager, WlDataDeviceManagerCreateDataSource,
                        wp.libs.ifaceDataSource, wp.libs.wlProxyVersion(wp.dataManager), 0'u32, nil)
    if source == nil: return
    wp.dataSrcL = WlDataSourceListener(
      send: onWlSourceSend,
      cancelled: onWlSourceCancelled,
      dndDropPerformed: proc (d, s: pointer) {.cdecl.} = discard (d, s),
      dndFinished: proc (d, s: pointer) {.cdecl.} = discard (d, s),
      action: proc (d, s: pointer; act: uint32) {.cdecl.} = discard (d, s, act))
    discard wp.libs.wlAddListener(source, addr wp.dataSrcL, cast[pointer](wp))
    var offerArgs = [wlArgS("text/plain;charset=utf-8".cstring)]
    discard wp.wlM(source, WlDataSourceOffer, wp.libs.ifaceDataSource,
                   wp.libs.wlProxyVersion(source), 0'u32, addr offerArgs[0])
    var offerArgs2 = [wlArgS("text/plain".cstring)]
    discard wp.wlM(source, WlDataSourceOffer, wp.libs.ifaceDataSource,
                   wp.libs.wlProxyVersion(source), 0'u32, addr offerArgs2[0])
    var selArgs = [wlArgP(source), wlArgU(wp.lastSerial)]
    discard wp.wlM(wp.dataDevice, WlDataDeviceSetSelection,
                   wp.libs.ifaceDataDevice, wp.libs.wlProxyVersion(wp.dataDevice), 0'u32, addr selArgs[0])
    wp.clipSource = source
    discard wp.libs.wlFlush(wp.dpy)

proc makeWaylandClipboardOps*(wp: WaylandPlatform): ClipboardOps =
  gWlClipPlatform2 = wp
  ClipboardOps(getText: wlClipGet2, setText: wlClipSet2)
