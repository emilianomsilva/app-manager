## Native Zero-SDL2 Secondary Detached Window Manager for Split-Docking (Phase 12).
## Shares XDisplay, GLX Context, and GPU Glyph Atlas with the primary X11Platform window cleanly.

import std/math
import contracts/[events, nodes, style]
import ./[platform_x11, x11_gl_abi]

type
  DetachedX11Window* = ref object
    parent*: X11Platform
    win*: XWindow
    winW*, winH*: int32
    closedByUser*: bool
    curCursor: CursorKind

proc openDetachedWindow*(p: X11Platform; title: string; width, height: int32): DetachedX11Window =
  if p == nil or p.dpy == nil or p.visualPtr == nil:
    raise newException(IOError, "Primary X11Platform not initialized.")
  let s = max(1.0'f32, p.dpiScale)
  let pw = max(220'i32, int32(round(float32(width) * s)))
  let ph = max(180'i32, int32(round(float32(height) * s)))
  let root = xRootWindow(p.dpy, xDefaultScreen(p.dpy))
  var swa = XSetWindowAttributes(
    colormap: p.cmap, borderPixel: 0'u64, backgroundPixel: 0x090e1a'u64,
    eventMask: ExposureMask or KeyPressMask or StructureNotifyMask or PointerMotionMask or ButtonPressMask or ButtonReleaseMask
  )
  let w = xCreateWindow(p.dpy, root, 60, 60, cuint(pw), cuint(ph), 0, p.viDepth, InputOutput,
                        p.visualPtr, CwBorderPixel or CwBackPixel or CwColormap or CwEventMask, addr swa)
  if w == 0'u64:
    raise newException(IOError, "Failed to create detached X11 window.")
  discard xStoreName(p.dpy, w, title.cstring)
  var hints = XSizeHints(flags: 1'i64 shl 4,
                         minWidth: cint(round(220.0'f32 * s)),
                         minHeight: cint(round(180.0'f32 * s)))
  xSetWmNormalHints(p.dpy, w, addr hints)
  var wmProtos = [p.atomWmDelete]
  discard xSetWmProtocols(p.dpy, w, addr wmProtos[0], 1)
  discard xMapWindow(p.dpy, w)
  discard xFlush(p.dpy)
  p.auxWin = w; p.auxW = pw; p.auxH = ph; p.auxDirty = true; p.auxClosed = false
  p.auxMouseX = 0.0'f32; p.auxMouseY = 0.0'f32; p.auxWheelDeltaY = 0.0'f32
  p.auxMouseDown = false; p.auxMouseJustPressed = false; p.auxMouseJustReleased = false
  result = DetachedX11Window(parent: p, win: w, winW: pw, winH: ph, closedByUser: false, curCursor: ckDefault)

proc getDetachedSizes*(dw: DetachedX11Window): tuple[logicalW, logicalH, drawableW, drawableH: int32] =
  let s = max(1.0'f32, dw.parent.dpiScale)
  result = (logicalW: max(1'i32, int32(round(float32(dw.winW) / s))),
            logicalH: max(1'i32, int32(round(float32(dw.winH) / s))),
            drawableW: dw.winW, drawableH: dw.winH)

proc makeCurrentDetached*(dw: DetachedX11Window): bool =
  if dw == nil or dw.parent == nil or dw.parent.dpy == nil or dw.win == 0'u64: return false
  glXMakeCurrent(dw.parent.dpy, dw.win, dw.parent.glxCtx) != 0

proc makeCurrentPrimary*(dw: DetachedX11Window): bool =
  if dw == nil or dw.parent == nil or dw.parent.dpy == nil: return false
  glXMakeCurrent(dw.parent.dpy, dw.parent.win, dw.parent.glxCtx) != 0

proc swapDetachedBuffers*(dw: DetachedX11Window) =
  glXSwapBuffers(dw.parent.dpy, dw.win)

proc syncDetachedCursor*(dw: DetachedX11Window; hoveredId: string; nodes: openArray[InteractiveNode]) =
  if dw == nil or dw.parent == nil or dw.parent.dpy == nil or dw.win == 0'u64: return
  var want = ckDefault
  if hoveredId.len > 0:
    for i in 0 .. nodes.high:
      if nodes[i].id == hoveredId: want = nodes[i].cursor; break
  if want != dw.curCursor:
    dw.curCursor = want
    case want
    of ckDefault: discard xDefineCursor(dw.parent.dpy, dw.win, dw.parent.curArrow)
    of ckPointer: discard xDefineCursor(dw.parent.dpy, dw.win, dw.parent.curHand)
    of ckText: discard xDefineCursor(dw.parent.dpy, dw.win, dw.parent.curIbeam)

proc pumpDetachedEvents*(dw: DetachedX11Window): bool =
  ## Syncs resize/expose/close state forwarded from X11Platform's single event queue.
  if dw == nil or dw.parent == nil or dw.win == 0'u64:
    return false
  if dw.parent.auxClosed:
    dw.closedByUser = true
    dw.parent.auxClosed = false
    result = true
  if dw.parent.auxW > 0 and dw.parent.auxH > 0 and
     (dw.parent.auxW != dw.winW or dw.parent.auxH != dw.winH):
    dw.winW = dw.parent.auxW
    dw.winH = dw.parent.auxH
    result = true
  if dw.parent.auxDirty:
    dw.parent.auxDirty = false
    result = true

proc pumpDetachedInput*(dw: DetachedX11Window; auxInp: var UiInputState): bool =
  ## Pulls auxiliary window pointer & click transitions cleanly for secondary Window interaction.
  result = dw.pumpDetachedEvents()
  if dw == nil or dw.parent == nil or dw.win == 0'u64: return false
  let p = dw.parent
  auxInp.mouseX = p.auxMouseX
  auxInp.mouseY = p.auxMouseY
  auxInp.wheelDeltaY = p.auxWheelDeltaY
  auxInp.mouseDown = p.auxMouseDown
  auxInp.mouseJustPressed = p.auxMouseJustPressed
  auxInp.mouseJustReleased = p.auxMouseJustReleased
  p.auxWheelDeltaY = 0.0'f32
  p.auxMouseJustPressed = false
  p.auxMouseJustReleased = false

proc closeDetachedWindow*(dw: DetachedX11Window) =
  if dw == nil or dw.parent == nil or dw.parent.dpy == nil or dw.win == 0'u64:
    return
  discard glXMakeCurrent(dw.parent.dpy, dw.parent.win, dw.parent.glxCtx)
  discard xDestroyWindow(dw.parent.dpy, dw.win)
  discard xFlush(dw.parent.dpy)
  dw.parent.auxWin = 0'u64; dw.parent.auxDirty = false; dw.parent.auxClosed = false
  dw.parent.auxMouseX = 0.0'f32; dw.parent.auxMouseY = 0.0'f32; dw.parent.auxWheelDeltaY = 0.0'f32
  dw.parent.auxMouseDown = false; dw.parent.auxMouseJustPressed = false; dw.parent.auxMouseJustReleased = false
  dw.win = 0'u64
