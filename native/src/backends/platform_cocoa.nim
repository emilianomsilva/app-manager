## Pure-Nim Clean-Room macOS Cocoa / AppKit + OpenGL 3.2+ Core OS Window (ZERO SDL2).
## Layer 3 (backends): imports contracts/*, cocoa_abi, and std/* ONLY.

when defined(macosx):
  import std/[dynlib, math, times]
  import contracts/[events, i18n_types, nodes, os_types, style]
  import ./cocoa_abi

  type
    CocoaPlatform* = ref object
      nsApp, nsWin, nsView, glCtx, nsDefaultMode: ObcId
      dpiScale*: float32
      closed*, f12Pressed*, mouseDown*: bool
      lastNs: int64
      curKind: CursorKind
      keyQueue*: seq[TextInputEvent]

  var gCocoaGetProc {.threadvar.}: pointer

  proc cocoaGlGetProc*(name: cstring): pointer {.cdecl.} =
    let hGl = loadLib(NsGlFw)
    if hGl != nil:
      let sym = hGl.symAddr(name)
      unloadLib(hGl)
      return sym
    discard gCocoaGetProc
    nil

  proc nsString(s: string): ObcId =
    objcMsg1Ptr(objcGetClass("NSString".cstring), selRegisterName("stringWithUTF8String:".cstring), s.cstring)

  proc initCocoaPlatform*(title: string; width, height, minW, minH: int32; hidden = false): CocoaPlatform =
    discard loadLib(CocoaFw); discard loadLib(NsGlFw)
    let app = objcMsg0(objcGetClass("NSApplication".cstring), selRegisterName("sharedApplication".cstring))
    discard objcMsg1U64(app, selRegisterName("setActivationPolicy:".cstring), 0'u64)
    let rect = NSRect(origin: NSPoint(x: 100.0, y: 100.0), size: NSSize(w: float64(width), h: float64(height)))
    let winAlloc = objcMsg0(objcGetClass("NSWindow".cstring), selRegisterName("alloc".cstring))
    let win = objcMsgWinInit(winAlloc, selRegisterName("initWithContentRect:styleMask:backing:defer:".cstring),
                             rect, NsWindowMask, 2'u64, 0'u8)
    discard objcMsg1Ptr(win, selRegisterName("setTitle:".cstring), nsString(title))
    discard objcMsgSize(win, selRegisterName("setMinSize:".cstring), NSSize(w: float64(minW), h: float64(minH)))
    let view = objcMsg0(win, selRegisterName("contentView".cstring))
    discard objcMsg1U64(view, selRegisterName("setWantsBestResolutionOpenGLSurface:".cstring), 1'u64)
    var pAttrs = [99'u32, 0x3200'u32, 73'u32, 12'u32, 8'u32, 8'u32, 11'u32, 8'u32, 5'u32, 0'u32] # Core 3.2+, DoubleBuffer, RGBA
    let pfAlloc = objcMsg0(objcGetClass("NSOpenGLPixelFormat".cstring), selRegisterName("alloc".cstring))
    let pf = objcMsg1Ptr(pfAlloc, selRegisterName("initWithAttributes:".cstring), addr pAttrs[0])
    let ctxAlloc = objcMsg0(objcGetClass("NSOpenGLContext".cstring), selRegisterName("alloc".cstring))
    let glCtx = objcMsg2Ptr(ctxAlloc, selRegisterName("initWithFormat:shareContext:".cstring), pf, nil)
    discard objcMsg1Ptr(glCtx, selRegisterName("setView:".cstring), view)
    discard objcMsg0(glCtx, selRegisterName("makeCurrentContext".cstring))
    if not hidden:
      discard objcMsg1Ptr(win, selRegisterName("makeKeyAndOrderFront:".cstring), nil)
      discard objcMsg1U64(app, selRegisterName("activateIgnoringOtherApps:".cstring), 1'u64)
    let sc = clamp(float32(objcMsgGetF64(win, selRegisterName("backingScaleFactor".cstring))), 1.0'f32, 4.0'f32)
    result = CocoaPlatform(
      nsApp: app, nsWin: win, nsView: view, glCtx: glCtx, nsDefaultMode: nsString("kCFRunLoopDefaultMode"),
      dpiScale: sc, lastNs: int64(epochTime() * 1e9)
    )

  proc getSizes*(p: CocoaPlatform): tuple[logicalW, logicalH, drawableW, drawableH: int32] =
    p.dpiScale = clamp(float32(objcMsgGetF64(p.nsWin, selRegisterName("backingScaleFactor".cstring))), 1.0'f32, 4.0'f32)
    discard objcMsg0(p.glCtx, selRegisterName("update".cstring))
    let bounds = objcMsgGetRect(p.nsView, selRegisterName("bounds".cstring))
    let lw = max(1'i32, int32(round(bounds.size.w))); let lh = max(1'i32, int32(round(bounds.size.h)))
    let s = max(1.0'f32, p.dpiScale)
    (lw, lh, max(1'i32, int32(round(float32(lw) * s))), max(1'i32, int32(round(float32(lh) * s))))

  proc swapBuffers*(p: CocoaPlatform) = discard objcMsg0(p.glCtx, selRegisterName("flushBuffer".cstring))
  proc setWindowTitle*(p: CocoaPlatform; title: string) =
    discard objcMsg1Ptr(p.nsWin, selRegisterName("setTitle:".cstring), nsString(title))
  proc popF12Pressed*(p: CocoaPlatform): bool = (result = p.f12Pressed; p.f12Pressed = false)

  proc makeCocoaClipboardOps*(p: CocoaPlatform): ClipboardOps =
    discard p
    ClipboardOps(
      getText: proc (): string {.gcsafe, raises: [].} =
        let pb = objcMsg0(objcGetClass("NSPasteboard".cstring), selRegisterName("generalPasteboard".cstring))
        let ns = objcMsg1Ptr(pb, selRegisterName("stringForType:".cstring), nsString("public.utf8-plain-text"))
        if ns == nil: return ""
        let c = objcMsgGetCstr(ns, selRegisterName("UTF8String".cstring))
        if c != nil: $c else: "",
      setText: proc (t: string) {.gcsafe, raises: [].} =
        let pb = objcMsg0(objcGetClass("NSPasteboard".cstring), selRegisterName("generalPasteboard".cstring))
        discard objcMsg0(pb, selRegisterName("clearContents".cstring))
        discard objcMsg2U64(pb, selRegisterName("setString:forType:".cstring),
                            cast[uint64](nsString(t)), cast[uint64](nsString("public.utf8-plain-text")))
    )

  proc pollEvents*(p: CocoaPlatform; timeoutMs: int32; input: var UiInputState;
                   keyEv: var TextInputEvent; dt: var float32; hadInput: var bool): bool =
    input.mouseJustPressed = false; input.mouseJustReleased = false; input.wheelDeltaY = 0.0'f32
    keyEv = TextInputEvent(); hadInput = false
    let pool = objcMsg0(objcMsg0(objcGetClass("NSAutoreleasePool".cstring), selRegisterName("alloc".cstring)), selRegisterName("init".cstring))
    var until = objcMsg1F64(objcGetClass("NSDate".cstring), selRegisterName("dateWithTimeIntervalSinceNow:".cstring),
                            float64(max(0'i32, timeoutMs)) / 1000.0)
    while true:
      let ev = objcMsgNextEvent(p.nsApp, selRegisterName("nextEventMatchingMask:untilDate:inMode:dequeue:".cstring),
                                0xFFFFFFFFFFFFFFFF'u64, until, p.nsDefaultMode, 1'u8)
      until = nil
      if ev == nil: break
      hadInput = true
      let et = objcMsgGetU64(ev, selRegisterName("type".cstring))
      let loc = objcMsgGetPt(ev, selRegisterName("locationInWindow".cstring))
      let bounds = objcMsgGetRect(p.nsView, selRegisterName("bounds".cstring))
      input.mouseX = float32(loc.x); input.mouseY = float32(bounds.size.h - loc.y)
      if et == 1'u64: input.mouseDown = true; input.mouseJustPressed = true
      elif et == 2'u64: input.mouseDown = false; input.mouseJustReleased = true
      elif et == 22'u64:
        let rawDy = float32(objcMsgGetF64(ev, selRegisterName("scrollingDeltaY".cstring)))
        let precise = objcMsgGetU8(ev, selRegisterName("hasPreciseScrollingDeltas".cstring)) != 0'u8
        input.wheelDeltaY += (if precise: rawDy / 12.0'f32 else: rawDy)
      elif et == 10'u64: # KeyDown
        let mods = objcMsgGetU64(ev, selRegisterName("modifierFlags".cstring))
        let vk = objcMsgGetU16(ev, selRegisterName("keyCode".cstring))
        if vk == 0x6F'u16: p.f12Pressed = true
        else:
          let cmd = (mods and (1'u64 shl 20)) != 0'u64; let sh = (mods and (1'u64 shl 17)) != 0'u64
          var k = TextInputEvent(shiftDown: sh, ctrlDown: cmd, keyAction: mapMacKeyCode(vk, cmd, sh))
          if k.keyAction == kaNone and not cmd:
            let chObj = objcMsg0(ev, selRegisterName("characters".cstring))
            if chObj != nil:
              let cs = objcMsgGetCstr(chObj, selRegisterName("UTF8String".cstring))
              if cs != nil: k.textInput = $cs
          p.keyQueue.add(k)
      discard objcMsg1Ptr(p.nsApp, selRegisterName("sendEvent:".cstring), ev)
    if p.keyQueue.len > 0: keyEv = p.keyQueue[0]; p.keyQueue.delete(0); hadInput = true
    if objcMsgGetU8(p.nsWin, selRegisterName("isVisible".cstring)) == 0'u8 and
       objcMsgGetU8(p.nsWin, selRegisterName("isMiniaturized".cstring)) == 0'u8: p.closed = true
    discard objcMsg0(pool, selRegisterName("drain".cstring))
    let nowNs = int64(epochTime() * 1e9)
    dt = clamp(float32(nowNs - p.lastNs) / 1.0e9'f32, 0.0'f32, 0.1'f32); p.lastNs = nowNs
    result = not p.closed

  proc syncCursor*(p: CocoaPlatform; hoveredId: string; nodes: openArray[InteractiveNode]) =
    var want = ckDefault
    for n in nodes: (if n.id == hoveredId: want = n.cursor; break)
    if want != p.curKind:
      p.curKind = want
      let cls = objcGetClass("NSCursor".cstring)
      let sel = case want
                of ckDefault: "arrowCursor"
                of ckPointer: "pointingHandCursor"
                of ckText: "IBeamCursor"
      discard objcMsg0(objcMsg0(cls, selRegisterName(sel.cstring)), selRegisterName("set".cstring))

  proc destroy*(p: CocoaPlatform) =
    if p == nil or p.nsWin == nil: return
    discard objcMsg0(objcGetClass("NSOpenGLContext".cstring), selRegisterName("clearCurrentContext".cstring))
    discard objcMsg0(p.nsWin, selRegisterName("close".cstring))
    p.nsWin = nil

  proc describeCocoaBackend*(): string =
    let hasApp = objcGetClass("NSApplication".cstring) != nil
    "macOS Cocoa Pure-Nim Backend (NSApplication=" & $hasApp & ", NSOpenGLContext Core, NSPasteboard)"
else:
  proc describeCocoaBackend*(): string =
    "macOS Cocoa Pure-Nim Backend target (libobjc + AppKit NSWindow/NSOpenGL/NSPasteboard, active when compiled for macOS)"
