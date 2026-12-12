## Pure-Nim macOS Cocoa / AppKit + OpenGL Core ABI & Keycode Translators (ZERO SDL2).
## Cross-platform mac keycode & Retina scaling helpers compile cleanly on Linux too.

import contracts/events

func mapMacKeyCode*(vk: uint16; cmd, shift: bool): KeyAction =
  if cmd:
    case vk
    of 0x08'u16: return kaCopy   # 'C'
    of 0x07'u16: return kaCut    # 'X'
    of 0x09'u16: return kaPaste  # 'V'
    of 0x00'u16: return kaSelectAll # 'A'
    of 0x06'u16: return if shift: kaRedo else: kaUndo # 'Z'
    of 0x10'u16: return kaRedo   # 'Y'
    else: discard
  case vk
  of 0x33'u16: kaBackspace
  of 0x75'u16: kaDelete
  of 0x7B'u16: kaLeft
  of 0x7C'u16: kaRight
  of 0x7E'u16: kaUp
  of 0x7D'u16: kaDown
  of 0x73'u16: kaHome
  of 0x77'u16: kaEnd
  of 0x24'u16, 0x4C'u16: kaEnter
  of 0x30'u16: kaTab
  of 0x35'u16: kaEscape
  else: kaNone

when defined(macosx):
  const
    ObjcLib* = "libobjc.A.dylib"
    CocoaFw* = "/System/Library/Frameworks/Cocoa.framework/Cocoa"
    NsGlFw* = "/System/Library/Frameworks/OpenGL.framework/OpenGL"
    NsWindowMask* = 15'u64 # Titled | Closable | Miniaturizable | Resizable

  type
    ObcId* = pointer
    ObcSel* = pointer
    NSPoint* {.bycopy.} = object
      x*, y*: float64
    NSSize* {.bycopy.} = object
      w*, h*: float64
    NSRect* {.bycopy.} = object
      origin*: NSPoint
      size*: NSSize

  proc selRegisterName*(name: cstring): ObcSel {.importc: "sel_registerName", dynlib: ObcLib.}
  proc objcGetClass*(name: cstring): ObcId {.importc: "objc_getClass", dynlib: ObcLib.}
  proc objcMsg0*(obj: ObcId; sel: ObcSel): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsg1Ptr*(obj: ObcId; sel: ObcSel; a: pointer): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsg2Ptr*(obj: ObcId; sel: ObcSel; a, b: pointer): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsg1U64*(obj: ObcId; sel: ObcSel; a: uint64): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsg1F64*(obj: ObcId; sel: ObcSel; a: float64): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsg2U64*(obj: ObcId; sel: ObcSel; a, b: uint64): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgSize*(obj: ObcId; sel: ObcSel; s: NSSize): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgWinInit*(obj: ObcId; sel: ObcSel; r: NSRect; mask, backing: uint64; d: uint8): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgGetF64*(obj: ObcId; sel: ObcSel): float64 {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgGetU64*(obj: ObcId; sel: ObcSel): uint64 {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgGetU16*(obj: ObcId; sel: ObcSel): uint16 {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgGetU8*(obj: ObcId; sel: ObcSel): uint8 {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgGetCstr*(obj: ObcId; sel: ObcSel): cstring {.importc: "objc_msgSend", dynlib: ObcLib.}
  when defined(amd64):
    proc objcMsgGetRect*(obj: ObcId; sel: ObcSel): NSRect {.importc: "objc_msgSend_stret", dynlib: ObcLib.}
  else:
    proc objcMsgGetRect*(obj: ObcId; sel: ObcSel): NSRect {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgGetPt*(obj: ObcId; sel: ObcSel): NSPoint {.importc: "objc_msgSend", dynlib: ObcLib.}
  proc objcMsgNextEvent*(app: ObcId; sel: ObcSel; mask: uint64; until, mode: ObcId; deq: uint8): ObcId {.importc: "objc_msgSend", dynlib: ObcLib.}
