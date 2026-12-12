## 2-resolution linear anchor inference and clean-fraction snapping.
## Specification: docs/04_PURE_NIM_CDP_EXTRACTOR_SPEC.md Section 5.

import contracts/geometry

const
  SnapTargets = [
    0.0'f32,
    0.25'f32,
    0.333333'f32,
    0.5'f32,
    0.666667'f32,
    0.75'f32,
    1.0'f32
  ]
  SnapTolerance = 0.002'f32

func snapAnchorCoeff*(raw: float32): float32 =
  ## Snaps sub-pixel browser rounding noise within 0.002 to clean CSS fractions.
  for t in SnapTargets:
    if abs(raw - t) <= SnapTolerance:
      return t
  result = raw

func inferAnchor*(r1, r2: Rect; refW1, refH1, refW2, refH2: float32;
                  minW = 0.0'f32; minH = 0.0'f32): AnchorSpec =
  ## Computes linear resize coefficients (ax, ay, aw, ah) from two viewports.
  let dW = refW2 - refW1
  let dH = refH2 - refH1
  if dW == 0.0'f32 or dH == 0.0'f32:
    raise newException(ValueError, "Reference viewport widths and heights must differ for anchor inference.")
  result = AnchorSpec(
    ax: snapAnchorCoeff((r2.x - r1.x) / dW),
    ay: snapAnchorCoeff((r2.y - r1.y) / dH),
    aw: snapAnchorCoeff((r2.w - r1.w) / dW),
    ah: snapAnchorCoeff((r2.h - r1.h) / dH),
    minW: minW,
    minH: minH
  )
