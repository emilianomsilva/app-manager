## Pure responsive @media viewport breakpoint evaluator (IR v2.0.0 Phase 10).
## Specification: docs/09_WEBVIEW_PARITY_VISION.md Phase 10 & spec/ir_schema_v2.json.

import contracts/[layout_types, nodes]

func matchesBreakpoint*(bp: BreakpointOverride; winW, winH: float32): bool {.inline.} =
  if bp.minWidth > 0.0'f32 and winW < bp.minWidth: return false
  if bp.maxWidth > 0.0'f32 and winW > bp.maxWidth: return false
  if bp.minHeight > 0.0'f32 and winH < bp.minHeight: return false
  if bp.maxHeight > 0.0'f32 and winH > bp.maxHeight: return false
  result = true

proc applyBreakpoints*(screen: var ScreenIR; winW, winH: float32) =
  ## Re-evaluates responsive @media overrides deterministically without mutating manual toggles.
  for i in 0 .. screen.nodes.high:
    if screen.nodes[i].breakpoints.len == 0:
      continue
    screen.nodes[i].layout = screen.nodes[i].baseLayout
    screen.nodes[i].flexItem = screen.nodes[i].baseFlexItem
    if screen.nodes[i].bpHidNode:
      screen.nodes[i].visible = screen.nodes[i].baseVisible
      screen.nodes[i].bpHidNode = false

    for bp in screen.nodes[i].breakpoints:
      if not matchesBreakpoint(bp, winW, winH):
        continue
      if bp.hasVisible:
        if not bp.visible and screen.nodes[i].visible:
          screen.nodes[i].baseVisible = true
          screen.nodes[i].visible = false
          screen.nodes[i].bpHidNode = true
        elif bp.visible and not screen.nodes[i].visible:
          screen.nodes[i].baseVisible = false
          screen.nodes[i].visible = true
          screen.nodes[i].bpHidNode = true
        else:
          screen.nodes[i].visible = bp.visible
      if bp.hasFlexDir: screen.nodes[i].layout.flexDirection = bp.flexDirection
      if bp.hasFlexWrap: screen.nodes[i].layout.flexWrap = bp.flexWrap
      if bp.hasRowGap: screen.nodes[i].layout.rowGap = bp.rowGap
      if bp.hasColumnGap: screen.nodes[i].layout.columnGap = bp.columnGap
      if bp.hasBasis: screen.nodes[i].flexItem.basis = bp.basis
      if bp.hasGrow: screen.nodes[i].flexItem.grow = bp.grow
      if bp.hasGridCols: screen.nodes[i].layout.gridCols = bp.gridCols
