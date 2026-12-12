## Pure visual styling contracts mirroring spec/ir_schema_v1.json & v2.0.0.
## Layer 1 (contracts): imports geometry only.

import ./geometry
import ./animation_types

type
  TextAlign* = enum
    taLeft
    taCenter
    taRight

  TextVAlign* = enum
    tvTop
    tvCenter

  OverflowPolicy* = enum
    opEllipsis
    opClip
    opShrinkToFit

  CursorKind* = enum
    ckDefault
    ckPointer
    ckText

  GradientKind* = enum
    gkNone
    gkLinear
    gkRadial

  BoxShadow* = object
    offsetX*: float32
    offsetY*: float32
    blurRadius*: float32
    spreadRadius*: float32
    color*: Color
    inset*: bool

  GradientStop* = object
    offset*: float32
    color*: Color

  GradientSpec* = object
    kind*: GradientKind
    angleDeg*: float32
    cx*: float32
    cy*: float32
    stops*: seq[GradientStop]

  VisualStyle* = object
    bgColor*: Color
    borderColor*: Color
    textColor*: Color
    selectionColor*: Color
    borderWidth*: float32 ## uniform border width, logical px
    radius*: float32      ## uniform corner radius, logical px
    fontSize*: float32    ## logical px
    lineHeight*: float32  ## logical px (CSS "normal" is baked as 1.2 * fontSize)
    fontWeight*: int32    ## CSS weight 100..900; MVP renders >= 600 as Bold
    opacity*: float32     ## 0.0 .. 1.0, multiplies every color alpha
    padding*: EdgeInsets
    textAlign*: TextAlign
    # ---- Phase 7 Rich Visuals (IR v2.0.0, optional defaults for v1 compat) ----
    radii*: CornerRadii
    hasRadii*: bool
    edgeWidths*: EdgeInsets
    edgeColors*: EdgeColors
    hasEdgeBorders*: bool
    shadow*: BoxShadow
    gradient*: GradientSpec
    # ---- Phase 8 Motion & 2D Transforms (IR v2.0.0, optional defaults) ----
    hasTransform*: bool
    transform*: Transform2D
