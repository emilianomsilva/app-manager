## Pure-Nim Clean-Room Win32 Native OS Window + WGL OpenGL 3.3 Core + UTF-16 Clipboard/DragDrop (ZERO SDL2).
## Layer 3 (backends): imports contracts/*, win32_abi, and std/* ONLY.

when defined(windows):
  import std/[dynlib, math, times]
  import contracts/[events, i18n_types, nodes, os_types, style]
  import ./win32_abi

  type
    Win32Platform* = ref object
      hwnd*: HWND
      hdc*: HDC
      hglrc*: HGLRC
      winW*, winH*, minW*, minH*: int32
      dpiScale*: float32
      closed*, f12Pressed*, redrawn*: bool
      highSurrogate: uint16
      keyQueue*: seq[TextInputEvent]
      pendingDrops*: seq[DropFileEvent]
      pendPress*, pendRelease*, mouseDown*: bool
      lastMouseX*, lastMouseY*, pendWheel*: float32
      curArrow, curHand, curIbeam: HCURSOR
      curKind: CursorKind
      lastNs: int64

    DetachedWin32Window* = ref object
      parent*: Win32Platform
      hwnd*: HWND
      hdc*: HDC
      winW*, winH*: int32
      closedByUser*: bool

  var gWinClipHwnd {.threadvar.}: HWND

  proc detectWinDpi(h: HWND): float32 =
    let u32 = loadLib(User32Lib)
    if u32 != nil:
      let getDpi = cast[proc (hwnd: HWND): uint32 {.stdcall.}](u32.symAddr("GetDpiForWindow"))
      if getDpi != nil and h != nil:
        let dpi = getDpi(h)
        unloadLib(u32)
        if dpi >= 96'u32: return clamp(float32(dpi) / 96.0'f32, 1.0'f32, 4.0'f32)
      unloadLib(u32)
    1.0'f32

  proc enablePerMonitorDpi() =
    let u32 = loadLib(User32Lib)
    if u32 != nil:
      let setCtx = cast[proc (v: int): cint {.stdcall.}](u32.symAddr("SetProcessDpiAwarenessContext"))
      if setCtx != nil: discard setCtx(-4) # PER_MONITOR_AWARE_V2
      unloadLib(u32)

  proc win32WndProc(hwnd: HWND; msg: uint32; wp: uint64; lp: int64): int64 {.stdcall.} =
    let wpRef = cast[Win32Platform](winGetWindowLongPtr(hwnd, -21)) # GWLP_USERDATA
    if wpRef == nil:
      return winDefWindowProcW(hwnd, msg, wp, lp)
    let invS = 1.0'f32 / max(1.0'f32, wpRef.dpiScale)
    case msg
    of WmClose:
      wpRef.closed = true; return 0
    of WmSize:
      wpRef.winW = max(1'i32, int32(lp and 0xFFFF'i64))
      wpRef.winH = max(1'i32, int32((lp shr 16) and 0xFFFF'i64))
      wpRef.redrawn = true; return 0
    of WmGetMinMaxInfo:
      let mmi = cast[ptr MINMAXINFO](lp)
      mmi.ptMinTrackSize.x = int32(round(float32(wpRef.minW) * wpRef.dpiScale))
      mmi.ptMinTrackSize.y = int32(round(float32(wpRef.minH) * wpRef.dpiScale))
      return 0
    of WmDpiChanged:
      let newDpi = uint32(wp and 0xFFFF'u64)
      if newDpi >= 96'u32: wpRef.dpiScale = clamp(float32(newDpi) / 96.0'f32, 1.0'f32, 4.0'f32)
      let sug = cast[ptr WINRECT](lp)
      if sug != nil:
        discard winSetWindowPos(hwnd, nil, sug.left, sug.top, sug.right - sug.left, sug.bottom - sug.top, 0x0014'u32)
      wpRef.redrawn = true; return 0
    of WmMouseMove:
      wpRef.lastMouseX = float32(int16(lp and 0xFFFF'i64)) * invS
      wpRef.lastMouseY = float32(int16((lp shr 16) and 0xFFFF'i64)) * invS
      wpRef.redrawn = true; return 0
    of WmLButtonDown:
      discard winSetCapture(hwnd)
      wpRef.mouseDown = true; wpRef.pendPress = true; wpRef.redrawn = true; return 0
    of WmLButtonUp:
      discard winReleaseCapture()
      wpRef.mouseDown = false; wpRef.pendRelease = true; wpRef.redrawn = true; return 0
    of WmSetCursor:
      if (lp and 0xFFFF'i64) == 1'i64:
        case wpRef.curKind
        of ckDefault: discard winSetCursor(wpRef.curArrow)
        of ckPointer: discard winSetCursor(wpRef.curHand)
        of ckText: discard winSetCursor(wpRef.curIbeam)
        return 1
      return winDefWindowProcW(hwnd, msg, wp, lp)
    of WmMouseWheel:
      wpRef.pendWheel += float32(int16((wp shr 16) and 0xFFFF'u64)) / 120.0'f32
      wpRef.redrawn = true; return 0
    of WmKeyDown:
      let vk = uint32(wp and 0xFFFF'u64)
      if vk == 0x7B'u32: wpRef.f12Pressed = true; wpRef.redrawn = true; return 0 # VK_F12
      let ctrl = (winGetKeyState(0x11) and 0x8000'i16) != 0'i16
      let shift = (winGetKeyState(0x10) and 0x8000'i16) != 0'i16
      let act = mapWinVkToKeyAction(vk, ctrl, shift)
      if act != kaNone:
        wpRef.keyQueue.add(TextInputEvent(keyAction: act, shiftDown: shift, ctrlDown: ctrl))
        wpRef.redrawn = true
      return 0
    of WmChar:
      let ch = uint16(wp and 0xFFFF'u64)
      if ch >= 0xD800'u16 and ch <= 0xDBFF'u16:
        wpRef.highSurrogate = ch
      elif wpRef.highSurrogate != 0'u16:
        let s = utf16LeToUtf8([wpRef.highSurrogate, ch])
        wpRef.highSurrogate = 0'u16
        wpRef.keyQueue.add(TextInputEvent(textInput: s)); wpRef.redrawn = true
      elif ch >= 32'u16 and ch != 127'u16:
        wpRef.keyQueue.add(TextInputEvent(textInput: utf16LeToUtf8([ch]))); wpRef.redrawn = true
      return 0
    of WmDropFiles:
      let hDrop = cast[pointer](wp)
      let cnt = winDragQueryFileW(hDrop, 0xFFFFFFFF'u32, nil, 0)
      var paths: seq[string] = @[]
      for i in 0'u32 ..< cnt:
        let ln = winDragQueryFileW(hDrop, i, nil, 0)
        if ln > 0'u32:
          var buf = newSeq[uint16](int(ln) + 1)
          discard winDragQueryFileW(hDrop, i, addr buf[0], ln + 1)
          paths.add(utf16LeToUtf8(buf))
      winDragFinish(hDrop)
      if paths.len > 0: wpRef.pendingDrops.add(DropFileEvent(paths: paths, mouseX: wpRef.lastMouseX, mouseY: wpRef.lastMouseY))
      wpRef.redrawn = true; return 0
    else:
      return winDefWindowProcW(hwnd, msg, wp, lp)

  proc setupWglCoreContext(hdc: HDC): HGLRC =
    var pfd = PIXELFORMATDESCRIPTOR(
      nSize: uint16(sizeof(PIXELFORMATDESCRIPTOR)), nVersion: 1'u16,
      dwFlags: PfdDrawToWindow or PfdSupportOpengl or PfdDoublebuffer,
      cColorBits: 32'u8, cAlphaBits: 8'u8, cDepthBits: 16'u8
    )
    let fmt = winChoosePixelFormat(hdc, addr pfd)
    if fmt == 0 or winSetPixelFormat(hdc, fmt, addr pfd) == 0:
      raise newException(IOError, "Win32 SetPixelFormat failed.")
    let tmpCtx = wglCreateContext(hdc)
    if tmpCtx == nil or wglMakeCurrent(hdc, tmpCtx) == 0:
      raise newException(IOError, "Win32 initial wglCreateContext failed.")
    let createArb = cast[WglCreateContextAttribsArbProc](wglGetProcAddress("wglCreateContextAttribsARB".cstring))
    if createArb != nil:
      var attrs = [WglContextMajorArb, 3, WglContextMinorArb, 3, WglContextProfileMaskArb, WglContextCoreProfileBitArb, 0.cint]
      let coreCtx = createArb(hdc, nil, addr attrs[0])
      if coreCtx != nil:
        discard wglMakeCurrent(hdc, coreCtx)
        discard wglDeleteContext(tmpCtx)
        let swapExt = cast[WglSwapIntervalExtProc](wglGetProcAddress("wglSwapIntervalEXT".cstring))
        if swapExt != nil: discard swapExt(1.cint)
        return coreCtx
    tmpCtx

  proc initWin32Platform*(title: string; width, height, minW, minH: int32; hidden = false): Win32Platform =
    enablePerMonitorDpi()
    let inst = winGetModuleHandleW(nil)
    var clsName = utf8ToUtf16Le("AppManagerWin32Class")
    var wndTitle = utf8ToUtf16Le(title)
    var wc = WNDCLASSEXW(
      cbSize: uint32(sizeof(WNDCLASSEXW)), style: 0x0023'u32, lpfnWndProc: win32WndProc,
      hInstance: inst, hCursor: winLoadCursorW(nil, cast[pointer](32512)), lpszClassName: addr clsName[0]
    )
    discard winRegisterClassExW(addr wc)
    let p = Win32Platform(winW: width, winH: height, minW: minW, minH: minH, dpiScale: 1.0'f32,
                          lastNs: int64(epochTime() * 1e9))
    var rc = WINRECT(left: 0, top: 0, right: width, bottom: height)
    discard winAdjustWindowRect(addr rc, WsOverlappedWindow, 0)
    let hwnd = winCreateWindowExW(0'u32, addr clsName[0], addr wndTitle[0], WsOverlappedWindow,
      100, 100, rc.right - rc.left, rc.bottom - rc.top, nil, nil, inst, nil)
    if hwnd == nil: raise newException(IOError, "Win32 CreateWindowExW failed.")
    p.hwnd = hwnd
    p.dpiScale = detectWinDpi(hwnd)
    if p.dpiScale > 1.01'f32:
      var sRc = WINRECT(left: 0, top: 0, right: int32(round(float32(width) * p.dpiScale)),
                        bottom: int32(round(float32(height) * p.dpiScale)))
      discard winAdjustWindowRect(addr sRc, WsOverlappedWindow, 0)
      discard winSetWindowPos(hwnd, nil, 0, 0, sRc.right - sRc.left, sRc.bottom - sRc.top, 0x0016'u32)
    discard winSetWindowLongPtr(hwnd, -21, cast[int64](p))
    winDragAcceptFiles(hwnd, 1)
    p.hdc = winGetDc(hwnd)
    p.hglrc = setupWglCoreContext(p.hdc)
    p.curArrow = winLoadCursorW(nil, cast[pointer](32512))
    p.curHand = winLoadCursorW(nil, cast[pointer](32649))
    p.curIbeam = winLoadCursorW(nil, cast[pointer](32513))
    if not hidden: discard winShowWindow(hwnd, 5)
    gWinClipHwnd = hwnd
    result = p

  proc getSizes*(p: Win32Platform): tuple[logicalW, logicalH, drawableW, drawableH: int32] =
    var r: WINRECT
    discard winGetClientRect(p.hwnd, addr r)
    let pw = max(1'i32, r.right - r.left); let ph = max(1'i32, r.bottom - r.top)
    let s = max(1.0'f32, p.dpiScale)
    (max(1'i32, int32(round(float32(pw) / s))), max(1'i32, int32(round(float32(ph) / s))), pw, ph)

  proc swapBuffers*(p: Win32Platform) = discard winSwapBuffers(p.hdc)
  proc setWindowTitle*(p: Win32Platform; title: string) =
    var t = utf8ToUtf16Le(title); discard winSetWindowTextW(p.hwnd, addr t[0])

  proc makeWin32ClipboardOps*(p: Win32Platform): ClipboardOps =
    gWinClipHwnd = p.hwnd
    ClipboardOps(
      getText: proc (): string {.gcsafe, raises: [].} =
        {.cast(gcsafe).}:
          if winOpenClipboard(gWinClipHwnd) == 0: return ""
          let h = winGetClipboardData(CfUnicodeText)
          if h != nil:
            let pMem = winGlobalLock(h)
            if pMem != nil:
              let uPtr = cast[ptr UncheckedArray[uint16]](pMem)
              var units: seq[uint16] = @[]
              var idx = 0
              while idx < 1048576 and uPtr[idx] != 0'u16: units.add(uPtr[idx]); inc idx
              result = utf16LeToUtf8(units)
              discard winGlobalUnlock(h)
          discard winCloseClipboard(),
      setText: proc (t: string) {.gcsafe, raises: [].} =
        {.cast(gcsafe).}:
          if winOpenClipboard(gWinClipHwnd) == 0: return
          discard winEmptyClipboard()
          let units = utf8ToUtf16Le(t)
          let hMem = winGlobalAlloc(GmemMoveable, csize_t(units.len * 2))
          if hMem != nil:
            let dst = winGlobalLock(hMem)
            if dst != nil: copyMem(dst, unsafeAddr units[0], units.len * 2); discard winGlobalUnlock(hMem)
            discard winSetClipboardData(CfUnicodeText, hMem)
          discard winCloseClipboard()
    )

  proc pollEvents*(p: Win32Platform; timeoutMs: int32; input: var UiInputState;
                   keyEv: var TextInputEvent; dt: var float32; hadInput: var bool): bool =
    input.mouseJustPressed = false; input.mouseJustReleased = false; input.wheelDeltaY = 0.0'f32
    keyEv = TextInputEvent(); p.redrawn = false
    var msg: MSG
    if p.keyQueue.len == 0 and winPeekMessageW(addr msg, nil, 0, 0, 0) == 0:
      discard winMsgWait(0, nil, 0, uint32(max(0'i32, timeoutMs)), 0x04FF'u32)
    while winPeekMessageW(addr msg, nil, 0, 0, 1) != 0:
      if msg.message == WmQuit: p.closed = true
      discard winTranslateMsg(addr msg); discard winDispatchMsgW(addr msg)
    input.mouseX = p.lastMouseX; input.mouseY = p.lastMouseY; input.mouseDown = p.mouseDown
    input.mouseJustPressed = p.pendPress; input.mouseJustReleased = p.pendRelease
    input.wheelDeltaY = p.pendWheel; p.pendPress = false; p.pendRelease = false; p.pendWheel = 0.0'f32
    if p.keyQueue.len > 0: keyEv = p.keyQueue[0]; p.keyQueue.delete(0); p.redrawn = true
    hadInput = p.redrawn or input.mouseJustPressed or input.mouseJustReleased
    let nowNs = int64(epochTime() * 1e9)
    dt = clamp(float32(nowNs - p.lastNs) / 1.0e9'f32, 0.0'f32, 0.1'f32); p.lastNs = nowNs
    result = not p.closed

  proc syncCursor*(p: Win32Platform; hoveredId: string; nodes: openArray[InteractiveNode]) =
    var want = ckDefault
    for n in nodes: (if n.id == hoveredId: want = n.cursor; break)
    if want != p.curKind:
      p.curKind = want
      case want
      of ckDefault: discard winSetCursor(p.curArrow)
      of ckPointer: discard winSetCursor(p.curHand)
      of ckText: discard winSetCursor(p.curIbeam)

  proc popF12Pressed*(p: Win32Platform): bool = (result = p.f12Pressed; p.f12Pressed = false)
  proc popDroppedFiles*(p: Win32Platform): seq[DropFileEvent] = (result = p.pendingDrops; p.pendingDrops.setLen(0))
  proc destroy*(p: Win32Platform) =
    if p == nil or p.hwnd == nil: return
    if gWinClipHwnd == p.hwnd: gWinClipHwnd = nil
    discard wglMakeCurrent(nil, nil)
    if p.hglrc != nil: discard wglDeleteContext(p.hglrc)
    if p.hdc != nil: discard winReleaseDc(p.hwnd, p.hdc)
    discard winDestroyWindow(p.hwnd); p.hwnd = nil

  proc describeWin32Backend*(): string =
    "Win32 Pure-Nim Backend (user32 + gdi32 + opengl32 + shell32 DragAcceptFiles, 0 external DLLs)"
else:
  proc describeWin32Backend*(): string =
    "Win32 Pure-Nim Backend target (user32 + gdi32 + opengl32 + shell32 DragAcceptFiles, active when compiled for Windows)"
