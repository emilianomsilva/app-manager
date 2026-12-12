## Pure geometric and layout anchor primitives for native-ui.
## Layer 1 (contracts): zero external/OS/C FFI imports; fixed-width numerics.

type
  Rect* = object
    x*: float32
    y*: float32
    w*: float32
    h*: float32

  Color* = object
    r*: uint8
    g*: uint8
    b*: uint8
    a*: uint8

  EdgeInsets* = object
    top*: float32
    right*: float32
    bottom*: float32
    left*: float32

  CornerRadii* = object
    topLeft*: float32
    topRight*: float32
    bottomRight*: float32
    bottomLeft*: float32

  EdgeColors* = object
    top*: Color
    right*: Color
    bottom*: Color
    left*: Color

  AnchorSpec* = object
    ax*: float32   ## x shift per logical pixel of window width delta
    ay*: float32   ## y shift per logical pixel of window height delta
    aw*: float32   ## width growth per logical pixel of window width delta
    ah*: float32   ## height growth per logical pixel of window height delta
    minW*: float32 ## lower clamp for resolved width (CSS min-width, else 0)
    minH*: float32 ## lower clamp for resolved height (CSS min-height, else 0)
