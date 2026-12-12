## Pure UI screen IR and node contracts mirroring spec/ir_schema_v1.json & v2.0.0.
## Layer 1 (contracts): imports geometry and style only.

import ./[animation_types, geometry, layout_types, reactive_types, scene_types, style, typography_types, widget_types]

const
  IrSchemaVersion* = "1.0.0"   ## spec/ir_schema_v1.json
  IrSchemaVersionV2* = "2.0.0" ## spec/ir_schema_v2.json
  NoRow* = -1'i32              ## "no row" sentinel for list indices/events

type
  NodeKind* = enum
    nkPanel
    nkButton
    nkTextInput
    nkViewport
    nkTextArea
    nkRichText
    nkTable
    nkCheckbox
    nkRadio
    nkSelect
    nkSlider

  LayoutDirection* = enum
    ldLtr
    ldRtl

  ViewportSpec* = object
    ## Only meaningful when kind == nkViewport (zero-valued otherwise).
    rowHeight*: float32
    rowPaddingX*: float32
    rowHoverColor*: Color
    rowSelectedColor*: Color
    scrollbarThumbColor*: Color
    scrollbarTrackColor*: Color
    scrollbarWidth*: float32
    scrollbarRadius*: float32

  VectorPathOp* = object
    ## Normalized [0..1] polyline/polygon inside node.rect (flattened at build time).
    points*: seq[float32]
    closed*: bool
    fillColor*: Color
    strokeColor*: Color
    strokeWidth*: float32

  ImageAsset* = object
    id*: string
    mimeType*: string
    dataBase64*: string

  VirtualListState* = object
    ## Runtime-only (never serialized). Owned by the core for nkViewport nodes.
    itemCount*: int32
    scrollY*: float32
    selectedIndex*: int32 ## NoRow when nothing is selected
    hoveredIndex*: int32  ## NoRow when the pointer is not over a row
    draggingScrollbar*: bool
    dragGrabOffsetY*: float32
    scrollbarHovered*: bool

  InteractiveNode* = object
    # ---- Baked IR data (serialized in *.ssir.json) ----
    id*: string
    kind*: NodeKind
    zOrder*: int32
    parentClipId*: string ## "" when not clipped by an ancestor
    baseRect*: Rect       ## rect at reference viewport R1
    anchor*: AnchorSpec
    styleNormal*: VisualStyle
    styleHover*: VisualStyle
    styleActive*: VisualStyle
    styleFocus*: VisualStyle
    text*: string               ## label (panel/button) or initial value (textInput)
    i18nKey*: string            ## "" when the label is not localized
    placeholder*: string        ## textInput only, "" otherwise
    placeholderI18nKey*: string
    placeholderColor*: Color
    overflowPolicy*: OverflowPolicy
    minFontSize*: float32
    textVAlign*: TextVAlign
    cursor*: CursorKind
    disabled*: bool
    visible*: bool
    viewport*: ViewportSpec
    imageId*: string            ## optional baked image asset ID (IR v2)
    svgPaths*: seq[VectorPathOp] ## optional baked SVG paths (IR v2)
    # ---- Phase 8 Motion, Transforms & Overlays (IR v2, optional) ----
    parentId*: string           ## nearest tagged ancestor ID for transform/overlay cascading
    transitions*: seq[TransitionSpec]
    animation*: AnimationSpec
    overlay*: OverlaySpec
    overlayInitialOpen*: bool
    # ---- Phase 9 Rich Typography & Multi-Line Editing (IR v2, optional) ----
    textArea*: TextAreaSpec
    spans*: seq[RichSpan]
    # ---- Phase 10 Runtime Flexbox, Grid & Breakpoints (IR v2, optional) ----
    baseVisible*: bool
    baseLayout*: ContainerLayout
    layout*: ContainerLayout
    baseFlexItem*: FlexItemSpec
    flexItem*: FlexItemSpec
    breakpoints*: seq[BreakpointOverride]
    bpHidNode*: bool
    # ---- Phase 11 Accessibility Metadata (IR v2, optional) ----
    a11yRole*: string           ## ARIA role override ("button", "textbox", "list", etc.)
    a11yLabel*: string          ## aria-label / accessible name override
    # ---- Phase 12 Reactive State, Class Deltas & Split-Docking (IR v2, optional) ----
    bindKey*: string
    bindAttr*: BindTarget
    activeClasses*: seq[string]
    classDeltas*: seq[StyleDelta]
    dockZone*: DockZone
    dockTitle*: string
    splitRatio*: float32
    baseStyleNormal*: VisualStyle
    # ---- Formatted Tables & HTML Form Controls (IR v2, optional) ----
    table*: TableSpec
    tableState*: TableState
    form*: FormControlSpec
    # ---- Declarative 2D (PixiJS) & 3D (Three.js) Scenes (IR v2, optional) ----
    scene2d*: Scene2D
    hasScene2d*: bool
    scene3d*: Scene3D
    hasScene3d*: bool
    # ---- Runtime-only state (never serialized) ----
    rect*: Rect                 ## resolved by anchor_solver for the current window
    displayText*: string        ## localized label actually drawn (panel/button)
    wrappedText*: bool          ## runtime-only (Phase 17): word-wrap displayText across rect width when drawn
    displayPlaceholder*: string ## localized placeholder actually drawn (textInput)
    caretRuneIdx*: int32        ## caret position in Unicode code points
    selectionAnchor*: int32     ## == caretRuneIdx means "no selection"
    scrollOffsetX*: float32     ## horizontal text scroll of a textInput
    list*: VirtualListState     ## nkViewport only
    taState*: TextAreaState     ## nkTextArea only

  ScreenIR* = object
    schemaVersion*: string
    screenId*: string
    title*: string
    titleI18nKey*: string
    direction*: LayoutDirection
    baseDirection*: LayoutDirection ## baked direction before runtime locale RTL mirroring
    mirroredRtl*: bool
    backgroundColor*: Color
    fontFamily*: string
    refW1*: float32
    refH1*: float32
    refW2*: float32
    refH2*: float32
    minWindowW*: float32
    minWindowH*: float32
    images*: seq[ImageAsset]
    animations*: seq[KeyframeDef]
    nodes*: seq[InteractiveNode]
