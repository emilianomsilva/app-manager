## Pure-Nim X11 + GLX C-ABI bindings via runtime dynlib (zero SDL2, zero -dev headers).
## Layer 3 (backends): imports contracts/* and std/* ONLY.

const
  X11Lib* = "libX11.so.6"
  GlxLib* = "libGLX.so.0(|.1)"

  # Event masks & types
  KeyPressMask* = 1'i64 shl 0
  ButtonPressMask* = 1'i64 shl 2
  ButtonReleaseMask* = 1'i64 shl 3
  ExposureMask* = 1'i64 shl 15
  StructureNotifyMask* = 1'i64 shl 17
  PointerMotionMask* = 1'i64 shl 6

  KeyPressEv* = 2'i32
  ButtonPressEv* = 4'i32
  ButtonReleaseEv* = 5'i32
  MotionNotifyEv* = 6'i32
  ExposeEv* = 12'i32
  ConfigureNotifyEv* = 22'i32
  SelectionRequestEv* = 30'i32
  SelectionNotifyEv* = 31'i32
  ClientMessageEv* = 33'i32

  ShiftMask* = 1'u32
  ControlMask* = 4'u32
  CwBackPixel* = 1'u64 shl 1
  CwBorderPixel* = 1'u64 shl 3
  CwColormap* = 1'u64 shl 13
  CwEventMask* = 1'u64 shl 11

  PropModeReplace* = 0.cint
  AllocNone* = 0.cint
  InputOutput* = 1.cuint
  AnyPropertyType* = 0'u64

  # Standard X11 cursor glyphs (<X11/cursorfont.h>)
  XcHand2* = 60.cuint
  XcLeftPtr* = 68.cuint
  XcXterm* = 152.cuint

  # Common KeySyms
  XkBackSpace* = 0xFF08'u64
  XkTab* = 0xFF09'u64
  XkReturn* = 0xFF0D'u64
  XkEscape* = 0xFF1B'u64
  XkHome* = 0xFF50'u64
  XkLeft* = 0xFF51'u64
  XkUp* = 0xFF52'u64
  XkRight* = 0xFF53'u64
  XkDown* = 0xFF54'u64
  XkEnd* = 0xFF57'u64
  XkDelete* = 0xFFFF'u64
  XkIsoLeftTab* = 0xFE20'u64
  XkKpEnter* = 0xFF8D'u64
  XkKpHome* = 0xFF95'u64
  XkKpLeft* = 0xFF96'u64
  XkKpUp* = 0xFF97'u64
  XkKpRight* = 0xFF98'u64
  XkKpDown* = 0xFF99'u64
  XkKpEnd* = 0xFF9C'u64
  XkKpDelete* = 0xFF9F'u64
  XaString* = 31'u64
  XimStyleNothing* = 0x0408'u64

  # GLX attributes
  GlxUseGl* = 1.cint
  GlxDoublebuffer* = 5.cint
  GlxRedSize* = 8.cint
  GlxGreenSize* = 9.cint
  GlxBlueSize* = 10.cint
  GlxAlphaSize* = 11.cint
  GlxDepthSize* = 12.cint
  GlxDrawableType* = 0x8010.cint
  GlxRenderType* = 0x8011.cint
  GlxXRenderable* = 0x8012.cint
  GlxWindowBit* = 1.cint
  GlxRgbaBit* = 1.cint
  GlxCtxMajorVerArb* = 0x2091.cint
  GlxCtxMinorVerArb* = 0x2092.cint
  GlxCtxProfileMaskArb* = 0x9126.cint
  GlxCtxCoreProfileBitArb* = 1.cint
  GlxTrue* = 1.cint
  GlxNone* = 0.cint

type
  XDisplay* = pointer
  XWindow* = uint64
  XColormap* = uint64
  XAtom* = uint64
  XCursor* = uint64
  GlxContext* = pointer
  GlxFbConfig* = pointer

  XVisualInfo* = object
    visual*: pointer
    visualId*: uint64
    screen*: cint
    depth*: cint
    class*: cint
    redMask*, greenMask*, blueMask*: uint64
    colormapSize*, bitsPerRgb*: cint

  XSetWindowAttributes* = object
    backgroundPixmap*: uint64
    backgroundPixel*: uint64
    borderPixmap*: uint64
    borderPixel*: uint64
    bitGravity*: cint
    winGravity*: cint
    backingStore*: cint
    backingPlanes*: uint64
    backingPixel*: uint64
    saveUnder*: cint
    eventMask*: int64
    doNotPropagateMask*: int64
    overrideRedirect*: cint
    colormap*: XColormap
    cursor*: XCursor

  XSizeHints* = object
    flags*: int64
    x*, y*, width*, height*: cint
    minWidth*, minHeight*, maxWidth*, maxHeight*: cint
    widthInc*, heightInc*: cint
    minAspectX*, minAspectY*, maxAspectX*, maxAspectY*: cint
    baseWidth*, baseHeight*, winGravity*: cint

  XAnyEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    window*: XWindow

  XKeyEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    window*, root*, subwindow*: XWindow
    time*: uint64
    x*, y*, xRoot*, yRoot*: cint
    state*, keycode*, sameScreen*: cuint

  XButtonEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    window*, root*, subwindow*: XWindow
    time*: uint64
    x*, y*, xRoot*, yRoot*: cint
    state*, button*, sameScreen*: cuint

  XMotionEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    window*, root*, subwindow*: XWindow
    time*: uint64
    x*, y*, xRoot*, yRoot*: cint
    state*: cuint
    isHint*: char
    sameScreen*: cint

  XConfigureEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    event*, window*: XWindow
    x*, y*, width*, height*, borderWidth*: cint
    above*: XWindow
    overrideRedirect*: cint

  XClientMessageEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    window*: XWindow
    messageType*: XAtom
    format*: cint
    dataL*: array[5, int64]

  XSelectionRequestEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    owner*, requestor*: XWindow
    selection*, target*, property*: XAtom
    time*: uint64

  XSelectionNotifyEv* = object
    evType*: cint
    serial*: uint64
    sendEvent*: cint
    display*: XDisplay
    requestor*: XWindow
    selection*, target*, property*: XAtom
    time*: uint64

  XEventRaw* {.union.} = object
    evType*: cint
    anyEv*: XAnyEv
    key*: XKeyEv
    button*: XButtonEv
    motion*: XMotionEv
    configure*: XConfigureEv
    client*: XClientMessageEv
    selReq*: XSelectionRequestEv
    selNotify*: XSelectionNotifyEv
    padding*: array[24, int64]

  GlxCreateCtxAttribsProc* = proc (dpy: XDisplay; cfg: GlxFbConfig; share: GlxContext;
                                   direct: cint; attribs: ptr cint): GlxContext {.cdecl.}
  GlxSwapIntervalExtProc* = proc (dpy: XDisplay; drawable: XWindow; interval: cint) {.cdecl.}

proc xOpenDisplay*(name: cstring): XDisplay {.importc: "XOpenDisplay", dynlib: X11Lib.}
proc xCloseDisplay*(dpy: XDisplay): cint {.importc: "XCloseDisplay", dynlib: X11Lib.}
proc xDefaultScreen*(dpy: XDisplay): cint {.importc: "XDefaultScreen", dynlib: X11Lib.}
proc xRootWindow*(dpy: XDisplay; scr: cint): XWindow {.importc: "XRootWindow", dynlib: X11Lib.}
proc xConnectionNumber*(dpy: XDisplay): cint {.importc: "XConnectionNumber", dynlib: X11Lib.}
proc xDisplayWidth*(dpy: XDisplay; scr: cint): cint {.importc: "XDisplayWidth", dynlib: X11Lib.}
proc xDisplayWidthMM*(dpy: XDisplay; scr: cint): cint {.importc: "XDisplayWidthMM", dynlib: X11Lib.}
proc xResourceManagerString*(dpy: XDisplay): cstring {.importc: "XResourceManagerString", dynlib: X11Lib.}
proc xCreateColormap*(dpy: XDisplay; w: XWindow; vis: pointer; alloc: cint): XColormap {.importc: "XCreateColormap", dynlib: X11Lib.}
proc xFreeColormap*(dpy: XDisplay; cm: XColormap): cint {.importc: "XFreeColormap", dynlib: X11Lib.}
proc xCreateWindow*(dpy: XDisplay; parent: XWindow; x, y: cint; w, h, bw: cuint; depth: cint;
                    class: cuint; vis: pointer; mask: uint64; attrs: ptr XSetWindowAttributes): XWindow {.importc: "XCreateWindow", dynlib: X11Lib.}
proc xDestroyWindow*(dpy: XDisplay; w: XWindow): cint {.importc: "XDestroyWindow", dynlib: X11Lib.}
proc xMapWindow*(dpy: XDisplay; w: XWindow): cint {.importc: "XMapWindow", dynlib: X11Lib.}
proc xStoreName*(dpy: XDisplay; w: XWindow; name: cstring): cint {.importc: "XStoreName", dynlib: X11Lib.}
proc xInternAtom*(dpy: XDisplay; name: cstring; onlyIfExists: cint): XAtom {.importc: "XInternAtom", dynlib: X11Lib.}
proc xSetWmProtocols*(dpy: XDisplay; w: XWindow; protos: ptr XAtom; count: cint): cint {.importc: "XSetWMProtocols", dynlib: X11Lib.}
proc xSetWmNormalHints*(dpy: XDisplay; w: XWindow; hints: ptr XSizeHints) {.importc: "XSetWMNormalHints", dynlib: X11Lib.}
proc xPending*(dpy: XDisplay): cint {.importc: "XPending", dynlib: X11Lib.}
proc xNextEvent*(dpy: XDisplay; ev: ptr XEventRaw): cint {.importc: "XNextEvent", dynlib: X11Lib.}
proc xCheckTypedWindowEvent*(dpy: XDisplay; w: XWindow; evType: cint; ev: ptr XEventRaw): cint {.importc: "XCheckTypedWindowEvent", dynlib: X11Lib.}
proc xPutBackEvent*(dpy: XDisplay; ev: ptr XEventRaw): cint {.importc: "XPutBackEvent", dynlib: X11Lib.}
proc xTranslateCoordinates*(dpy: XDisplay; srcW, dstW: XWindow; srcX, srcY: cint;
                            dstX, dstY: ptr cint; child: ptr XWindow): cint {.importc: "XTranslateCoordinates", dynlib: X11Lib.}
proc xFlush*(dpy: XDisplay): cint {.importc: "XFlush", dynlib: X11Lib.}
proc xSendEvent*(dpy: XDisplay; w: XWindow; prop: cint; mask: int64; ev: ptr XEventRaw): cint {.importc: "XSendEvent", dynlib: X11Lib.}
proc xLookupString*(ev: ptr XKeyEv; buf: cstring; bytes: cint; keysym: ptr uint64; status: pointer): cint {.importc: "XLookupString", dynlib: X11Lib.}
proc xOpenIm*(dpy: XDisplay; db: pointer; resName, resClass: cstring): pointer {.importc: "XOpenIM", dynlib: X11Lib.}
proc xCloseIm*(im: pointer): cint {.importc: "XCloseIM", dynlib: X11Lib.}
proc xCreateIc*(im: pointer): pointer {.importc: "XCreateIC", dynlib: X11Lib, varargs.}
proc xDestroyIc*(ic: pointer) {.importc: "XDestroyIC", dynlib: X11Lib.}
proc xutf8LookupString*(ic: pointer; ev: ptr XKeyEv; buf: cstring; bytes: cint;
                        keysym: ptr uint64; status: ptr cint): cint {.importc: "Xutf8LookupString", dynlib: X11Lib.}
proc xCreateFontCursor*(dpy: XDisplay; shape: cuint): XCursor {.importc: "XCreateFontCursor", dynlib: X11Lib.}
proc xDefineCursor*(dpy: XDisplay; w: XWindow; c: XCursor): cint {.importc: "XDefineCursor", dynlib: X11Lib.}
proc xFreeCursor*(dpy: XDisplay; c: XCursor): cint {.importc: "XFreeCursor", dynlib: X11Lib.}
proc xFree*(p: pointer): cint {.importc: "XFree", dynlib: X11Lib.}
proc xChangeProperty*(dpy: XDisplay; w: XWindow; prop, kind: XAtom; format, mode: cint;
                      data: pointer; nelem: cint): cint {.importc: "XChangeProperty", dynlib: X11Lib.}
proc xGetWindowProperty*(dpy: XDisplay; w: XWindow; prop: XAtom; off, len: int64; del: cint;
                         reqType: XAtom; actType: ptr XAtom; actFmt: ptr cint;
                         nItems, bytesAfter: ptr uint64; propRet: ptr pointer): cint {.importc: "XGetWindowProperty", dynlib: X11Lib.}
proc xSetSelectionOwner*(dpy: XDisplay; sel: XAtom; owner: XWindow; time: uint64): cint {.importc: "XSetSelectionOwner", dynlib: X11Lib.}
proc xGetSelectionOwner*(dpy: XDisplay; sel: XAtom): XWindow {.importc: "XGetSelectionOwner", dynlib: X11Lib.}
proc xConvertSelection*(dpy: XDisplay; sel, target, prop: XAtom; req: XWindow; time: uint64): cint {.importc: "XConvertSelection", dynlib: X11Lib.}

proc glXChooseFbConfig*(dpy: XDisplay; scr: cint; attribs: ptr cint; n: ptr cint): ptr GlxFbConfig {.importc: "glXChooseFBConfig", dynlib: GlxLib.}
proc glXGetVisualFromFbConfig*(dpy: XDisplay; cfg: GlxFbConfig): ptr XVisualInfo {.importc: "glXGetVisualFromFBConfig", dynlib: GlxLib.}
proc glXMakeCurrent*(dpy: XDisplay; w: XWindow; ctx: GlxContext): cint {.importc: "glXMakeCurrent", dynlib: GlxLib.}
proc glXDestroyContext*(dpy: XDisplay; ctx: GlxContext) {.importc: "glXDestroyContext", dynlib: GlxLib.}
proc glXSwapBuffers*(dpy: XDisplay; w: XWindow) {.importc: "glXSwapBuffers", dynlib: GlxLib.}
proc glXGetProcAddressArb*(name: cstring): pointer {.importc: "glXGetProcAddressARB", dynlib: GlxLib, cdecl.}
