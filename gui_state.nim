## Headless controller for the App Manager native UI.
## Imports contracts/core (headless engine) and the system core
## (collectors/actions) only, so every behaviour except rendering and
## process launching is unit-testable with no display server.
##
## GUI actions are emitted as GuiEffect values drained by the platform
## loop in gui_main.nim; this module never spawns processes itself.

import std/[math, os, strutils, tables, unicode]
import contracts/[draw_cmd, events, geometry, i18n_types, nodes]
import core/[animator, draw_builder, flex_solver, i18n, interaction, ir_loader,
             overlay, text_input, widgets_forms, widgets_table]
import collectors
import actions

type
  DialogMode* = enum
    dmNone
    dmConfirmRemove
    dmRename
    dmMessage

  EffectKind* = enum
    ekLoad
    ekOpen
    ekRemove
    ekRename
    ekUpdate

  GuiEffect* = object
    kind*: EffectKind
    app*: App
    newName*: string

  AppManagerGui* = object
    screen*: ScreenIR
    i18n*: I18nStore
    input*: UiInputState
    overlays*: OverlayState
    animator*: AnimatorState
    events*: seq[UiEvent]
    cmds*: seq[DrawCmd]
    listRows*: Table[string, seq[string]]
    apps*: seq[App]
    visibleApps*: seq[App]
    loaded*: bool
    loading*: bool
    removing*: bool
    filterKind*: string
    statusOverride*: string
    dialogMode*: DialogMode
    pendingApp*: App
    effects*: seq[GuiEffect]
    tableIdx*: int
    lastClickRow*: int32
    lastClickAge*: float32
    winW*: float32
    winH*: float32

const
  TableId = "appsTable"
  FilterSelectId = "selFilter"

# ---------------------------------------------------------------------------
# Locale + settings helpers (pure, unit-tested)
# ---------------------------------------------------------------------------

proc detectLocaleFrom*(values: openArray[string]): string =
  ## First non-empty locale value decides: pt* -> pt-BR, otherwise en-US.
  for v in values:
    if v.len > 0:
      return (if v.toLowerAscii().startsWith("pt"): "pt-BR" else: "en-US")
  "en-US"

proc detectLocale*(): string =
  detectLocaleFrom([getEnv("LC_ALL"), getEnv("LC_MESSAGES"),
                    getEnv("LANGUAGE"), getEnv("LANG")])

proc settingsPath*(): string =
  let base = getEnv("XDG_CONFIG_HOME")
  if base.len > 0:
    base / "app-manager" / "settings.conf"
  else:
    getHomeDir() / ".config" / "app-manager" / "settings.conf"

proc parseFilterSetting*(content: string): string =
  ## Extracts the persisted filter kind from settings file content.
  result = "all"
  for line in content.splitLines():
    let s = line.strip()
    if s.startsWith("filter="):
      let v = s[7 .. ^1].strip()
      if v == "all" or v in KINDS:
        result = v

proc loadFilterKind(path = ""): string =
  let p = if path.len > 0: path else: settingsPath()
  try:
    parseFilterSetting(readFile(p))
  except CatchableError:
    "all"

proc saveFilterKind(kind: string) =
  try:
    let p = settingsPath()
    createDir(parentDir(p))
    writeFile(p, "filter=" & kind & "\n")
  except CatchableError:
    discard

# ---------------------------------------------------------------------------
# Small node helpers
# ---------------------------------------------------------------------------

proc nodeIdx(app: AppManagerGui; id: string): int =
  findNodeIndex(app.screen.nodes, id)

proc setNodeDisabled(app: var AppManagerGui; id: string; disabled: bool) =
  let idx = app.nodeIdx(id)
  if idx >= 0:
    app.screen.nodes[idx].disabled = disabled

proc setNodeVisible(app: var AppManagerGui; id: string; visible: bool) =
  let idx = app.nodeIdx(id)
  if idx >= 0:
    app.screen.nodes[idx].visible = visible

proc setDialogText(app: var AppManagerGui; id, text: string) =
  let idx = app.nodeIdx(id)
  if idx >= 0:
    app.screen.nodes[idx].text = text
    app.screen.nodes[idx].displayText = text

proc tr*(app: AppManagerGui; key: string;
        params: openArray[(string, string)] = []): string =
  app.i18n.resolveText(key, params, "")

proc typeLabel(app: AppManagerGui; kind: string): string =
  result = app.tr("type." & kind)
  if result.len == 0 or result == "type." & kind:
    result = kind.toUpperAscii()

proc busy(app: AppManagerGui): bool =
  app.loading or app.removing

proc selectedApp(app: AppManagerGui): tuple[found: bool, app: App] =
  if app.tableIdx >= 0:
    let row = app.screen.nodes[app.tableIdx].tableState.selectedRow
    if row >= 0 and int(row) < app.visibleApps.len:
      return (true, app.visibleApps[int(row)])
  (false, App())

proc appKey(app: App): string =
  app.kind & "\x00" & app.name & "\x00" & app.path

# ---------------------------------------------------------------------------
# Table / status / buttons refresh
# ---------------------------------------------------------------------------

proc refreshTableColumns(app: var AppManagerGui) =
  if app.tableIdx < 0:
    return
  let cols = ["col.name", "col.type", "col.detail", "col.source"]
  for i in 0 ..< min(cols.len, app.screen.nodes[app.tableIdx].table.columns.len):
    app.screen.nodes[app.tableIdx].table.columns[i].title = app.tr(cols[i])

proc rebuildTableRows(app: var AppManagerGui) =
  if app.tableIdx < 0:
    return
  var rows: seq[seq[string]]
  for a in app.visibleApps:
    rows.add(@[
      (if a.name.len > 0: a.name else: app.tr("unnamed")),
      app.typeLabel(a.kind),
      (if a.detail.len > 0: a.detail else: "-"),
      a.source])
  initTableRows(app.screen.nodes[app.tableIdx], rows)

proc refreshStatus(app: var AppManagerGui) =
  var text: string
  if app.statusOverride.len > 0:
    text = app.statusOverride
  elif app.loading:
    text = app.tr("status.loading")
  else:
    text = app.i18n.resolvePlural("status.count", int32(app.visibleApps.len), [], "")
  let idx = app.nodeIdx("statusLabel")
  if idx >= 0:
    app.screen.nodes[idx].displayText = text

proc refreshButtons(app: var AppManagerGui) =
  let (found, sel) = app.selectedApp()
  let b = app.busy()
  app.setNodeDisabled("btnRefresh", b)
  app.setNodeDisabled("btnOpen", b or not found)
  app.setNodeDisabled("btnRename",
    b or not found or sel.kind != "appimage" or sel.desktop.len == 0)
  app.setNodeDisabled("btnUpdate", b or not found or sel.kind != "appimage")
  app.setNodeDisabled("btnRemove", b or not found)

proc presentKinds*(app: AppManagerGui): seq[string] =
  ## Kinds actually present in the loaded list, in canonical order.
  for kind in KINDS:
    for a in app.apps:
      if a.kind == kind:
        result.add kind
        break

proc filterKinds(app: AppManagerGui): seq[string] =
  result = @["all"] & app.presentKinds()

proc refreshFilterOptions(app: var AppManagerGui) =
  ## Rebuilds the filter dropdown options from the kinds present on this
  ## machine ("All" plus present kinds only) and syncs the selection.
  let kinds = app.filterKinds()
  if app.loaded and app.filterKind notin kinds:
    app.filterKind = "all"
  let idx = app.nodeIdx(FilterSelectId)
  if idx < 0:
    return
  var labels: seq[string]
  var selected = 0'i32
  for i, kind in kinds:
    labels.add(if kind == "all": app.tr("filter.all")
               else: app.typeLabel(kind))
    if kind == app.filterKind:
      selected = int32(i)
  app.screen.nodes[idx].form.options = labels
  app.screen.nodes[idx].form.selectedIndex = selected
  app.screen.nodes[idx].text = labels[int(selected)]
  app.screen.nodes[idx].displayText = labels[int(selected)]

proc cmpAppCell(a, b: App; col: int32; desc: bool): int =
  let ca = (case col
            of 1: a.kind
            of 2: a.detail
            else: a.name)
  let cb = (case col
            of 1: b.kind
            of 2: b.detail
            else: b.name)
  result = cmp(toLowerAscii(ca), toLowerAscii(cb))
  if desc:
    result = -result

proc applyFilter(app: var AppManagerGui) =
  let sIdx = app.nodeIdx("searchBox")
  let query = (if sIdx >= 0: app.screen.nodes[sIdx].text else: "").strip().toLower()
  app.visibleApps.setLen(0)
  for a in app.apps:
    if app.filterKind != "all" and a.kind != app.filterKind:
      continue
    if query.len > 0:
      let hay = toLower(a.name & " " & a.kind & " " & a.detail & " " &
                        a.source & " " & a.path)
      if query notin hay:
        continue
    app.visibleApps.add(a)
  # Match the previous UI: every filter pass re-sorts by name ascending.
  # Insertion sort inlined (lists are a few hundred rows at most).
  for i in 1 ..< app.visibleApps.len:
    var j = i
    while j > 0 and cmpAppCell(app.visibleApps[j - 1], app.visibleApps[j],
                               0'i32, false) > 0:
      swap(app.visibleApps[j - 1], app.visibleApps[j])
      dec j
  if app.tableIdx >= 0:
    app.screen.nodes[app.tableIdx].tableState.selectedRow = NoRow
    app.screen.nodes[app.tableIdx].tableState.scrollY = 0.0'f32
    app.screen.nodes[app.tableIdx].tableState.sortCol = 0'i32
    app.screen.nodes[app.tableIdx].tableState.sortDescending = false
  app.rebuildTableRows()
  app.refreshStatus()
  app.refreshButtons()

# ---------------------------------------------------------------------------
# Init / layout / draw
# ---------------------------------------------------------------------------

proc initAppManager*(app: var AppManagerGui; irJson, enJson, ptJson: string;
                     persistedFilter = "") =
  ## Fills `app` in place (no large-object return).
  app.screen = parseScreenIr(irJson)
  # The UI ships in English; the i18n store and the pt-BR catalog are
  # retained in the tree (see detectLocale), just not offered in the UI.
  app.i18n = initI18nStore(fallbackLocale = "en-US",
                           activeLocale = "en-US")
  app.i18n.registerCatalog(parseLocaleCatalog(enJson))
  app.i18n.registerCatalog(parseLocaleCatalog(ptJson))
  applyLocale(app.screen, app.i18n)
  app.input = UiInputState(hoveredId: "", activeId: "", focusedId: "",
                           caretBlinkTimer: 0.0'f32, caretVisible: false)
  app.listRows = initTable[string, seq[string]]()
  app.apps = @[]
  app.visibleApps = @[]
  app.loaded = false
  app.loading = false
  app.removing = false
  app.filterKind = (if persistedFilter.len > 0: persistedFilter
                    else: loadFilterKind())
  app.statusOverride = ""
  app.dialogMode = dmNone
  app.pendingApp = App()
  app.effects = @[]
  app.events = newSeqOfCap[UiEvent](24)
  app.cmds = newSeqOfCap[DrawCmd](384)
  app.tableIdx = findNodeIndex(app.screen.nodes, TableId)
  app.lastClickRow = NoRow
  app.lastClickAge = 1.0'f32
  app.overlays = initOverlays(app.screen)
  app.animator = initAnimator(app.screen, app.overlays.openIds)
  let bodyIdx = app.nodeIdx("dialogBody")
  if bodyIdx >= 0:
    app.screen.nodes[bodyIdx].wrappedText = true
  app.setNodeVisible("btnDialogOk", false)
  app.refreshTableColumns()
  resolveHybridLayout(app.screen, app.screen.refW1, app.screen.refH1)
  app.winW = app.screen.refW1
  app.winH = app.screen.refH1
  app.refreshFilterOptions()
  app.applyFilter()

proc layoutMain*(app: var AppManagerGui; winW, winH: float32) =
  app.winW = winW
  app.winH = winH
  resolveHybridLayout(app.screen, max(320.0'f32, winW), max(240.0'f32, winH))

proc windowTitle*(app: AppManagerGui): string =
  let idx = findNodeIndex(app.screen.nodes, "appTitle")
  if idx >= 0 and app.screen.nodes[idx].displayText.len > 0:
    return app.screen.nodes[idx].displayText
  app.screen.title

proc buildDrawPasses*(app: var AppManagerGui; measure: TextMeasurer) =
  buildFrameDrawCmds(app.screen, app.input, app.listRows, app.animator,
                     app.overlays, measure, app.cmds, app.winW, app.winH)

# ---------------------------------------------------------------------------
# Data arrival / completion (called by the platform loop)
# ---------------------------------------------------------------------------

proc beginLoad*(app: var AppManagerGui) =
  if app.busy():
    return
  app.loading = true
  app.statusOverride = ""
  app.effects.add(GuiEffect(kind: ekLoad))
  app.refreshStatus()
  app.refreshButtons()

proc onAppsLoaded*(app: var AppManagerGui; apps: seq[App]) =
  app.apps = apps
  app.loaded = true
  app.loading = false
  app.statusOverride = ""
  app.refreshFilterOptions()
  app.applyFilter()

proc onRemoveFinished*(app: var AppManagerGui) =
  app.removing = false
  app.statusOverride = ""
  app.refreshStatus()
  app.refreshButtons()

proc setStatusOverride*(app: var AppManagerGui; text: string) =
  app.statusOverride = text
  app.refreshStatus()

# ---------------------------------------------------------------------------
# Dialogs
# ---------------------------------------------------------------------------

proc closeDialog(app: var AppManagerGui; modalId: string) =
  closeOverlay(app.overlays, app.screen.nodes, modalId, app.input, app.events)
  app.dialogMode = dmNone

proc showMessageDialog(app: var AppManagerGui; title, body: string) =
  app.dialogMode = dmMessage
  app.setDialogText("dialogTitle", title)
  app.setDialogText("dialogBody", body)
  app.setNodeVisible("btnDialogYes", false)
  app.setNodeVisible("btnDialogNo", false)
  app.setNodeVisible("btnDialogOk", true)
  openOverlay(app.overlays, app.screen.nodes, "confirmModal",
              app.input, app.events)

proc fieldOf(fields: seq[(string, string)]; key: string): string =
  for (k, v) in fields:
    if k == key:
      return v
  ""

proc showActionError*(app: var AppManagerGui; code: string;
                      fields: seq[(string, string)] = @[]) =
  ## Maps a backend error code to a localized modal, mirroring the old
  ## dialog behaviour of actions.py.
  let errText = block:
    let e = fieldOf(fields, "err")
    if e.len > 0: e else: code
  var titleKey = "err.title"
  var body: string
  case code
  of "not_found":
    body = app.tr("err.notFound", [("path", fieldOf(fields, "path"))])
  of "open_unavailable":
    titleKey = "warn.title"
    body = app.tr("err.openUnavailable", [("name", fieldOf(fields, "name"))])
  of "update_unavailable":
    body = app.tr("err.updateUnavailable")
  of "remove_failed":
    body = app.tr("err.removeFailed", [("err", errText)])
  of "rename_failed":
    body = app.tr("err.renameFailed", [("err", errText)])
  of "open_failed":
    body = app.tr("err.openFailed",
                  [("name", fieldOf(fields, "name")), ("err", errText)])
  else:
    body = app.tr("err.updateFailed", [("err", errText)])
  app.showMessageDialog(app.tr(titleKey), body)

proc quoteCmd(cmd: seq[string]): string =
  result = ""
  for i, part in cmd:
    if i > 0:
      result.add " "
    result.add "'" & part.replace("'", "'\\''") & "'"

proc confirmMessage(app: AppManagerGui; a: App): string =
  if a.kind == "appimage":
    return app.tr("confirm.appimage", [("name", a.name)])
  let cmd = removeCommand(a)
  if a.kind == "manual" or cmd.len == 0:
    return app.tr("confirm.manual", [("name", a.name), ("path", a.path)])
  app.tr("confirm.remove", [("name", a.name),
                            ("kind", app.typeLabel(a.kind)),
                            ("cmd", quoteCmd(cmd))])

proc requestRemove(app: var AppManagerGui) =
  let (found, sel) = app.selectedApp()
  if not found:
    app.showMessageDialog(app.tr("warn.title"), app.tr("status.selectFirst"))
    return
  app.pendingApp = sel
  app.dialogMode = dmConfirmRemove
  app.setDialogText("dialogTitle", app.tr("confirm.title"))
  app.setDialogText("dialogBody", app.confirmMessage(sel))
  app.setNodeVisible("btnDialogYes", true)
  app.setNodeVisible("btnDialogNo", true)
  app.setNodeVisible("btnDialogOk", false)
  openOverlay(app.overlays, app.screen.nodes, "confirmModal",
              app.input, app.events)

proc requestRename(app: var AppManagerGui) =
  let (found, sel) = app.selectedApp()
  if not found or sel.kind != "appimage" or sel.desktop.len == 0:
    return
  app.pendingApp = sel
  app.dialogMode = dmRename
  let idx = app.nodeIdx("renameInput")
  if idx >= 0:
    app.screen.nodes[idx].text = sel.name
    app.screen.nodes[idx].caretRuneIdx = int32(sel.name.runeLen)
    app.screen.nodes[idx].selectionAnchor = int32(sel.name.runeLen)
    app.screen.nodes[idx].scrollOffsetX = 0.0'f32
  openOverlay(app.overlays, app.screen.nodes, "renameModal",
              app.input, app.events)

proc confirmDialogYes(app: var AppManagerGui) =
  if app.dialogMode != dmConfirmRemove:
    return
  let target = app.pendingApp
  app.closeDialog("confirmModal")
  app.removing = true
  app.statusOverride = app.tr("status.removing", [("name", target.name)])
  app.refreshStatus()
  app.effects.add(GuiEffect(kind: ekRemove, app: target))
  app.refreshButtons()

proc submitRename(app: var AppManagerGui) =
  if app.dialogMode != dmRename:
    return
  let idx = app.nodeIdx("renameInput")
  let newName = (if idx >= 0: app.screen.nodes[idx].text else: "").strip()
  let target = app.pendingApp
  app.closeDialog("renameModal")
  if newName.len > 0:
    app.effects.add(GuiEffect(kind: ekRename, app: target, newName: newName))

proc openSelected(app: var AppManagerGui) =
  let (found, sel) = app.selectedApp()
  if not found:
    app.showMessageDialog(app.tr("warn.title"), app.tr("status.selectFirst"))
    return
  app.effects.add(GuiEffect(kind: ekOpen, app: sel))

proc setFilterKind(app: var AppManagerGui; kind: string) =
  if kind != "all" and kind notin KINDS:
    return
  app.filterKind = kind
  app.statusOverride = ""
  saveFilterKind(kind)
  app.refreshFilterOptions()
  app.applyFilter()

# ---------------------------------------------------------------------------
# Per-frame step
# ---------------------------------------------------------------------------

proc ensureRowVisible(app: var AppManagerGui; row: int32) =
  if app.tableIdx < 0:
    return
  let node = app.screen.nodes[app.tableIdx]
  let rowH = max(16.0'f32, node.table.rowHeight)
  let hdrH = max(20.0'f32, node.table.headerHeight)
  let bodyH = max(1.0'f32, node.rect.h - hdrH)
  var scrollY = node.tableState.scrollY
  let top = float32(row) * rowH
  if top < scrollY:
    scrollY = top
  elif top + rowH > scrollY + bodyH:
    scrollY = top + rowH - bodyH
  app.screen.nodes[app.tableIdx].tableState.scrollY = scrollY

proc moveSelection(app: var AppManagerGui; delta: int32) =
  if app.tableIdx < 0 or app.visibleApps.len == 0:
    return
  let cur = app.screen.nodes[app.tableIdx].tableState.selectedRow
  let count = int32(app.visibleApps.len)
  var next: int32
  if cur == NoRow:
    next = (if delta >= 0: 0'i32 else: count - 1'i32)
  else:
    next = clamp(cur + delta, 0'i32, count - 1'i32)
  if next != cur:
    app.screen.nodes[app.tableIdx].tableState.selectedRow = next
    app.ensureRowVisible(next)
    app.refreshButtons()

proc handleClick(app: var AppManagerGui; targetId: string) =
  case targetId
  of "btnRefresh":
    app.beginLoad()
  of "btnOpen":
    app.openSelected()
  of "btnRename":
    app.requestRename()
  of "btnUpdate":
    let (found, sel) = app.selectedApp()
    if found and sel.kind == "appimage":
      app.effects.add(GuiEffect(kind: ekUpdate, app: sel))
  of "btnRemove":
    app.requestRemove()
  of "btnDialogYes":
    app.confirmDialogYes()
  of "btnDialogNo", "btnDialogOk":
    app.closeDialog("confirmModal")
  of "btnRenameOk":
    app.submitRename()
  of "btnRenameCancel":
    app.closeDialog("renameModal")
  else:
    discard

proc handleEvent(app: var AppManagerGui; ev: UiEvent) =
  case ev.kind
  of evClick:
    app.handleClick(ev.targetId)
  of evChange:
    if ev.targetId == "searchBox":
      app.statusOverride = ""
      app.applyFilter()
    elif ev.targetId == FilterSelectId:
      let kinds = app.filterKinds()
      if ev.rowIndex >= 0 and int(ev.rowIndex) < kinds.len:
        app.setFilterKind(kinds[int(ev.rowIndex)])
  of evListSelect:
    if ev.targetId == TableId:
      app.refreshButtons()
      if ev.rowIndex >= 0 and ev.rowIndex == app.lastClickRow and
          app.lastClickAge < 0.42'f32:
        app.lastClickAge = 1.0'f32
        app.openSelected()
      else:
        app.lastClickRow = ev.rowIndex
        app.lastClickAge = 0.0'f32
  of evSubmit:
    if ev.targetId == "searchBox":
      if app.tableIdx >= 0 and app.visibleApps.len > 0:
        app.screen.nodes[app.tableIdx].tableState.selectedRow = 0'i32
        app.refreshButtons()
    elif ev.targetId == "renameInput":
      app.submitRename()
  of evOverlayClose:
    if ev.targetId == "confirmModal" and
        app.dialogMode in {dmConfirmRemove, dmMessage}:
      app.dialogMode = dmNone
    elif ev.targetId == "renameModal" and app.dialogMode == dmRename:
      app.dialogMode = dmNone
  of evMouseEnter, evMouseLeave, evFocus, evBlur, evOverlayOpen, evLinkClick:
    discard

proc modalOpen(app: AppManagerGui): bool =
  app.overlays.openIds.len > 0

proc stepFrame*(app: var AppManagerGui; keyEv: TextInputEvent;
                clipboard: ClipboardOps; measure: TextMeasurer;
                dt: float32): bool =
  app.events.setLen(0)
  let prevHov = app.input.hoveredId
  let prevCaret = app.input.caretVisible
  let hadInput = app.input.mouseJustPressed or app.input.mouseJustReleased or
                 app.input.wheelDeltaY != 0.0'f32 or
                 keyEv.keyAction != kaNone or keyEv.textInput.len > 0

  let popupHit = routeFormPopupPreHit(app.screen.nodes, app.input,
                                      app.events, app.winH)
  let ovRes: tuple[consumedKey, consumedClick: bool] =
    if popupHit:
      (consumedKey: false, consumedClick: true)
    else:
      updateOverlaysAndInteraction(app.screen, app.overlays,
                                   app.animator, app.input, keyEv,
                                   dt, app.events)
  if not ovRes.consumedClick:
    for inputId in ["searchBox", "renameInput"]:
      let idx = app.nodeIdx(inputId)
      if idx >= 0:
        updateTextMouseSelection(app.screen.nodes[idx], app.input,
                                 app.screen.nodes[idx].styleNormal.padding.left,
                                 measure)

  let effKey = if ovRes.consumedKey: TextInputEvent() else: keyEv
  processTextInput(app.screen.nodes, app.input, effKey, clipboard, dt,
                   app.events)
  if not popupHit:
    discard updateFormWidgets(app.screen.nodes, app.input, effKey,
                              app.events, app.winH)

  # Enter activates the open dialog's default action.
  if app.modalOpen() and effKey.keyAction == kaEnter and
      app.input.focusedId != "renameInput":
    case app.dialogMode
    of dmConfirmRemove:
      app.confirmDialogYes()
    of dmMessage:
      app.closeDialog("confirmModal")
    of dmRename:
      app.submitRename()
    of dmNone:
      discard

  # Table keyboard navigation (mouse-only engine addition, kept local).
  let textFocused = app.input.focusedId in ["searchBox", "renameInput"]
  if not app.modalOpen() and not popupHit and not ovRes.consumedKey and
      not textFocused:
    case effKey.keyAction
    of kaDown:
      app.moveSelection(1'i32)
    of kaUp:
      app.moveSelection(-1'i32)
    of kaEnter:
      app.openSelected()
    else:
      discard

  if not app.modalOpen() and not ovRes.consumedClick and app.tableIdx >= 0:
    let prevSel = app.screen.nodes[app.tableIdx].tableState.selectedRow
    let prevSortCol = app.screen.nodes[app.tableIdx].tableState.sortCol
    let prevDesc = app.screen.nodes[app.tableIdx].tableState.sortDescending
    updateTable(app.screen.nodes[app.tableIdx], app.input, app.events)
    let node = app.screen.nodes[app.tableIdx]
    if node.tableState.sortCol != prevSortCol or
        node.tableState.sortDescending != prevDesc:
      # Engine sorted its row copies; mirror the order in visibleApps.
      let (found, sel) = app.selectedApp()
      for i in 1 ..< app.visibleApps.len:
        var j = i
        while j > 0 and cmpAppCell(app.visibleApps[j - 1], app.visibleApps[j],
                                   node.tableState.sortCol,
                                   node.tableState.sortDescending) > 0:
          swap(app.visibleApps[j - 1], app.visibleApps[j])
          dec j
      app.rebuildTableRows()
      if found:
        let key = appKey(sel)
        for i, a in app.visibleApps:
          if appKey(a) == key:
            app.screen.nodes[app.tableIdx].tableState.selectedRow = int32(i)
            break
    elif node.tableState.selectedRow != prevSel:
      app.refreshButtons()

  stepAnimations(app.animator, app.screen, app.input, app.overlays.openIds, dt)
  app.lastClickAge += dt

  var i = 0
  while i < app.events.len:
    app.handleEvent(app.events[i])
    inc i

  result = app.events.len > 0 or hadInput or
           app.input.caretVisible != prevCaret or
           app.input.hoveredId != prevHov or
           hasActiveAnimations(app.animator)
