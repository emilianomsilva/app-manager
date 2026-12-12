## Pure typography, rich inline spans, and multi-line text area contracts (IR v2.0.0 Phase 9).
## Layer 1 (contracts): imports geometry only; fixed-width numerics.

import ./geometry

type
  RichSpan* = object
    text*: string
    i18nKey*: string
    bold*: bool
    italic*: bool
    code*: bool
    underline*: bool
    href*: string
    hasColor*: bool
    color*: Color
    hasBgColor*: bool
    bgColor*: Color

  TextAreaSpec* = object
    showLineNumbers*: bool
    wordWrap*: bool
    gutterWidth*: float32
    lineNumberBgColor*: Color
    lineNumberColor*: Color

  UndoSnapshot* = object
    text*: string
    caretRuneIdx*: int32
    selectionAnchor*: int32

  TextAreaState* = object
    ## Runtime-only state owned by core/multiline_text.
    scrollY*: float32
    scrollX*: float32
    clickStreak*: int32
    lastClickX*: float32
    lastClickY*: float32
    clickTimer*: float32
    preferredX*: float32
    undoStack*: seq[UndoSnapshot]
    redoStack*: seq[UndoSnapshot]
