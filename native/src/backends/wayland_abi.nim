## Pure-Nim Wayland Client + xdg-shell + wl_egl + EGL 3.3 Core Dynamic ABI (ZERO SDL2, ZERO -dev headers).
## Dynamically loads libwayland-client.so.0, libwayland-egl.so.1, libEGL.so.1, libxkbcommon.so.0 at runtime.
## Layer 3 (backends): imports std/dynlib ONLY.

import std/dynlib

const
  WlRegistryBind* = 0'u32
  WlCompositorCreateSurface* = 0'u32
  WlSeatGetPointer* = 0'u32
  WlSeatGetKeyboard* = 1'u32
  WlSurfaceDestroy* = 0'u32
  WlSurfaceCommit* = 6'u32
  WlSurfaceSetBufferScale* = 8'u32
  XdgWmBaseDestroy* = 0'u32
  XdgWmBaseGetXdgSurface* = 2'u32
  XdgWmBasePong* = 3'u32
  XdgSurfaceDestroy* = 0'u32
  XdgSurfaceGetToplevel* = 1'u32
  XdgSurfaceAckConfigure* = 4'u32
  XdgToplevelDestroy* = 0'u32
  XdgToplevelSetTitle* = 2'u32
  XdgToplevelSetMinSize* = 8'u32
  WlSeatCapPointer* = 1'u32
  WlSeatCapKeyboard* = 2'u32
  WlDataDeviceManagerCreateDataSource* = 0'u32
  WlDataDeviceManagerGetDataDevice* = 1'u32
  WlDataDeviceStartDrag* = 0'u32
  WlDataDeviceSetSelection* = 1'u32
  WlDataSourceOffer* = 0'u32
  WlDataSourceDestroy* = 1'u32
  WlDataOfferReceive* = 1'u32
  WlDataOfferDestroy* = 2'u32
  WpCursorShapeManagerDestroy* = 0'u32
  WpCursorShapeManagerGetPointer* = 1'u32
  WpCursorShapeDeviceDestroy* = 0'u32
  WpCursorShapeDeviceSetShape* = 1'u32
  WpCursorShapeDefault* = 1'u32
  WpCursorShapeText* = 9'u32
  WpCursorShapePointer* = 4'u32
  EglOpenglApi* = 0x30A2'u32
  EglOpenglBit* = 0x0008'i32
  EglRedSize* = 0x3024'i32
  EglGreenSize* = 0x3023'i32
  EglBlueSize* = 0x3022'i32
  EglAlphaSize* = 0x3021'i32
  EglDepthSize* = 0x3025'i32
  EglRenderableType* = 0x3040'i32
  EglSurfaceType* = 0x3033'i32
  EglWindowBit* = 0x0004'i32
  EglContextMajorVersion* = 0x3098'i32
  EglContextMinorVersion* = 0x30FB'i32
  EglContextOpenGlProfileMask* = 0x30FD'i32
  EglContextCoreProfileBit* = 0x00000001'i32
  EglNone* = 0x3038'i32

type
  WlInterfacePtr* = ptr WlInterfaceObj
  WlMessageObj* {.bycopy.} = object
    name*: cstring
    signature*: cstring
    types*: ptr WlInterfacePtr

  WlInterfaceObj* {.bycopy.} = object
    name*: cstring
    version*: cint
    methodCount*: cint
    methods*: ptr WlMessageObj
    eventCount*: cint
    events*: ptr WlMessageObj

  WlArgument* {.bycopy.} = object
    raw*: uint64

  WlArrayObj* {.bycopy.} = object
    size*: csize_t
    alloc*: csize_t
    data*: pointer

  WlRegistryListener* {.bycopy.} = object
    global*: proc (data, reg: pointer; name: uint32; iface: cstring; ver: uint32) {.cdecl.}
    globalRemove*: proc (data, reg: pointer; name: uint32) {.cdecl.}

  XdgWmBaseListener* {.bycopy.} = object
    ping*: proc (data, base: pointer; serial: uint32) {.cdecl.}

  XdgSurfaceListener* {.bycopy.} = object
    configure*: proc (data, surf: pointer; serial: uint32) {.cdecl.}

  XdgToplevelListener* {.bycopy.} = object
    configure*: proc (data, top: pointer; w, h: int32; states: ptr WlArrayObj) {.cdecl.}
    close*: proc (data, top: pointer) {.cdecl.}

  WlSeatListener* {.bycopy.} = object
    capabilities*: proc (data, seat: pointer; caps: uint32) {.cdecl.}
    name*: proc (data, seat: pointer; n: cstring) {.cdecl.}

  WlPointerListener* {.bycopy.} = object
    enter*, leave*, motion*, button*, axis*, frame*, axisSource*, axisStop*, axisDiscrete*: pointer

  WlKeyboardListener* {.bycopy.} = object
    keymap*: proc (data, k: pointer; format: uint32; fd: cint; sz: uint32) {.cdecl.}
    enter*: proc (data, k: pointer; serial: uint32; surf: pointer; keys: ptr WlArrayObj) {.cdecl.}
    leave*: proc (data, k: pointer; serial: uint32; surf: pointer) {.cdecl.}
    key*: proc (data, k: pointer; serial, time, key, state: uint32) {.cdecl.}
    modifiers*: proc (data, k: pointer; serial, dep, lat, lock, grp: uint32) {.cdecl.}
    repeatInfo*: proc (data, k: pointer; rate, delay: int32) {.cdecl.}

  WlDataDeviceListener* {.bycopy.} = object
    dataOffer*: proc (data, dev, offer: pointer) {.cdecl.}
    enter*: proc (data, dev: pointer; ser: uint32; surf: pointer; x, y: int32; offer: pointer) {.cdecl.}
    leave*: proc (data, dev: pointer) {.cdecl.}
    motion*: proc (data, dev: pointer; tm: uint32; x, y: int32) {.cdecl.}
    drop*: proc (data, dev: pointer) {.cdecl.}
    selection*: proc (data, dev, offer: pointer) {.cdecl.}

  WlDataOfferListener* {.bycopy.} = object
    offer*: proc (data, offer: pointer; mime: cstring) {.cdecl.}
    sourceActions*: proc (data, offer: pointer; actions: uint32) {.cdecl.}
    action*: proc (data, offer: pointer; action: uint32) {.cdecl.}

  WlDataSourceListener* {.bycopy.} = object
    send*: proc (data, source: pointer; mime: cstring; fd: cint) {.cdecl.}
    cancelled*: proc (data, source: pointer) {.cdecl.}
    dndDropPerformed*: proc (data, source: pointer) {.cdecl.}
    dndFinished*: proc (data, source: pointer) {.cdecl.}
    action*: proc (data, source: pointer; action: uint32) {.cdecl.}

  WlDisplayConnectProc* = proc (name: cstring): pointer {.cdecl.}
  WlDisplayDisconnectProc* = proc (dpy: pointer) {.cdecl, raises: [].}
  WlDisplayGetFdProc* = proc (dpy: pointer): cint {.cdecl, raises: [].}
  WlDisplayFlushProc* = proc (dpy: pointer): cint {.cdecl, raises: [].}
  WlDisplayRoundtripProc* = proc (dpy: pointer): cint {.cdecl.}
  WlDisplayDispatchPendingProc* = proc (dpy: pointer): cint {.cdecl, raises: [].}
  WlDisplayPrepareReadProc* = proc (dpy: pointer): cint {.cdecl, raises: [].}
  WlDisplayCancelReadProc* = proc (dpy: pointer) {.cdecl, raises: [].}
  WlDisplayReadEventsProc* = proc (dpy: pointer): cint {.cdecl, raises: [].}
  WlProxyDestroyProc* = proc (proxy: pointer) {.cdecl, raises: [].}
  WlProxyAddListenerProc* = proc (proxy, listener, data: pointer): cint {.cdecl, raises: [].}
  WlProxyMarshalArrayFlagsProc* = proc (proxy: pointer; opcode: uint32;
                                        iface: WlInterfacePtr; version, flags: uint32;
                                        args: ptr WlArgument): pointer {.cdecl, raises: [].}
  WlProxyGetVersionProc* = proc (proxy: pointer): uint32 {.cdecl, raises: [].}
  WlEglWinCreateProc* = proc (surface: pointer; w, h: cint): pointer {.cdecl.}
  WlEglWinDestroyProc* = proc (eglWin: pointer) {.cdecl, raises: [].}
  WlEglWinResizeProc* = proc (eglWin: pointer; w, h, dx, dy: cint) {.cdecl, raises: [].}

  EglGetDisplayProc* = proc (nativeDpy: pointer): pointer {.cdecl.}
  EglInitProc* = proc (dpy: pointer; maj, min: ptr cint): cint {.cdecl.}
  EglBindApiProc* = proc (api: uint32): cint {.cdecl.}
  EglChooseCfgProc* = proc (dpy: pointer; attrs: ptr cint; cfgs: ptr pointer; maxCfg: cint; numCfg: ptr cint): cint {.cdecl.}
  EglCreateCtxProc* = proc (dpy, cfg, share: pointer; attrs: ptr cint): pointer {.cdecl.}
  EglCreateWinSurfProc* = proc (dpy, cfg, win: pointer; attrs: ptr cint): pointer {.cdecl.}
  EglMakeCurrentProc* = proc (dpy, draw, read, ctx: pointer): cint {.cdecl, raises: [].}
  EglSwapBuffersProc* = proc (dpy, surf: pointer): cint {.cdecl, raises: [].}
  EglSwapIntervalProc* = proc (dpy: pointer; interval: cint): cint {.cdecl, raises: [].}
  EglDestroySurfProc* = proc (dpy, surf: pointer): cint {.cdecl, raises: [].}
  EglDestroyCtxProc* = proc (dpy, ctx: pointer): cint {.cdecl, raises: [].}
  EglTerminateProc* = proc (dpy: pointer): cint {.cdecl, raises: [].}
  EglGetProcProc* = proc (name: cstring): pointer {.cdecl.}

  XkbCtxNewProc* = proc (flags: cint): pointer {.cdecl.}
  XkbCtxUnrefProc* = proc (ctx: pointer) {.cdecl, raises: [].}
  XkbKeymapFromStrProc* = proc (ctx: pointer; s: cstring; format, flags: cint): pointer {.cdecl.}
  XkbKeymapUnrefProc* = proc (km: pointer) {.cdecl, raises: [].}
  XkbStateNewProc* = proc (km: pointer): pointer {.cdecl.}
  XkbStateUnrefProc* = proc (st: pointer) {.cdecl, raises: [].}
  XkbStateUpdateMaskProc* = proc (st: pointer; dM, latM, locM, dG, latG, locG: uint32): cint {.cdecl.}
  XkbStateKeySymProc* = proc (st: pointer; key: uint32): uint32 {.cdecl.}
  XkbStateKeyUtf8Proc* = proc (st: pointer; key: uint32; buf: cstring; sz: csize_t): cint {.cdecl.}

  WaylandLibs* = ref object
    hWl, hWlEgl, hEgl, hXkb: LibHandle
    ifaceRegistry*, ifaceCompositor*, ifaceSurface*, ifaceSeat*, ifacePointer*, ifaceKeyboard*: WlInterfacePtr
    ifaceDataDeviceManager*, ifaceDataDevice*, ifaceDataOffer*, ifaceDataSource*: WlInterfacePtr
    ifaceCursorManagerObj*, ifaceCursorDeviceObj*, ifaceCursorTabletObj*: WlInterfaceObj
    ifaceCursorManager*, ifaceCursorDevice*, ifaceCursorTablet*: WlInterfacePtr
    cursorGetTypes*: array[1, WlInterfacePtr]
    cursorMgrReq*, cursorDevReq*: seq[WlMessageObj]
    ifaceXdgBase*, ifaceXdgPos*, ifaceXdgSurface*, ifaceXdgToplevel*: WlInterfacePtr
    xdgNullTypes*: array[6, WlInterfacePtr]
    xdgBaseGetTypes*: array[2, WlInterfacePtr]
    xdgSurfTopTypes*: array[1, WlInterfacePtr]
    xdgWmReq*, xdgWmEv*, xdgSurfReq*, xdgSurfEv*, xdgTopReq*, xdgTopEv*: seq[WlMessageObj]
    xdgWmIfaceObj*, xdgPosIfaceObj*, xdgSurfIfaceObj*, xdgTopIfaceObj*: WlInterfaceObj
    wlConnect*: WlDisplayConnectProc
    wlDisconnect*: WlDisplayDisconnectProc
    wlGetFd*: WlDisplayGetFdProc
    wlFlush*: WlDisplayFlushProc
    wlRoundtrip*: WlDisplayRoundtripProc
    wlDispatchPending*: WlDisplayDispatchPendingProc
    wlPrepareRead*: WlDisplayPrepareReadProc
    wlCancelRead*: WlDisplayCancelReadProc
    wlReadEvents*: WlDisplayReadEventsProc
    wlProxyDestroy*: WlProxyDestroyProc
    wlAddListener*: WlProxyAddListenerProc
    wlMarshalArray*: WlProxyMarshalArrayFlagsProc
    wlProxyVersion*: WlProxyGetVersionProc
    eglWinCreate*: WlEglWinCreateProc
    eglWinDestroy*: WlEglWinDestroyProc
    eglWinResize*: WlEglWinResizeProc
    eglGetDisplay*: EglGetDisplayProc
    eglInit*: EglInitProc
    eglBindApi*: EglBindApiProc
    eglChooseCfg*: EglChooseCfgProc
    eglCreateCtx*: EglCreateCtxProc
    eglCreateWinSurf*: EglCreateWinSurfProc
    eglMakeCurrent*: EglMakeCurrentProc
    eglSwapBuffers*: EglSwapBuffersProc
    eglSwapInterval*: EglSwapIntervalProc
    eglDestroySurf*: EglDestroySurfProc
    eglDestroyCtx*: EglDestroyCtxProc
    eglTerminate*: EglTerminateProc
    eglGetProc*: EglGetProcProc
    xkbCtxNew*: XkbCtxNewProc
    xkbCtxUnref*: XkbCtxUnrefProc
    xkbKeymapStr*: XkbKeymapFromStrProc
    xkbKeymapUnref*: XkbKeymapUnrefProc
    xkbStateNew*: XkbStateNewProc
    xkbStateUnref*: XkbStateUnrefProc
    xkbUpdateMask*: XkbStateUpdateMaskProc
    xkbKeySym*: XkbStateKeySymProc
    xkbKeyUtf8*: XkbStateKeyUtf8Proc

var gWaylandEglGetProc {.threadvar.}: EglGetProcProc

proc wlArgU*(v: uint32): WlArgument {.inline.} = WlArgument(raw: uint64(v))
proc wlArgI*(v: int32): WlArgument {.inline.} = WlArgument(raw: cast[uint64](int64(v)))
proc wlArgP*(v: pointer): WlArgument {.inline.} = WlArgument(raw: cast[uint64](v))
proc wlArgS*(v: cstring): WlArgument {.inline.} = WlArgument(raw: cast[uint64](v))

proc pickWlClipboardMime*(offered: openArray[string]): string =
  ## Preference order for text selection offers (Phase 19.1 unit-pinned).
  for cand in ["text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "STRING", "TEXT"]:
    for m in offered:
      if m == cand: return cand
  result = ""

proc initWlDataProtocolDescriptors(L: WaylandLibs) =
  ## Hand-built wp_cursor_shape_manager_v1 / _device_v1 descriptors (no
  ## libwayland symbol exists for staging protocols; shapes from
  ## /usr/include/wayland-protocols/cursor-shape-v1-enum.h).
  L.ifaceCursorManager = addr L.ifaceCursorManagerObj
  L.ifaceCursorDevice = addr L.ifaceCursorDeviceObj
  L.ifaceCursorTablet = addr L.ifaceCursorTabletObj
  L.cursorGetTypes = [addr L.ifaceCursorDeviceObj]
  let n0 = addr L.xdgNullTypes[0]
  L.cursorMgrReq = @[
    WlMessageObj(name: "destroy", signature: "", types: n0),
    WlMessageObj(name: "get_pointer", signature: "n", types: addr L.cursorGetTypes[0]),
    WlMessageObj(name: "get_tablet_tool_v2", signature: "n", types: addr L.ifaceCursorTablet)
  ]
  L.cursorDevReq = @[
    WlMessageObj(name: "destroy", signature: "", types: n0),
    WlMessageObj(name: "set_shape", signature: "uu", types: n0)
  ]
  L.ifaceCursorTabletObj = WlInterfaceObj(name: "wp_cursor_shape_tablet_tool_v1", version: 1, methodCount: 0, methods: nil, eventCount: 0, events: nil)
  L.ifaceCursorManagerObj = WlInterfaceObj(name: "wp_cursor_shape_manager_v1", version: 1,
    methodCount: cint(L.cursorMgrReq.len), methods: addr L.cursorMgrReq[0], eventCount: 0, events: nil)
  L.ifaceCursorDeviceObj = WlInterfaceObj(name: "wp_cursor_shape_device_v1", version: 1,
    methodCount: cint(L.cursorDevReq.len), methods: addr L.cursorDevReq[0], eventCount: 0, events: nil)

proc initXdgProtocolDescriptors(L: WaylandLibs) =
  L.ifaceXdgPos = addr L.xdgPosIfaceObj
  L.ifaceXdgSurface = addr L.xdgSurfIfaceObj
  L.ifaceXdgToplevel = addr L.xdgTopIfaceObj
  L.ifaceXdgBase = addr L.xdgWmIfaceObj
  L.xdgBaseGetTypes = [L.ifaceXdgSurface, L.ifaceSurface]
  L.xdgSurfTopTypes = [L.ifaceXdgToplevel]
  let n0 = addr L.xdgNullTypes[0]
  L.xdgWmReq = @[
    WlMessageObj(name: "destroy", signature: "", types: n0),
    WlMessageObj(name: "create_positioner", signature: "n", types: addr L.ifaceXdgPos),
    WlMessageObj(name: "get_xdg_surface", signature: "no", types: addr L.xdgBaseGetTypes[0]),
    WlMessageObj(name: "pong", signature: "u", types: n0)
  ]
  L.xdgWmEv = @[WlMessageObj(name: "ping", signature: "u", types: n0)]
  L.xdgPosIfaceObj = WlInterfaceObj(name: "xdg_positioner", version: 1, methodCount: 0, methods: nil, eventCount: 0, events: nil)
  L.xdgWmIfaceObj = WlInterfaceObj(name: "xdg_wm_base", version: 3,
    methodCount: cint(L.xdgWmReq.len), methods: addr L.xdgWmReq[0],
    eventCount: cint(L.xdgWmEv.len), events: addr L.xdgWmEv[0])
  L.xdgSurfReq = @[
    WlMessageObj(name: "destroy", signature: "", types: n0),
    WlMessageObj(name: "get_toplevel", signature: "n", types: addr L.xdgSurfTopTypes[0]),
    WlMessageObj(name: "get_popup", signature: "n?oo", types: n0),
    WlMessageObj(name: "set_window_geometry", signature: "iiii", types: n0),
    WlMessageObj(name: "ack_configure", signature: "u", types: n0)
  ]
  L.xdgSurfEv = @[WlMessageObj(name: "configure", signature: "u", types: n0)]
  L.xdgSurfIfaceObj = WlInterfaceObj(name: "xdg_surface", version: 3,
    methodCount: cint(L.xdgSurfReq.len), methods: addr L.xdgSurfReq[0],
    eventCount: cint(L.xdgSurfEv.len), events: addr L.xdgSurfEv[0])
  L.xdgTopReq = @[
    WlMessageObj(name: "destroy", signature: "", types: n0),
    WlMessageObj(name: "set_parent", signature: "?o", types: n0),
    WlMessageObj(name: "set_title", signature: "s", types: n0),
    WlMessageObj(name: "set_app_id", signature: "s", types: n0),
    WlMessageObj(name: "show_window_menu", signature: "ouii", types: n0),
    WlMessageObj(name: "move", signature: "ou", types: n0),
    WlMessageObj(name: "resize", signature: "ouu", types: n0),
    WlMessageObj(name: "set_max_size", signature: "ii", types: n0),
    WlMessageObj(name: "set_min_size", signature: "ii", types: n0)
  ]
  L.xdgTopEv = @[
    WlMessageObj(name: "configure", signature: "iia", types: n0),
    WlMessageObj(name: "close", signature: "", types: n0)
  ]
  L.xdgTopIfaceObj = WlInterfaceObj(name: "xdg_toplevel", version: 3,
    methodCount: cint(L.xdgTopReq.len), methods: addr L.xdgTopReq[0],
    eventCount: cint(L.xdgTopEv.len), events: addr L.xdgTopEv[0])

proc loadWaylandLibs*(): WaylandLibs =
  let hw = loadLib("libwayland-client.so.0")
  let hwe = loadLib("libwayland-egl.so.1")
  let he = loadLib("libEGL.so.1")
  if hw == nil or hwe == nil or he == nil:
    if hw != nil: unloadLib(hw)
    if hwe != nil: unloadLib(hwe)
    if he != nil: unloadLib(he)
    return nil
  let L = WaylandLibs(hWl: hw, hWlEgl: hwe, hEgl: he, hXkb: loadLib("libxkbcommon.so.0"))
  L.ifaceRegistry = cast[WlInterfacePtr](hw.symAddr("wl_registry_interface"))
  L.ifaceCompositor = cast[WlInterfacePtr](hw.symAddr("wl_compositor_interface"))
  L.ifaceSurface = cast[WlInterfacePtr](hw.symAddr("wl_surface_interface"))
  L.ifaceSeat = cast[WlInterfacePtr](hw.symAddr("wl_seat_interface"))
  L.ifacePointer = cast[WlInterfacePtr](hw.symAddr("wl_pointer_interface"))
  L.ifaceKeyboard = cast[WlInterfacePtr](hw.symAddr("wl_keyboard_interface"))
  L.ifaceDataDeviceManager = cast[WlInterfacePtr](hw.symAddr("wl_data_device_manager_interface"))
  L.ifaceDataDevice = cast[WlInterfacePtr](hw.symAddr("wl_data_device_interface"))
  L.ifaceDataOffer = cast[WlInterfacePtr](hw.symAddr("wl_data_offer_interface"))
  L.ifaceDataSource = cast[WlInterfacePtr](hw.symAddr("wl_data_source_interface"))
  L.wlConnect = cast[WlDisplayConnectProc](hw.symAddr("wl_display_connect"))
  L.wlDisconnect = cast[WlDisplayDisconnectProc](hw.symAddr("wl_display_disconnect"))
  L.wlGetFd = cast[WlDisplayGetFdProc](hw.symAddr("wl_display_get_fd"))
  L.wlFlush = cast[WlDisplayFlushProc](hw.symAddr("wl_display_flush"))
  L.wlRoundtrip = cast[WlDisplayRoundtripProc](hw.symAddr("wl_display_roundtrip"))
  L.wlDispatchPending = cast[WlDisplayDispatchPendingProc](hw.symAddr("wl_display_dispatch_pending"))
  L.wlPrepareRead = cast[WlDisplayPrepareReadProc](hw.symAddr("wl_display_prepare_read"))
  L.wlCancelRead = cast[WlDisplayCancelReadProc](hw.symAddr("wl_display_cancel_read"))
  L.wlReadEvents = cast[WlDisplayReadEventsProc](hw.symAddr("wl_display_read_events"))
  L.wlProxyDestroy = cast[WlProxyDestroyProc](hw.symAddr("wl_proxy_destroy"))
  L.wlAddListener = cast[WlProxyAddListenerProc](hw.symAddr("wl_proxy_add_listener"))
  L.wlMarshalArray = cast[WlProxyMarshalArrayFlagsProc](hw.symAddr("wl_proxy_marshal_array_flags"))
  L.wlProxyVersion = cast[WlProxyGetVersionProc](hw.symAddr("wl_proxy_get_version"))
  L.eglWinCreate = cast[WlEglWinCreateProc](hwe.symAddr("wl_egl_window_create"))
  L.eglWinDestroy = cast[WlEglWinDestroyProc](hwe.symAddr("wl_egl_window_destroy"))
  L.eglWinResize = cast[WlEglWinResizeProc](hwe.symAddr("wl_egl_window_resize"))
  L.eglGetDisplay = cast[EglGetDisplayProc](he.symAddr("eglGetDisplay"))
  L.eglInit = cast[EglInitProc](he.symAddr("eglInitialize"))
  L.eglBindApi = cast[EglBindApiProc](he.symAddr("eglBindAPI"))
  L.eglChooseCfg = cast[EglChooseCfgProc](he.symAddr("eglChooseConfig"))
  L.eglCreateCtx = cast[EglCreateCtxProc](he.symAddr("eglCreateContext"))
  L.eglCreateWinSurf = cast[EglCreateWinSurfProc](he.symAddr("eglCreateWindowSurface"))
  L.eglMakeCurrent = cast[EglMakeCurrentProc](he.symAddr("eglMakeCurrent"))
  L.eglSwapBuffers = cast[EglSwapBuffersProc](he.symAddr("eglSwapBuffers"))
  L.eglSwapInterval = cast[EglSwapIntervalProc](he.symAddr("eglSwapInterval"))
  L.eglDestroySurf = cast[EglDestroySurfProc](he.symAddr("eglDestroySurface"))
  L.eglDestroyCtx = cast[EglDestroyCtxProc](he.symAddr("eglDestroyContext"))
  L.eglTerminate = cast[EglTerminateProc](he.symAddr("eglTerminate"))
  L.eglGetProc = cast[EglGetProcProc](he.symAddr("eglGetProcAddress"))
  if L.hXkb != nil:
    L.xkbCtxNew = cast[XkbCtxNewProc](L.hXkb.symAddr("xkb_context_new"))
    L.xkbCtxUnref = cast[XkbCtxUnrefProc](L.hXkb.symAddr("xkb_context_unref"))
    L.xkbKeymapStr = cast[XkbKeymapFromStrProc](L.hXkb.symAddr("xkb_keymap_new_from_string"))
    L.xkbKeymapUnref = cast[XkbKeymapUnrefProc](L.hXkb.symAddr("xkb_keymap_unref"))
    L.xkbStateNew = cast[XkbStateNewProc](L.hXkb.symAddr("xkb_state_new"))
    L.xkbStateUnref = cast[XkbStateUnrefProc](L.hXkb.symAddr("xkb_state_unref"))
    L.xkbUpdateMask = cast[XkbStateUpdateMaskProc](L.hXkb.symAddr("xkb_state_update_mask"))
    L.xkbKeySym = cast[XkbStateKeySymProc](L.hXkb.symAddr("xkb_state_key_get_one_sym"))
    L.xkbKeyUtf8 = cast[XkbStateKeyUtf8Proc](L.hXkb.symAddr("xkb_state_key_get_utf8"))
  gWaylandEglGetProc = L.eglGetProc
  initXdgProtocolDescriptors(L)
  initWlDataProtocolDescriptors(L)
  result = L

proc waylandGlGetProc*(name: cstring): pointer {.cdecl.} =
  if gWaylandEglGetProc != nil: gWaylandEglGetProc(name) else: nil
