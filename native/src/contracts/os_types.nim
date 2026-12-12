## Pure OS shell integration & Accessibility Tree contracts (IR v2.0.0 Phase 11).
## Layer 1 (contracts): zero OS/C FFI imports; fixed-width numerics.

import ./geometry

type
  A11yRole* = enum
    arWindow
    arGroup
    arButton
    arTextBox
    arList
    arListItem
    arDialog
    arLink
    arHeading

  A11yNode* = object
    id*: string
    parentId*: string
    role*: A11yRole
    name*: string
    value*: string
    rect*: Rect
    focusable*: bool
    focused*: bool
    disabled*: bool
    expanded*: bool
    hidden*: bool
    children*: seq[string]

  A11yTree* = object
    rootTitle*: string
    focusedId*: string
    nodes*: seq[A11yNode]
    announcement*: string

  FileDialogKind* = enum
    fdOpenFile
    fdOpenMultiple
    fdSaveFile
    fdSelectFolder

  FileFilterSpec* = object
    label*: string
    patterns*: seq[string]

  FileDialogSpec* = object
    kind*: FileDialogKind
    title*: string
    defaultDir*: string
    defaultName*: string
    filters*: seq[FileFilterSpec]

  FileDialogResult* = object
    accepted*: bool
    paths*: seq[string]
    error*: string

  MenuItemKind* = enum
    mkAction
    mkSeparator
    mkCheckbox
    mkSubmenu

  MenuItemSpec* = object
    id*: string
    label*: string
    shortcut*: string
    kind*: MenuItemKind
    checked*: bool
    enabled*: bool
    children*: seq[MenuItemSpec]

  MenuSpec* = object
    id*: string
    title*: string
    items*: seq[MenuItemSpec]

  TraySpec* = object
    id*: string
    tooltip*: string
    visible*: bool
    menu*: MenuSpec

  DropFileEvent* = object
    paths*: seq[string]
    mouseX*: float32
    mouseY*: float32
