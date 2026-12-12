## Pure Reactive State, Compiled Class Deltas, Split-Docking & Inspector contracts (IR v2.0.0 Phase 12).
## Layer 1 (contracts): zero external/OS/C FFI imports; fixed-width numerics.

import ./geometry

type
  BindTarget* = enum
    btText
    btValue
    btVisible
    btDisabled

  DockZone* = enum
    dzNone
    dzLeft
    dzRight
    dzTop
    dzBottom
    dzCenter
    dzFloating

  StyleDelta* = object
    className*: string
    hasBgColor*: bool
    bgColor*: Color
    hasBorderColor*: bool
    borderColor*: Color
    hasTextColor*: bool
    textColor*: Color
    hasBorderWidth*: bool
    borderWidth*: float32
    hasRadius*: bool
    radius*: float32
    hasOpacity*: bool
    opacity*: float32
    hasVisible*: bool
    visible*: bool

  DockPaneState* = object
    nodeId*: string
    title*: string
    zone*: DockZone
    ratio*: float32
    detached*: bool
    rect*: Rect

  InspectorMetrics* = object
    hoveredId*: string
    focusedId*: string
    nodeCount*: int32
    drawCmdCount*: int32
    frameTimeMs*: float32
    windowW*: float32
    windowH*: float32
    activeWindowCount*: int32
    fpsEstimate*: int32
    enabled*: bool
