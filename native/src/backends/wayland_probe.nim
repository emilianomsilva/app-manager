## Wayland availability probe (extracted from platform_wayland.nim, Phase 19.1).
## Layer 3 (backends): imports wayland_abi types + std/[dynlib, os] ONLY.

import std/[dynlib, os]
import ./wayland_abi

type
  WaylandProbe* = object
    available*: bool
    compositorSocket*: string
    hasWaylandClient*, hasWaylandEgl*, hasEgl*, hasXkb*: bool

proc probeWaylandSupport*(): WaylandProbe =
  let sock = getEnv("WAYLAND_DISPLAY")
  var p = WaylandProbe(compositorSocket: sock)
  let hWl = loadLib("libwayland-client.so.0")
  if hWl != nil:
    p.hasWaylandClient = true
    let conn = cast[WlDisplayConnectProc](hWl.symAddr("wl_display_connect"))
    let disc = cast[WlDisplayDisconnectProc](hWl.symAddr("wl_display_disconnect"))
    let getFd = cast[WlDisplayGetFdProc](hWl.symAddr("wl_display_get_fd"))
    if conn != nil and disc != nil and sock.len > 0:
      let d = conn(sock.cstring)
      if d != nil: p.available = getFd == nil or getFd(d) >= 0; disc(d)
    unloadLib(hWl)
  for pair in [("libwayland-egl.so.1", 0), ("libEGL.so.1", 1), ("libxkbcommon.so.0", 2)]:
    let h = loadLib(pair[0])
    if h != nil:
      if pair[1] == 0: p.hasWaylandEgl = true elif pair[1] == 1: p.hasEgl = true else: p.hasXkb = true
      unloadLib(h)
  result = p
