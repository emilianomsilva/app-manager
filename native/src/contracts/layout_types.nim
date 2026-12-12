## Pure runtime Flexbox, CSS Grid, and responsive @media breakpoint contracts (IR v2.0.0 Phase 10).
## Layer 1 (contracts): zero external/OS/C FFI imports; fixed-width numerics.

type
  LayoutMode* = enum
    lmNone
    lmFlex
    lmGrid

  FlexDirection* = enum
    fdRow
    fdRowReverse
    fdColumn
    fdColumnReverse

  FlexWrap* = enum
    fwNowrap
    fwWrap

  JustifyContent* = enum
    jcFlexStart
    jcFlexEnd
    jcCenter
    jcSpaceBetween
    jcSpaceAround
    jcSpaceEvenly

  AlignItems* = enum
    aiStretch
    aiFlexStart
    aiFlexEnd
    aiCenter

  GridTrackKind* = enum
    gtkPx
    gtkFr
    gtkAuto
    gtkPercent

  GridTrack* = object
    kind*: GridTrackKind
    value*: float32

  ContainerLayout* = object
    mode*: LayoutMode
    flexDirection*: FlexDirection
    flexWrap*: FlexWrap
    justifyContent*: JustifyContent
    alignItems*: AlignItems
    rowGap*: float32
    columnGap*: float32
    autoHeight*: bool
    gridCols*: seq[GridTrack]
    gridRows*: seq[GridTrack]

  FlexItemSpec* = object
    grow*: float32
    shrink*: float32
    basis*: float32 ## < 0.0 (-1.0) means "auto" (uses baseRect dimension)
    minW*: float32
    minH*: float32
    maxW*: float32  ## <= 0.0 means unbounded
    maxH*: float32  ## <= 0.0 means unbounded
    order*: int32
    colSpan*: int32
    rowSpan*: int32

  BreakpointOverride* = object
    minWidth*: float32  ## <= 0.0 means unset
    maxWidth*: float32  ## <= 0.0 means unset
    minHeight*: float32 ## <= 0.0 means unset
    maxHeight*: float32 ## <= 0.0 means unset
    hasVisible*: bool
    visible*: bool
    hasFlexDir*: bool
    flexDirection*: FlexDirection
    hasFlexWrap*: bool
    flexWrap*: FlexWrap
    hasRowGap*: bool
    rowGap*: float32
    hasColumnGap*: bool
    columnGap*: float32
    hasBasis*: bool
    basis*: float32
    hasGrow*: bool
    grow*: float32
    hasGridCols*: bool
    gridCols*: seq[GridTrack]
