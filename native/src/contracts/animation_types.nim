## Pure animation, CSS transition, 2D transform, and overlay contracts (IR v2.0.0 Phase 8).
## Layer 1 (contracts): imports geometry only; fixed-width numerics.

import ./geometry

type
  Transform2D* = object
    translateX*: float32
    translateY*: float32
    scaleX*: float32
    scaleY*: float32

  CubicBezier* = object
    x1*: float32
    y1*: float32
    x2*: float32
    y2*: float32

  TransitionProperty* = enum
    tpAll
    tpBackgroundColor
    tpBorderColor
    tpColor
    tpOpacity
    tpTransform
    tpBorderRadius
    tpBoxShadow

  TransitionSpec* = object
    property*: TransitionProperty
    durationSec*: float32
    delaySec*: float32
    timing*: CubicBezier

  AnimationDirection* = enum
    adNormal
    adReverse
    adAlternate
    adAlternateReverse

  AnimationFillMode* = enum
    afNone
    afForwards
    afBackwards
    afBoth

  KeyframeStop* = object
    offset*: float32
    hasBgColor*: bool
    bgColor*: Color
    hasBorderColor*: bool
    borderColor*: Color
    hasTextColor*: bool
    textColor*: Color
    hasOpacity*: bool
    opacity*: float32
    hasTransform*: bool
    transform*: Transform2D
    hasRadius*: bool
    radius*: float32

  KeyframeDef* = object
    name*: string
    stops*: seq[KeyframeStop]

  AnimationSpec* = object
    name*: string
    durationSec*: float32
    delaySec*: float32
    iterationCount*: float32 ## < 0.0 (-1.0) = infinite; 0.0 = inactive; > 0 = finite repeat count
    direction*: AnimationDirection
    fillMode*: AnimationFillMode
    timing*: CubicBezier
    paused*: bool

  OverlayKind* = enum
    okNone
    okModal
    okDrawer
    okPopover
    okTooltip

  OverlaySpec* = object
    kind*: OverlayKind
    triggerId*: string
    closeOnClickOutside*: bool
    closeOnEsc*: bool
    trapFocus*: bool
    backdropColor*: Color
    openTransform*: Transform2D
    closedTransform*: Transform2D

const
  IdentityTransform* = Transform2D(translateX: 0.0'f32, translateY: 0.0'f32,
                                   scaleX: 1.0'f32, scaleY: 1.0'f32)
  BezierLinear* = CubicBezier(x1: 0.0'f32, y1: 0.0'f32, x2: 1.0'f32, y2: 1.0'f32)
  BezierEase* = CubicBezier(x1: 0.25'f32, y1: 0.1'f32, x2: 0.25'f32, y2: 1.0'f32)
  BezierEaseIn* = CubicBezier(x1: 0.42'f32, y1: 0.0'f32, x2: 1.0'f32, y2: 1.0'f32)
  BezierEaseOut* = CubicBezier(x1: 0.0'f32, y1: 0.0'f32, x2: 0.58'f32, y2: 1.0'f32)
  BezierEaseInOut* = CubicBezier(x1: 0.42'f32, y1: 0.0'f32, x2: 0.58'f32, y2: 1.0'f32)
