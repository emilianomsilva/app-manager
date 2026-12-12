## Pure input and interaction event contracts for native-ui.
## Layer 1 (contracts): imports nodes (for NoRow sentinel) only.

import ./nodes
export nodes.NoRow

const
  CaretBlinkPeriod* = 0.53'f32 ## seconds between caret visibility toggles

type
  UiEventKind* = enum
    evClick
    evMouseEnter
    evMouseLeave
    evFocus
    evBlur
    evChange
    evSubmit
    evListSelect
    evOverlayOpen
    evOverlayClose
    evLinkClick

  UiEvent* = object
    kind*: UiEventKind
    targetId*: string
    rowIndex*: int32 ## evListSelect only; NoRow for every other kind
    payload*: string ## evLinkClick href payload; "" otherwise

  KeyAction* = enum
    kaNone
    kaBackspace
    kaDelete
    kaLeft
    kaRight
    kaUp
    kaDown
    kaHome
    kaEnd
    kaEnter
    kaTab
    kaEscape
    kaCopy
    kaCut
    kaPaste
    kaSelectAll
    kaUndo
    kaRedo

  TextInputEvent* = object
    textInput*: string    ## committed UTF-8 text typed this frame ("" if none)
    keyAction*: KeyAction
    shiftDown*: bool
    ctrlDown*: bool       ## Ctrl on Linux/Windows, Cmd on macOS

  UiInputState* = object
    # ---- Per-frame pointer input (written by the platform backend) ----
    mouseX*: float32 ## logical px
    mouseY*: float32
    wheelDeltaY*: float32 ## +1.0 per notch away from the user
    mouseDown*: bool
    mouseJustPressed*: bool
    mouseJustReleased*: bool
    # ---- Persistent interaction state (owned by the core) ----
    hoveredId*: string
    activeId*: string
    focusedId*: string
    caretBlinkTimer*: float32
    caretVisible*: bool
