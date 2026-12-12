## Pure-Nim Native Linux Wayland + xdg-shell + EGL 3.3 Core Platform (ZERO SDL2).
## Dynamically loads libwayland-client.so.0, libwayland-egl.so.1, libEGL.so.1, libxkbcommon.so.0.
## Layer 3 (backends): imports contracts/*, wayland_abi, and std/* ONLY.

import std/[math, os, posix, strutils, times]
import contracts/events
import ./wayland_abi
import ./wayland_probe {.cyclic.}
export wayland_probe
proc wlM*(p: WaylandPlatform; proxy: pointer; op: uint32; iface: WlInterfacePtr; ver, flags: uint32; args: ptr WlArgument): pointer =
  p.libs.wlMarshalArray(proxy, op, iface, ver, flags, args)

import ./wayland_clipboard {.cyclic.}

type
  WaylandPlatform* = ref object
    libs*: WaylandLibs
    dpy*, reg*, compositor*, wmBase*, seat*, pointerObj*, kbdObj*: pointer
    wlSurf, xdgSurf, xdgTop, eglWin: pointer
    eglDpy, eglSurf, eglCtx: pointer
    xkbCtx, xkbKeymap, xkbState: pointer
    regL: WlRegistryListener
    wmL: XdgWmBaseListener
    surfL: XdgSurfaceListener
    topL: XdgToplevelListener
    seatL: WlSeatListener
    ptrL: WlPointerListener
    kbdL: WlKeyboardListener
    winW*, winH*: int32
    dpiScale*: float32
    configured*, closed*, f12Pressed*: bool
    lastX, lastY, pendWheelY: float32
    mouseDown*, pendPress*, pendRelease*, redrawn*, ctrlHeld, shiftHeld: bool
    keyQueue*: seq[TextInputEvent]
    clipText*: string
    dataManager*, dataDevice*, clipSource*, selectionOffer*, pendingOffer*: pointer
    cursorManager*, cursorDevice*: pointer
    offeredMimes*: seq[string]
    lastSerial*, lastCursorShape*: uint32
    dataDevL*: WlDataDeviceListener
    dataOfferL*: WlDataOfferListener
    dataSrcL*: WlDataSourceListener
    lastNs: int64

var gWlClipPlatform* {.threadvar.}: WaylandPlatform


proc onPtrEnter(data, pr: pointer; ser: uint32; surf: pointer; fx, fy: int32) {.cdecl.} =
  discard pr; discard surf
  let wp = cast[WaylandPlatform](data)
  wp.lastSerial = ser
  wp.lastX = float32(fx) / 256.0'f32; wp.lastY = float32(fy) / 256.0'f32; wp.redrawn = true

proc onPtrLeave(data, pr: pointer; ser: uint32; surf: pointer) {.cdecl.} =
  discard pr; discard ser; discard surf
  let wp = cast[WaylandPlatform](data)
  wp.lastX = -1.0'f32; wp.lastY = -1.0'f32; wp.redrawn = true

proc onPtrMotion(data, pr: pointer; tm: uint32; fx, fy: int32) {.cdecl.} =
  discard pr; discard tm
  let wp = cast[WaylandPlatform](data)
  wp.lastX = float32(fx) / 256.0'f32; wp.lastY = float32(fy) / 256.0'f32; wp.redrawn = true

proc onPtrButton(data, pr: pointer; ser, tm, btn, st: uint32) {.cdecl.} =
  discard pr; discard tm
  let wp = cast[WaylandPlatform](data)
  wp.lastSerial = ser
  if btn == 0x110'u32:
    if st == 1'u32: wp.mouseDown = true; wp.pendPress = true else: wp.mouseDown = false; wp.pendRelease = true
    wp.redrawn = true

proc onPtrAxis(data, pr: pointer; tm, axis: uint32; val: int32) {.cdecl.} =
  discard pr; discard tm
  if axis == 0'u32:
    let wp = cast[WaylandPlatform](data)
    wp.pendWheelY -= (float32(val) / 256.0'f32) / 10.0'f32; wp.redrawn = true

proc onPtrFrame(data, pr: pointer) {.cdecl.} = (discard data; discard pr)
proc onPtrAxisSrc(data, pr: pointer; src: uint32) {.cdecl.} = (discard data; discard pr; discard src)
proc onPtrAxisStop(data, pr: pointer; tm, ax: uint32) {.cdecl.} = (discard data; discard pr; discard tm; discard ax)
proc onPtrAxisDisc(data, pr: pointer; ax: uint32; d: int32) {.cdecl.} = (discard data; discard pr; discard ax; discard d)

proc onKbdKeymap(data, k: pointer; fmt: uint32; fd: cint; sz: uint32) {.cdecl.} =
  discard k
  let wp = cast[WaylandPlatform](data)
  if wp.libs.xkbCtxNew != nil and fmt == 1'u32 and sz > 0'u32:
    let mapPtr = mmap(nil, int(sz), PROT_READ, MAP_PRIVATE, fd, 0)
    if mapPtr != MAP_FAILED:
      if wp.xkbState != nil: wp.libs.xkbStateUnref(wp.xkbState); wp.xkbState = nil
      if wp.xkbKeymap != nil: wp.libs.xkbKeymapUnref(wp.xkbKeymap); wp.xkbKeymap = nil
      if wp.xkbCtx == nil: wp.xkbCtx = wp.libs.xkbCtxNew(0)
      if wp.xkbCtx != nil:
        wp.xkbKeymap = wp.libs.xkbKeymapStr(wp.xkbCtx, cast[cstring](mapPtr), 1, 0)
        if wp.xkbKeymap != nil: wp.xkbState = wp.libs.xkbStateNew(wp.xkbKeymap)
      discard munmap(mapPtr, int(sz))
  discard close(fd)

proc onKbdEnter(data, k: pointer; s: uint32; surf: pointer; keys: ptr WlArrayObj) {.cdecl.} =
  discard k; discard surf; discard keys
  let wp = cast[WaylandPlatform](data)
  if wp != nil: wp.lastSerial = s

proc onKbdLeave(data, k: pointer; s: uint32; surf: pointer) {.cdecl.} =
  discard data; discard k; discard s; discard surf

proc onKbdKey(data, k: pointer; ser, tm, key, st: uint32) {.cdecl.} =
  discard k; discard ser; discard tm
  if st == 0'u32: return
  let wp = cast[WaylandPlatform](data)
  var ev = TextInputEvent(shiftDown: wp.shiftHeld, ctrlDown: wp.ctrlHeld)
  if wp.xkbState != nil:
    let sym = wp.libs.xkbKeySym(wp.xkbState, key + 8'u32)
    if sym == 0xFFC9'u32: wp.f12Pressed = true; wp.redrawn = true; return
    if wp.ctrlHeld and sym <= 0xFF'u32:
      case toLowerAscii(char(sym))
      of 'c': ev.keyAction = kaCopy
      of 'x': ev.keyAction = kaCut
      of 'v': ev.keyAction = kaPaste
      of 'a': ev.keyAction = kaSelectAll
      of 'z': ev.keyAction = if wp.shiftHeld: kaRedo else: kaUndo
      of 'y': ev.keyAction = kaRedo
      else: discard
      if ev.keyAction != kaNone: wp.keyQueue.add(ev); wp.redrawn = true; return
    case sym
    of 0xFF08'u32: ev.keyAction = kaBackspace
    of 0xFFFF'u32: ev.keyAction = kaDelete
    of 0xFF51'u32: ev.keyAction = kaLeft
    of 0xFF53'u32: ev.keyAction = kaRight
    of 0xFF52'u32: ev.keyAction = kaUp
    of 0xFF54'u32: ev.keyAction = kaDown
    of 0xFF50'u32: ev.keyAction = kaHome
    of 0xFF57'u32: ev.keyAction = kaEnd
    of 0xFF0D'u32: ev.keyAction = kaEnter
    of 0xFF09'u32: ev.keyAction = kaTab
    of 0xFF1B'u32: ev.keyAction = kaEscape
    else:
      var buf = newString(32)
      let n = wp.libs.xkbKeyUtf8(wp.xkbState, key + 8'u32, buf.cstring, 31)
      if n > 0:
        var clean = ""
        for bi in 0 ..< int(n):
          if uint8(buf[bi]) >= 32'u8 and uint8(buf[bi]) != 127'u8: clean.add(buf[bi])
        ev.textInput = clean
    wp.keyQueue.add(ev); wp.redrawn = true

proc onKbdMods(data, k: pointer; ser, dep, lat, loc, grp: uint32) {.cdecl.} =
  discard k; discard ser
  let wp = cast[WaylandPlatform](data)
  wp.shiftHeld = (dep and 1'u32) != 0'u32
  wp.ctrlHeld = (dep and 4'u32) != 0'u32
  if wp.xkbState != nil: discard wp.libs.xkbUpdateMask(wp.xkbState, dep, lat, loc, 0'u32, 0'u32, grp)

proc onKbdRepeat(data, k: pointer; r, d: int32) {.cdecl.} = (discard data; discard k; discard r; discard d)

proc onSeatCaps(data, seat: pointer; caps: uint32) {.cdecl.} =
  let wp = cast[WaylandPlatform](data)
  if (caps and WlSeatCapPointer) != 0'u32 and wp.pointerObj == nil:
    var args = [wlArgP(nil)]
    wp.pointerObj = wp.wlM(seat, WlSeatGetPointer, wp.libs.ifacePointer, wp.libs.wlProxyVersion(seat), 0'u32, addr args[0])
    if wp.pointerObj != nil: discard wp.libs.wlAddListener(wp.pointerObj, addr wp.ptrL, cast[pointer](wp))
  if (caps and WlSeatCapKeyboard) != 0'u32 and wp.kbdObj == nil:
    var args = [wlArgP(nil)]
    wp.kbdObj = wp.wlM(seat, WlSeatGetKeyboard, wp.libs.ifaceKeyboard, wp.libs.wlProxyVersion(seat), 0'u32, addr args[0])
    if wp.kbdObj != nil: discard wp.libs.wlAddListener(wp.kbdObj, addr wp.kbdL, cast[pointer](wp))

  ensureWlDataDevice(wp)

proc onSeatName(data, s: pointer; n: cstring) {.cdecl.} = (discard data; discard s; discard n)

proc onWmPing(data, base: pointer; ser: uint32) {.cdecl.} =
  let wp = cast[WaylandPlatform](data)
  var args = [wlArgU(ser)]
  discard wp.wlM(base, XdgWmBasePong, nil, wp.libs.wlProxyVersion(base), 0'u32, addr args[0])

proc onXdgSurfCfg(data, surf: pointer; ser: uint32) {.cdecl.} =
  let wp = cast[WaylandPlatform](data)
  var args = [wlArgU(ser)]
  discard wp.wlM(surf, XdgSurfaceAckConfigure, nil, wp.libs.wlProxyVersion(surf), 0'u32, addr args[0])
  wp.configured = true; wp.redrawn = true

proc onToplevelCfg(data, top: pointer; w, h: int32; states: ptr WlArrayObj) {.cdecl.} =
  discard top; discard states
  let wp = cast[WaylandPlatform](data)
  if w > 0'i32 and h > 0'i32 and (w != wp.winW or h != wp.winH):
    wp.winW = w; wp.winH = h
    if wp.eglWin != nil:
      let s = max(1'i32, int32(round(wp.dpiScale)))
      wp.libs.eglWinResize(wp.eglWin, cint(w * s), cint(h * s), 0, 0)
    wp.redrawn = true

proc onToplevelClose(data, top: pointer) {.cdecl.} =
  discard top
  cast[WaylandPlatform](data).closed = true

proc onRegGlobal(data, reg: pointer; name: uint32; iface: cstring; ver: uint32) {.cdecl.} =
  let wp = cast[WaylandPlatform](data); let s = $iface
  if s == "wl_compositor":
    let v = min(ver, 4'u32); var args = [wlArgU(name), wlArgS(wp.libs.ifaceCompositor.name), wlArgU(v), wlArgP(nil)]
    wp.compositor = wp.wlM(reg, WlRegistryBind, wp.libs.ifaceCompositor, v, 0'u32, addr args[0])
  elif s == "xdg_wm_base":
    let v = min(ver, 3'u32); var args = [wlArgU(name), wlArgS(wp.libs.ifaceXdgBase.name), wlArgU(v), wlArgP(nil)]
    wp.wmBase = wp.wlM(reg, WlRegistryBind, wp.libs.ifaceXdgBase, v, 0'u32, addr args[0])
    if wp.wmBase != nil: discard wp.libs.wlAddListener(wp.wmBase, addr wp.wmL, cast[pointer](wp))
  elif s == "wl_seat":
    let v = min(ver, 5'u32); var args = [wlArgU(name), wlArgS(wp.libs.ifaceSeat.name), wlArgU(v), wlArgP(nil)]
    wp.seat = wp.wlM(reg, WlRegistryBind, wp.libs.ifaceSeat, v, 0'u32, addr args[0])
    if wp.seat != nil: discard wp.libs.wlAddListener(wp.seat, addr wp.seatL, cast[pointer](wp))
  elif s == "wl_data_device_manager":
    wlBindDataManager(wp, name, ver)
  elif s == "wp_cursor_shape_manager_v1":
    wlBindCursorManager(wp, name, ver)

proc onRegRemove(data, reg: pointer; name: uint32) {.cdecl.} = (discard data; discard reg; discard name)

proc destroy*(wp: WaylandPlatform)

proc initWaylandPlatform*(title: string; width, height, minW, minH: int32; hidden = false): WaylandPlatform =
  let libs = loadWaylandLibs()
  if libs == nil: raise newException(IOError, "Wayland/EGL runtime libraries unavailable.")
  let dpy = libs.wlConnect(nil)
  if dpy == nil: raise newException(IOError, "wl_display_connect failed.")
  var scale = 1.0'f32
  for ek in ["APP_MANAGER_SCALE", "GDK_SCALE", "QT_SCALE_FACTOR"]:
    let ev = getEnv(ek).strip()
    if ev.len > 0:
      try: scale = clamp(float32(parseFloat(ev)), 1.0'f32, 4.0'f32); break
      except ValueError: discard
  let wp = WaylandPlatform(libs: libs, dpy: dpy, winW: max(1'i32, width), winH: max(1'i32, height), dpiScale: scale,
    lastNs: int64(epochTime() * 1e9), regL: WlRegistryListener(global: onRegGlobal, globalRemove: onRegRemove),
    wmL: XdgWmBaseListener(ping: onWmPing), surfL: XdgSurfaceListener(configure: onXdgSurfCfg),
    topL: XdgToplevelListener(configure: onToplevelCfg, close: onToplevelClose),
    seatL: WlSeatListener(capabilities: onSeatCaps, name: onSeatName),
    ptrL: WlPointerListener(enter: cast[pointer](onPtrEnter), leave: cast[pointer](onPtrLeave),
      motion: cast[pointer](onPtrMotion), button: cast[pointer](onPtrButton), axis: cast[pointer](onPtrAxis),
      frame: cast[pointer](onPtrFrame), axisSource: cast[pointer](onPtrAxisSrc),
      axisStop: cast[pointer](onPtrAxisStop), axisDiscrete: cast[pointer](onPtrAxisDisc)),
    kbdL: WlKeyboardListener(keymap: onKbdKeymap, enter: onKbdEnter, leave: onKbdLeave, key: onKbdKey,
      modifiers: onKbdMods, repeatInfo: onKbdRepeat))
  var regArgs = [wlArgP(nil)]
  wp.reg = wp.wlM(dpy, 1'u32, libs.ifaceRegistry, 1'u32, 0'u32, addr regArgs[0])
  discard libs.wlAddListener(wp.reg, addr wp.regL, cast[pointer](wp))
  discard libs.wlRoundtrip(dpy)
  if wp.compositor == nil or wp.wmBase == nil:
    libs.wlProxyDestroy(wp.reg); libs.wlDisconnect(dpy)
    raise newException(IOError, "Wayland compositor missing wl_compositor or xdg_wm_base.")
  var surfArgs = [wlArgP(nil)]
  wp.wlSurf = wp.wlM(wp.compositor, WlCompositorCreateSurface, libs.ifaceSurface, libs.wlProxyVersion(wp.compositor), 0'u32, addr surfArgs[0])
  let intS = max(1'i32, int32(round(scale)))
  if intS > 1'i32 and libs.wlProxyVersion(wp.wlSurf) >= 3'u32:
    var scArgs = [wlArgI(intS)]
    discard wp.wlM(wp.wlSurf, WlSurfaceSetBufferScale, nil, 3'u32, 0'u32, addr scArgs[0])
  var xArgs = [wlArgP(nil), wlArgP(wp.wlSurf)]
  wp.xdgSurf = wp.wlM(wp.wmBase, XdgWmBaseGetXdgSurface, libs.ifaceXdgSurface, libs.wlProxyVersion(wp.wmBase), 0'u32, addr xArgs[0])
  discard libs.wlAddListener(wp.xdgSurf, addr wp.surfL, cast[pointer](wp))
  var topArgs = [wlArgP(nil)]
  wp.xdgTop = wp.wlM(wp.xdgSurf, XdgSurfaceGetToplevel, libs.ifaceXdgToplevel, libs.wlProxyVersion(wp.xdgSurf), 0'u32, addr topArgs[0])
  discard libs.wlAddListener(wp.xdgTop, addr wp.topL, cast[pointer](wp))
  var tArg = [wlArgS(title.cstring)]
  discard wp.wlM(wp.xdgTop, XdgToplevelSetTitle, nil, libs.wlProxyVersion(wp.xdgTop), 0'u32, addr tArg[0])
  var mArgs = [wlArgI(minW), wlArgI(minH)]
  discard wp.wlM(wp.xdgTop, XdgToplevelSetMinSize, nil, libs.wlProxyVersion(wp.xdgTop), 0'u32, addr mArgs[0])
  discard wp.wlM(wp.wlSurf, WlSurfaceCommit, nil, libs.wlProxyVersion(wp.wlSurf), 0'u32, nil)
  discard libs.wlRoundtrip(dpy)
  wp.eglWin = libs.eglWinCreate(wp.wlSurf, cint(wp.winW * intS), cint(wp.winH * intS))
  wp.eglDpy = libs.eglGetDisplay(dpy)
  var maj, minV: cint = 0
  if wp.eglWin == nil or wp.eglDpy == nil or libs.eglInit(wp.eglDpy, addr maj, addr minV) == 0:
    wp.destroy(); raise newException(IOError, "Wayland EGL initialization failed.")
  discard libs.eglBindApi(EglOpenglApi)
  var cfgAttrs = [EglSurfaceType, EglWindowBit, EglRenderableType, EglOpenglBit,
    EglRedSize, 8, EglGreenSize, 8, EglBlueSize, 8, EglAlphaSize, 8, EglDepthSize, 16, EglNone]
  var cfg: pointer = nil; var nCfg: cint = 0
  if libs.eglChooseCfg(wp.eglDpy, addr cfgAttrs[0], addr cfg, 1, addr nCfg) == 0 or nCfg <= 0:
    wp.destroy(); raise newException(IOError, "eglChooseConfig failed on Wayland.")
  var ctxAttrs = [EglContextMajorVersion, 3, EglContextMinorVersion, 3, EglContextOpenGlProfileMask, EglContextCoreProfileBit, EglNone]
  wp.eglCtx = libs.eglCreateCtx(wp.eglDpy, cfg, nil, addr ctxAttrs[0])
  wp.eglSurf = libs.eglCreateWinSurf(wp.eglDpy, cfg, wp.eglWin, nil)
  if wp.eglCtx == nil or wp.eglSurf == nil or libs.eglMakeCurrent(wp.eglDpy, wp.eglSurf, wp.eglSurf, wp.eglCtx) == 0:
    wp.destroy(); raise newException(IOError, "Wayland EGL 3.3 Core context creation failed.")
  discard libs.eglSwapInterval(wp.eglDpy, 1)
  if not hidden: discard libs.wlFlush(dpy)
  result = wp

proc getSizes*(wp: WaylandPlatform): tuple[logicalW, logicalH, drawableW, drawableH: int32] =
  let intS = max(1'i32, int32(round(wp.dpiScale)))
  (wp.winW, wp.winH, wp.winW * intS, wp.winH * intS)

proc swapBuffers*(wp: WaylandPlatform) = discard wp.libs.eglSwapBuffers(wp.eglDpy, wp.eglSurf)
proc setSwapInterval*(wp: WaylandPlatform; interval: int32) = discard wp.libs.eglSwapInterval(wp.eglDpy, cint(interval))
proc setWindowTitle*(wp: WaylandPlatform; title: string) =
  var tArg = [wlArgS(title.cstring)]
  discard wp.wlM(wp.xdgTop, XdgToplevelSetTitle, nil, wp.libs.wlProxyVersion(wp.xdgTop), 0'u32, addr tArg[0])
  discard wp.libs.wlFlush(wp.dpy)

proc popF12Pressed*(wp: WaylandPlatform): bool = (result = wp.f12Pressed; wp.f12Pressed = false)

proc pollEvents*(wp: WaylandPlatform; timeoutMs: int32; input: var UiInputState;
                 keyEv: var TextInputEvent; dt: var float32; hadInput: var bool): bool =
  input.mouseJustPressed = false; input.mouseJustReleased = false; input.wheelDeltaY = 0.0'f32
  keyEv = TextInputEvent(); wp.redrawn = false
  discard wp.libs.wlFlush(wp.dpy)
  if wp.keyQueue.len == 0 and wp.libs.wlPrepareRead(wp.dpy) == 0:
    var pfd = TPollfd(fd: wp.libs.wlGetFd(wp.dpy), events: POLLIN)
    if poll(addr pfd, 1, cint(timeoutMs)) > 0: discard wp.libs.wlReadEvents(wp.dpy)
    else: wp.libs.wlCancelRead(wp.dpy)
  discard wp.libs.wlDispatchPending(wp.dpy)
  input.mouseX = wp.lastX; input.mouseY = wp.lastY; input.mouseDown = wp.mouseDown
  input.mouseJustPressed = wp.pendPress; input.mouseJustReleased = wp.pendRelease
  input.wheelDeltaY = wp.pendWheelY
  wp.pendPress = false; wp.pendRelease = false; wp.pendWheelY = 0.0'f32
  if wp.keyQueue.len > 0: keyEv = wp.keyQueue[0]; wp.keyQueue.delete(0); wp.redrawn = true
  hadInput = wp.redrawn or input.mouseJustPressed or input.mouseJustReleased or abs(input.wheelDeltaY) > 0.001'f32
  let nowNs = int64(epochTime() * 1e9)
  dt = clamp(float32(nowNs - wp.lastNs) / 1.0e9'f32, 0.0'f32, 0.1'f32)
  wp.lastNs = nowNs; result = not wp.closed

proc destroy*(wp: WaylandPlatform) =
  if wp == nil or wp.dpy == nil: return
  let L = wp.libs
  if wp.eglDpy != nil:
    discard L.eglMakeCurrent(wp.eglDpy, nil, nil, nil)
    if wp.eglSurf != nil: discard L.eglDestroySurf(wp.eglDpy, wp.eglSurf)
    if wp.eglCtx != nil: discard L.eglDestroyCtx(wp.eglDpy, wp.eglCtx)
    discard L.eglTerminate(wp.eglDpy)
  if wp.eglWin != nil: L.eglWinDestroy(wp.eglWin)
  for p in [wp.clipSource, wp.selectionOffer, wp.dataDevice, wp.dataManager, wp.cursorDevice, wp.cursorManager, wp.xdgTop, wp.xdgSurf, wp.wlSurf, wp.pointerObj, wp.kbdObj, wp.seat, wp.wmBase, wp.compositor, wp.reg]:
    if p != nil: L.wlProxyDestroy(p)
  if wp.xkbState != nil: L.xkbStateUnref(wp.xkbState)
  if wp.xkbKeymap != nil: L.xkbKeymapUnref(wp.xkbKeymap)
  if wp.xkbCtx != nil: L.xkbCtxUnref(wp.xkbCtx)
  L.wlDisconnect(wp.dpy); wp.dpy = nil
