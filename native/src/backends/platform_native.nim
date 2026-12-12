## Unified Zero-SDL2 Native OS Platform Facade (Win32, macOS Cocoa, Linux Wayland + X11/GLX).
## Layer 3 (backends): zero libSDL2 linkage or dependency on any OS target!

import std/[os, strutils]
import contracts/[events, i18n_types, nodes, os_types, style]
import ./[platform_cocoa, platform_wayland, platform_win32, wayland_clipboard]

when defined(linux) or defined(bsd):
  import ./[platform_x11, platform_x11_multi, wayland_abi, x11_gl_abi]
elif defined(windows):
  import ./win32_abi

export DropFileEvent, describeCocoaBackend, describeWin32Backend, probeWaylandSupport
when defined(linux) or defined(bsd):
  export DetachedX11Window, openDetachedWindow, getDetachedSizes, makeCurrentDetached,
         makeCurrentPrimary, swapDetachedBuffers, pumpDetachedEvents, pumpDetachedInput,
         syncDetachedCursor, closeDetachedWindow

type
  NativePlatform* = ref object
    when defined(linux) or defined(bsd):
      useWayland*: bool
      wl*: WaylandPlatform
      x11*: X11Platform
    elif defined(windows):
      win32*: Win32Platform
    elif defined(macosx):
      cocoa*: CocoaPlatform
    backendSummary*: string

when defined(linux) or defined(bsd):
  var gNativeUseWayland {.threadvar.}: bool

proc nativeGlGetProcAddress*(name: cstring): pointer {.cdecl.} =
  when defined(windows):
    wglGetProcAddress(name)
  elif defined(macosx):
    cocoaGlGetProc(name)
  elif defined(linux) or defined(bsd):
    if gNativeUseWayland: waylandGlGetProc(name)
    else: glXGetProcAddressArb(name)
  else:
    discard name; nil

proc initNativePlatform*(title: string; width, height, minW, minH: int32;
                         hidden = false): NativePlatform =
  ## Initializes pure-Nim native OS window + OpenGL 3.3 Core context with zero SDL2.
  when defined(windows):
    let w = initWin32Platform(title, width, height, minW, minH, hidden)
    result = NativePlatform(win32: w, backendSummary: "Zero-SDL2 (Win32/WGL dpi=" & $w.dpiScale & ")")
  elif defined(macosx):
    let c = initCocoaPlatform(title, width, height, minW, minH, hidden)
    result = NativePlatform(cocoa: c, backendSummary: "Zero-SDL2 (Cocoa/AppKit scale=" & $c.dpiScale & ")")
  elif defined(linux) or defined(bsd):
    let wl = probeWaylandSupport()
    let envBackend = getEnv("APP_MANAGER_BACKEND").toLowerAscii()
    let wantWl = envBackend == "wayland" or (envBackend != "x11" and wl.available and getEnv("DISPLAY").len == 0)
    if wantWl and wl.available and wl.hasWaylandEgl and wl.hasEgl:
      let wlPlat = initWaylandPlatform(title, width, height, minW, minH, hidden)
      gNativeUseWayland = true
      return NativePlatform(useWayland: true, wl: wlPlat,
        backendSummary: "Zero-SDL2 (Native Wayland " & wl.compositorSocket & "/EGL scale=" & $wlPlat.dpiScale & ")")
    let x11 = initX11Platform(title, width, height, minW, minH, hidden)
    gNativeUseWayland = false
    let wlTag = if wl.available: "Wayland=" & wl.compositorSocket & " + X11/GLX" else: "X11/GLX"
    result = NativePlatform(useWayland: false, x11: x11,
      backendSummary: "Zero-SDL2 (" & wlTag & ", dpi=" & $x11.dpiScale & ")")

proc setWindowTitle*(p: NativePlatform; title: string) =
  if p == nil: return
  when defined(windows): setWindowTitle(p.win32, title)
  elif defined(macosx): setWindowTitle(p.cocoa, title)
  elif defined(linux) or defined(bsd):
    if p.useWayland: setWindowTitle(p.wl, title) else: setWindowTitle(p.x11, title)

proc getSizes*(p: NativePlatform): tuple[logicalW, logicalH, drawableW, drawableH: int32] =
  when defined(windows): getSizes(p.win32)
  elif defined(macosx): getSizes(p.cocoa)
  elif defined(linux) or defined(bsd):
    if p.useWayland: getSizes(p.wl) else: getSizes(p.x11)
  else: (1000'i32, 700'i32, 1000'i32, 700'i32)

proc swapBuffers*(p: NativePlatform) =
  if p == nil: return
  when defined(windows): swapBuffers(p.win32)
  elif defined(macosx): swapBuffers(p.cocoa)
  elif defined(linux) or defined(bsd):
    if p.useWayland: swapBuffers(p.wl) else: swapBuffers(p.x11)

proc makeClipboardOps*(p: NativePlatform): ClipboardOps =
  when defined(windows): makeWin32ClipboardOps(p.win32)
  elif defined(macosx): makeCocoaClipboardOps(p.cocoa)
  elif defined(linux) or defined(bsd):
    if p.useWayland: makeWaylandClipboardOps(p.wl) else: makeX11ClipboardOps(p.x11)
  else: ClipboardOps(getText: proc (): string = "", setText: proc (t: string) = discard t)

proc pollEvents*(p: NativePlatform; timeoutMs: int32; input: var UiInputState;
                 keyEv: var TextInputEvent; dt: var float32; hadInput: var bool): bool =
  when defined(windows): pollEvents(p.win32, timeoutMs, input, keyEv, dt, hadInput)
  elif defined(macosx): pollEvents(p.cocoa, timeoutMs, input, keyEv, dt, hadInput)
  elif defined(linux) or defined(bsd):
    if p.useWayland: pollEvents(p.wl, timeoutMs, input, keyEv, dt, hadInput)
    else: pollEvents(p.x11, timeoutMs, input, keyEv, dt, hadInput)
  else: false

proc popDroppedFiles*(p: NativePlatform): seq[DropFileEvent] =
  when defined(windows): popDroppedFiles(p.win32)
  elif defined(linux) or defined(bsd):
    if p.useWayland: @[] else: popDroppedFiles(p.x11)
  else: @[]

proc popF12Pressed*(p: NativePlatform): bool =
  when defined(windows): popF12Pressed(p.win32)
  elif defined(macosx): popF12Pressed(p.cocoa)
  elif defined(linux) or defined(bsd):
    if p.useWayland: popF12Pressed(p.wl) else: popF12Pressed(p.x11)
  else: false

proc setSwapInterval*(p: NativePlatform; interval: int32) =
  if p == nil: return
  when defined(linux) or defined(bsd):
    if p.useWayland: setSwapInterval(p.wl, interval) else: setSwapInterval(p.x11, interval)
  else: discard interval

proc syncCursor*(p: NativePlatform; hoveredId: string; nodes: openArray[InteractiveNode]) =
  if p == nil: return
  when defined(windows): syncCursor(p.win32, hoveredId, nodes)
  elif defined(macosx): syncCursor(p.cocoa, hoveredId, nodes)
  elif defined(linux) or defined(bsd):
    if not p.useWayland: syncCursor(p.x11, hoveredId, nodes)
    elif p.wl != nil:
      var wantKind = ckDefault
      if hoveredId.len > 0:
        for i in 0 .. nodes.high:
          if nodes[i].id == hoveredId: wantKind = nodes[i].cursor; break
      syncWaylandCursor(p.wl, wantKind)

proc syncIme*(p: NativePlatform; focusedId: string; nodes: openArray[InteractiveNode]) =
  when defined(linux) or defined(bsd):
    if p != nil and not p.useWayland: syncIme(p.x11, focusedId, nodes)
  else:
    discard p; discard focusedId; discard nodes

proc destroy*(p: NativePlatform) =
  if p == nil: return
  when defined(windows):
    if p.win32 != nil: destroy(p.win32); p.win32 = nil
  elif defined(macosx):
    if p.cocoa != nil: destroy(p.cocoa); p.cocoa = nil
  elif defined(linux) or defined(bsd):
    if p.useWayland and p.wl != nil: destroy(p.wl); p.wl = nil
    elif not p.useWayland and p.x11 != nil: destroy(p.x11); p.x11 = nil
    gNativeUseWayland = false
