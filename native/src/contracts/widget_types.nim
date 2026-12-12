## Pure Formatted Multi-Column Table and HTML Form Control Contracts (IR v2.0.0).
## Layer 1 (contracts): zero external/OS/C FFI imports; fixed-width primitives only.

import ./[geometry, style]

type
  TableColSpec* = object
    title*: string
    width*: float32
    align*: TextAlign
    sortable*: bool

  TableSpec* = object
    columns*: seq[TableColSpec]
    initialRows*: seq[seq[string]]
    headerHeight*: float32
    rowHeight*: float32
    cellPaddingX*: float32
    headerBgColor*: Color
    headerTextColor*: Color
    rowEvenBgColor*: Color
    rowOddBgColor*: Color
    rowHoverColor*: Color
    rowSelectedColor*: Color
    gridLineColor*: Color
    scrollbarThumbColor*: Color
    scrollbarTrackColor*: Color
    scrollbarWidth*: float32
    scrollbarRadius*: float32

  TableState* = object
    rows*: seq[seq[string]]
    scrollY*: float32
    selectedRow*: int32
    hoveredRow*: int32
    sortCol*: int32
    sortDescending*: bool
    draggingScrollbar*: bool
    scrollbarHovered*: bool
    scrollbarGrabOffsetY*: float32

  FormControlSpec* = object
    checked*: bool
    radioGroup*: string
    sliderMin*: float32
    sliderMax*: float32
    sliderStep*: float32
    sliderValue*: float32
    options*: seq[string]
    selectedIndex*: int32
    accentColor*: Color
    open*: bool
    draggingSlider*: bool
