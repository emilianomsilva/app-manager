## Pure-Nim Win32 / WGL ABI & Cross-Platform UTF-16LE Wire Helpers (ZERO SDL2).
## UTF-16LE & keycode translators compile cleanly on every OS for headless tests.

import std/unicode
import contracts/events

proc utf8ToUtf16Le*(s: string): seq[uint16] =
  ## Encodes UTF-8 string into null-terminated UTF-16LE code units (surrogate safe).
  result = newSeqOfCap[uint16](s.len + 1)
  for r in runes(s):
    let cp = uint32(r)
    if cp <= 0xFFFF'u32:
      result.add(uint16(cp))
    else:
      let adj = cp - 0x10000'u32
      result.add(uint16(0xD800'u32 + (adj shr 10)))
      result.add(uint16(0xDC00'u32 + (adj and 0x3FF'u32)))
  result.add(0'u16)

proc utf16LeToUtf8*(units: openArray[uint16]): string =
  ## Decodes UTF-16LE code units (stopping cleanly at null terminator) into UTF-8.
  result = ""
  var i = 0
  while i < units.len:
    let u = uint32(units[i])
    if u == 0'u32: break
    if u >= 0xD800'u32 and u <= 0xDBFF'u32 and i + 1 < units.len:
      let lo = uint32(units[i + 1])
      if lo >= 0xDC00'u32 and lo <= 0xDFFF'u32:
        let cp = 0x10000'u32 + (((u - 0xD800'u32) shl 10) or (lo - 0xDC00'u32))
        result.add(Rune(int32(cp)).toUTF8())
        i += 2
        continue
    if u >= 0xD800'u32 and u <= 0xDFFF'u32:
      result.add(Rune(0xFFFD'i32).toUTF8())
    else:
      result.add(Rune(int32(u)).toUTF8())
    inc i

func mapWinVkToKeyAction*(vk: uint32; ctrl, shift: bool): KeyAction =
  if ctrl:
    case vk
    of 0x43'u32: return kaCopy
    of 0x58'u32: return kaCut
    of 0x56'u32: return kaPaste
    of 0x41'u32: return kaSelectAll
    of 0x5A'u32: return if shift: kaRedo else: kaUndo
    of 0x59'u32: return kaRedo
    else: discard
  case vk
  of 0x08'u32: kaBackspace
  of 0x2E'u32: kaDelete
  of 0x25'u32: kaLeft
  of 0x27'u32: kaRight
  of 0x26'u32: kaUp
  of 0x28'u32: kaDown
  of 0x24'u32: kaHome
  of 0x23'u32: kaEnd
  of 0x0D'u32: kaEnter
  of 0x09'u32: kaTab
  of 0x1B'u32: kaEscape
  else: kaNone

when defined(windows):
  const
    User32Lib* = "user32.dll"
    Gdi32Lib* = "gdi32.dll"
    Gl32Lib* = "opengl32.dll"
    Shell32Lib* = "shell32.dll"
    Kernel32Lib* = "kernel32.dll"
    WmDestroy* = 0x0002'u32
    WmSize* = 0x0005'u32
    WmClose* = 0x0010'u32
    WmQuit* = 0x0012'u32
    WmSetCursor* = 0x0020'u32
    WmGetMinMaxInfo* = 0x0024'u32
    WmKeyDown* = 0x0100'u32
    WmChar* = 0x0102'u32
    WmMouseMove* = 0x0200'u32
    WmLButtonDown* = 0x0201'u32
    WmLButtonUp* = 0x0202'u32
    WmMouseWheel* = 0x020A'u32
    WmDropFiles* = 0x0233'u32
    WmDpiChanged* = 0x02E0'u32
    WsOverlappedWindow* = 0x00CF0000'u32
    WsVisible* = 0x10000000'u32
    CfUnicodeText* = 13'u32
    GmemMoveable* = 0x0002'u32
    PfdDrawToWindow* = 0x00000004'u32
    PfdSupportOpengl* = 0x00000020'u32
    PfdDoublebuffer* = 0x00000001'u32
    WglContextMajorArb* = 0x2091.cint
    WglContextMinorArb* = 0x2092.cint
    WglContextProfileMaskArb* = 0x9126.cint
    WglContextCoreProfileBitArb* = 1.cint

  type
    HWND* = pointer
    HDC* = pointer
    HGLRC* = pointer
    HMENU* = pointer
    HINSTANCE* = pointer
    HICON* = pointer
    HCURSOR* = pointer
    HBRUSH* = pointer
    HGLOBAL* = pointer
    ATOM* = uint16

    WNDPROC* = proc (h: HWND; m: uint32; wp: uint64; lp: int64): int64 {.stdcall.}

    WNDCLASSEXW* {.bycopy.} = object
      cbSize*: uint32
      style*: uint32
      lpfnWndProc*: WNDPROC
      cbClsExtra*, cbWndExtra*: cint
      hInstance*: HINSTANCE
      hIcon*: HICON
      hCursor*: HCURSOR
      hbrBackground*: HBRUSH
      lpszMenuName*, lpszClassName*: ptr uint16
      hIconSm*: HICON

    WINPOINT* {.bycopy.} = object
      x*, y*: int32

    WINRECT* {.bycopy.} = object
      left*, top*, right*, bottom*: int32

    MINMAXINFO* {.bycopy.} = object
      ptReserved*, ptMaxSize*, ptMaxPosition*, ptMinTrackSize*, ptMaxTrackSize*: WINPOINT

    MSG* {.bycopy.} = object
      hwnd*: HWND
      message*: uint32
      wParam*: uint64
      lParam*: int64
      time*: uint32
      pt*: WINPOINT

    PIXELFORMATDESCRIPTOR* {.bycopy.} = object
      nSize*, nVersion*: uint16
      dwFlags*: uint32
      iPixelType*, cColorBits*, cRedBits*, cRedShift*, cGreenBits*, cGreenShift*: uint8
      cBlueBits*, cBlueShift*, cAlphaBits*, cAlphaShift*, cAccumBits*: uint8
      cAccumRedBits*, cAccumGreenBits*, cAccumBlueBits*, cAccumAlphaBits*: uint8
      cDepthBits*, cStencilBits*, cAuxBuffers*, iLayerType*, bReserved*: uint8
      dwLayerMask*, dwVisibleMask*, dwDamageMask*: uint32

    WglCreateContextAttribsArbProc* = proc (hdc: HDC; share: HGLRC; attrs: ptr cint): HGLRC {.stdcall.}
    WglSwapIntervalExtProc* = proc (interval: cint): cint {.stdcall.}

  proc winGetModuleHandleW*(name: ptr uint16): HINSTANCE {.importc: "GetModuleHandleW", stdcall, dynlib: Kernel32Lib.}
  proc winGlobalAlloc*(flags: uint32; bytes: csize_t): HGLOBAL {.importc: "GlobalAlloc", stdcall, dynlib: Kernel32Lib.}
  proc winGlobalLock*(h: HGLOBAL): pointer {.importc: "GlobalLock", stdcall, dynlib: Kernel32Lib.}
  proc winGlobalUnlock*(h: HGLOBAL): cint {.importc: "GlobalUnlock", stdcall, dynlib: Kernel32Lib.}
  proc winRegisterClassExW*(wc: ptr WNDCLASSEXW): ATOM {.importc: "RegisterClassExW", stdcall, dynlib: User32Lib.}
  proc winCreateWindowExW*(exStyle: uint32; cls, title: ptr uint16; style: uint32; x, y, w, h: cint;
                           parent: HWND; menu: HMENU; inst: HINSTANCE; param: pointer): HWND {.importc: "CreateWindowExW", stdcall, dynlib: User32Lib.}
  proc winDestroyWindow*(h: HWND): cint {.importc: "DestroyWindow", stdcall, dynlib: User32Lib.}
  proc winSetWindowPos*(h, after: HWND; x, y, cx, cy: cint; flags: uint32): cint {.importc: "SetWindowPos", stdcall, dynlib: User32Lib.}
  proc winSetCapture*(h: HWND): HWND {.importc: "SetCapture", stdcall, dynlib: User32Lib.}
  proc winReleaseCapture*(): cint {.importc: "ReleaseCapture", stdcall, dynlib: User32Lib.}
  proc winShowWindow*(h: HWND; cmd: cint): cint {.importc: "ShowWindow", stdcall, dynlib: User32Lib.}
  proc winSetWindowTextW*(h: HWND; t: ptr uint16): cint {.importc: "SetWindowTextW", stdcall, dynlib: User32Lib.}
  proc winGetClientRect*(h: HWND; r: ptr WINRECT): cint {.importc: "GetClientRect", stdcall, dynlib: User32Lib.}
  proc winAdjustWindowRect*(r: ptr WINRECT; style: uint32; menu: cint): cint {.importc: "AdjustWindowRect", stdcall, dynlib: User32Lib.}
  proc winGetDc*(h: HWND): HDC {.importc: "GetDC", stdcall, dynlib: User32Lib.}
  proc winReleaseDc*(h: HWND; dc: HDC): cint {.importc: "ReleaseDC", stdcall, dynlib: User32Lib.}
  proc winDefWindowProcW*(h: HWND; m: uint32; wp: uint64; lp: int64): int64 {.importc: "DefWindowProcW", stdcall, dynlib: User32Lib.}
  proc winPeekMessageW*(msg: ptr MSG; h: HWND; minM, maxM, rem: uint32): cint {.importc: "PeekMessageW", stdcall, dynlib: User32Lib.}
  proc winMsgWait*(cnt: uint32; handles: pointer; waitAll: cint; ms, mask: uint32): uint32 {.importc: "MsgWaitForMultipleObjects", stdcall, dynlib: User32Lib.}
  proc winTranslateMsg*(msg: ptr MSG): cint {.importc: "TranslateMessage", stdcall, dynlib: User32Lib.}
  proc winDispatchMsgW*(msg: ptr MSG): int64 {.importc: "DispatchMessageW", stdcall, dynlib: User32Lib.}
  proc winGetKeyState*(vk: cint): int16 {.importc: "GetKeyState", stdcall, dynlib: User32Lib.}
  proc winLoadCursorW*(inst: HINSTANCE; name: pointer): HCURSOR {.importc: "LoadCursorW", stdcall, dynlib: User32Lib.}
  proc winSetCursor*(c: HCURSOR): HCURSOR {.importc: "SetCursor", stdcall, dynlib: User32Lib.}
  proc winSetWindowLongPtr*(h: HWND; idx: cint; val: int64): int64 {.importc: "SetWindowLongPtrW", stdcall, dynlib: User32Lib.}
  proc winGetWindowLongPtr*(h: HWND; idx: cint): int64 {.importc: "GetWindowLongPtrW", stdcall, dynlib: User32Lib.}
  proc winOpenClipboard*(h: HWND): cint {.importc: "OpenClipboard", stdcall, dynlib: User32Lib.}
  proc winCloseClipboard*(): cint {.importc: "CloseClipboard", stdcall, dynlib: User32Lib.}
  proc winEmptyClipboard*(): cint {.importc: "EmptyClipboard", stdcall, dynlib: User32Lib.}
  proc winGetClipboardData*(fmt: uint32): HGLOBAL {.importc: "GetClipboardData", stdcall, dynlib: User32Lib.}
  proc winSetClipboardData*(fmt: uint32; mem: HGLOBAL): pointer {.importc: "SetClipboardData", stdcall, dynlib: User32Lib.}
  proc winChoosePixelFormat*(dc: HDC; pfd: ptr PIXELFORMATDESCRIPTOR): cint {.importc: "ChoosePixelFormat", stdcall, dynlib: Gdi32Lib.}
  proc winSetPixelFormat*(dc: HDC; fmt: cint; pfd: ptr PIXELFORMATDESCRIPTOR): cint {.importc: "SetPixelFormat", stdcall, dynlib: Gdi32Lib.}
  proc winSwapBuffers*(dc: HDC): cint {.importc: "SwapBuffers", stdcall, dynlib: Gdi32Lib.}
  proc wglCreateContext*(dc: HDC): HGLRC {.importc: "wglCreateContext", stdcall, dynlib: Gl32Lib.}
  proc wglDeleteContext*(ctx: HGLRC): cint {.importc: "wglDeleteContext", stdcall, dynlib: Gl32Lib.}
  proc wglMakeCurrent*(dc: HDC; ctx: HGLRC): cint {.importc: "wglMakeCurrent", stdcall, dynlib: Gl32Lib.}
  proc wglGetProcAddress*(name: cstring): pointer {.importc: "wglGetProcAddress", stdcall, dynlib: Gl32Lib.}
  proc winDragAcceptFiles*(h: HWND; accept: cint) {.importc: "DragAcceptFiles", stdcall, dynlib: Shell32Lib.}
  proc winDragQueryFileW*(hDrop: pointer; idx: uint32; buf: ptr uint16; cch: uint32): uint32 {.importc: "DragQueryFileW", stdcall, dynlib: Shell32Lib.}
  proc winDragFinish*(hDrop: pointer) {.importc: "DragFinish", stdcall, dynlib: Shell32Lib.}
