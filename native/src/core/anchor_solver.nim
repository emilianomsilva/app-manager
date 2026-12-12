## Pure O(N) runtime linear anchor solver for window resizing.
## Specification: docs/04_PURE_NIM_CDP_EXTRACTOR_SPEC.md Section 5.

import contracts/[geometry, nodes]

func evaluateAnchor*(baseRect: Rect; anchor: AnchorSpec;
                     refW1, refH1, winW, winH, minWinW, minWinH: float32): Rect =
  ## Evaluates one node's logical rectangle for window size (winW, winH).
  let effW = max(minWinW, winW)
  let effH = max(minWinH, winH)
  let dW = effW - refW1
  let dH = effH - refH1
  result = Rect(
    x: baseRect.x + anchor.ax * dW,
    y: baseRect.y + anchor.ay * dH,
    w: max(anchor.minW, baseRect.w + anchor.aw * dW),
    h: max(anchor.minH, baseRect.h + anchor.ah * dH)
  )

func resolveAnchors*(screen: var ScreenIR; winW, winH: float32; applyMirror = true) =
  ## Updates node.rect in-place across all nodes for current window dimensions.
  let effW = max(screen.minWindowW, winW)
  for i in 0 .. screen.nodes.high:
    screen.nodes[i].rect = evaluateAnchor(
      screen.nodes[i].baseRect, screen.nodes[i].anchor,
      screen.refW1, screen.refH1, winW, winH,
      screen.minWindowW, screen.minWindowH
    )
    if applyMirror and screen.mirroredRtl:
      screen.nodes[i].rect.x = effW - (screen.nodes[i].rect.x + screen.nodes[i].rect.w)
