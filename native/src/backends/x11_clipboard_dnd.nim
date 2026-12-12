## Stateless X11 Clipboard & Xdnd wire helpers (Layer 3 backends).
## Isolates selection negotiation from platform_x11.nim to keep modules crisp and < 300 lines.

import std/[posix, times]
import ./x11_gl_abi

proc readWindowStringProp*(dpy: XDisplay; win: XWindow; prop: XAtom): string =
  if dpy == nil or win == 0'u64 or prop == 0'u64: return ""
  var actType: XAtom = 0'u64; var actFmt: cint = 0
  var nItems, bytesAfter: uint64 = 0'u64; var propPtr: pointer = nil
  if xGetWindowProperty(dpy, win, prop, 0, 1024 * 64, 1, AnyPropertyType,
                        addr actType, addr actFmt, addr nItems, addr bytesAfter, addr propPtr) == 0 and propPtr != nil:
    if nItems > 0'u64:
      result = newString(int(nItems))
      copyMem(addr result[0], propPtr, int(nItems))
    discard xFree(propPtr)

proc requestClipboardTarget*(dpy: XDisplay; win: XWindow;
                             atomClip, targetAtom, atomSelProp: XAtom): tuple[ok: bool, text: string] =
  discard xConvertSelection(dpy, atomClip, targetAtom, atomSelProp, win, 0'u64)
  discard xFlush(dpy)
  let deadline = epochTime() + 0.08
  var ev: XEventRaw
  while epochTime() < deadline:
    if xCheckTypedWindowEvent(dpy, win, SelectionNotifyEv, addr ev) != 0:
      if ev.selNotify.selection == atomClip:
        if ev.selNotify.property != 0'u64:
          return (true, readWindowStringProp(dpy, win, ev.selNotify.property))
        return (false, "")
      discard xPutBackEvent(dpy, addr ev)
    var pfd = TPollfd(fd: xConnectionNumber(dpy), events: POLLIN)
    discard poll(addr pfd, 1, 5)
  result = (false, "")

proc handleX11SelectionRequest*(dpy: XDisplay; atomClip, atomTargets, atomUtf8: XAtom;
                                ownedText: string; req: XSelectionRequestEv) =
  let targetProp = if req.property != 0'u64: req.property else: req.target
  var resp: XEventRaw
  resp.selNotify = XSelectionNotifyEv(
    evType: SelectionNotifyEv, display: req.display, requestor: req.requestor,
    selection: req.selection, target: req.target, property: 0'u64, time: req.time
  )
  if req.selection == atomClip:
    if req.target == atomTargets:
      var tgts = [atomTargets, atomUtf8, XaString]
      let atomAtom = xInternAtom(dpy, "ATOM".cstring, 0)
      discard xChangeProperty(dpy, req.requestor, targetProp, atomAtom, 32, PropModeReplace, addr tgts[0], 3)
      resp.selNotify.property = targetProp
    elif req.target == atomUtf8 or req.target == XaString:
      var txt = ownedText
      let pData = if txt.len > 0: addr txt[0] else: nil
      discard xChangeProperty(dpy, req.requestor, targetProp, req.target, 8, PropModeReplace, pData, cint(txt.len))
      resp.selNotify.property = targetProp
  discard xSendEvent(dpy, req.requestor, 0, 0, addr resp); discard xFlush(dpy)

proc sendXdndStatusMsg*(dpy: XDisplay; win, targetWin: XWindow;
                        atomStatus, atomCopy: XAtom; accept: bool) =
  var msg: XEventRaw
  msg.client = XClientMessageEv(
    evType: ClientMessageEv, display: dpy, window: targetWin, messageType: atomStatus, format: 32,
    dataL: [int64(win), if accept: 1'i64 else: 0'i64, 0'i64, 0'i64, if accept: int64(atomCopy) else: 0'i64]
  )
  discard xSendEvent(dpy, targetWin, 0, 0, addr msg); discard xFlush(dpy)
