## Headless controller + declarative widget tree for App Manager.
## The whole UI is built with the shapeshifter widget layer (Layer 2.5):
## `buildTree` returns a fresh immutable Widget tree from application state
## on every rebuild, the reconciler lays it out into InteractiveNodes
## (preserving caret/scroll/sort/selection in the retained store), and the
## core frame step (interaction/text/forms/table/overlays) drives events
## back into the state machine below. No baked .ssir.json, no HTML.
##
## GUI actions are emitted as GuiEffect values drained by the platform
## loop in gui_main.nim; this module never spawns processes itself.

import std/[math, os, strutils, tables, unicode]
# Narrow shapeshifter imports (no umbrella/barrel): only the contracts,
# core entry points and widget modules this screen actually uses. The
# linker already stripped barrel-only modules, but importing the umbrella
# rooted extra module inits for no benefit.
import contracts/[draw_cmd, events, geometry, i18n_types, nodes, style,
                  widget_types]
import core/[animator, draw_builder, frame_step, i18n, icon_fallback,
             icon_vec_a, interaction, overlay]
import widgets/[catalog, catalog_chrome, catalog_icons, constraints, navigator,
                reconciler, theme, widget_types]
import collectors
import actions

type
  DialogMode* = enum
    dmNone
    dmConfirmRemove
    dmConfirmUpdate
    dmRename
    dmMessage

  EffectKind* = enum
    ekLoad
    ekOpen
    ekRemove
    ekRename
    ekPickUpdateFile
    ekReplaceAppImage
    ekMinimize
    ekToggleMaximize
    ekCloseWindow

  GuiEffect* = object
    kind*: EffectKind
    app*: App
    newName*: string
    newPath*: string

  AppManagerGui* = object
    screen*: ScreenIR
    i18n*: I18nStore
    input*: UiInputState
    retained*: RetainedStateStore
    overlays*: OverlayState
    animator*: AnimatorState
    events*: seq[UiEvent]
    scratchEvents*: seq[UiEvent]
    cmds*: seq[DrawCmd]
    measure*: TextMeasurer
    metrics*: TextMetricsMeasurer
    theme*: ThemeData
    winW*: float32
    winH*: float32
    apps*: seq[App]
    visibleApps*: seq[App]
    cachedRows*: seq[seq[string]] ## rowStrings per visibleApp, rebuilt only
                                  ## when visibleApps/order changes
    rebuildCount*: int            ## diagnostic: tree rebuilds so far
    loaded*: bool
    loading*: bool
    removing*: bool
    updating*: bool
    updateNewPath*: string ## picked replacement file awaiting confirmation
    showWindowControls*: bool ## CSD min/max/close shown (Wayland only; on
                              ## X11 the WM draws its own titlebar)
    windowMaximized*: bool ## optimistic mirror for the maximize icon
    filterKind*: string
    searchQuery*: string
    renameText*: string
    statusOverride*: string
    dialogMode*: DialogMode
    dialogTitle*: string
    dialogBody*: string
    pendingApp*: App
    effects*: seq[GuiEffect]
    lastClickRow*: int32
    lastClickAge*: float32
    lastSortCol*: int32
    lastSortDesc*: bool
    sortFixupActive*: bool
    fixupSortCol*: int32
    fixupSortDesc*: bool
    fixupSelectedRow*: int32
    fixupScrollY*: float32
    selectResetPending*: bool
    prevOpenIds*: seq[string]
    dirty*: bool

const
  TableId = "appsTable"
  FilterSelectId = "selFilter"
  ConfirmModalId = "confirmModal"
  RenameModalId = "renameModal"
  InitialW* = 980.0'f32
  InitialH* = 560.0'f32
  MinWindowW* = 780.0'f32
  MinWindowH* = 480.0'f32

# ---------------------------------------------------------------------------
# Locale + settings helpers (pure, unit-tested)
# ---------------------------------------------------------------------------

proc detectLocaleFrom*(values: openArray[string]): string =
  ## First non-empty locale value decides: pt* -> pt-BR, otherwise en-US.
  for v in values:
    if v.len > 0:
      return (if v.toLowerAscii().startsWith("pt"): "pt-BR" else: "en-US")
  "en-US"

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
# Theme: the previous baked-HTML palette, expressed as ThemeData tokens
# ---------------------------------------------------------------------------

proc colRgb(r, g, b: uint8; a: uint8 = 255'u8): Color {.inline.} =
  Color(r: r, g: g, b: b, a: a)

proc appTheme*(): ThemeData =
  var th = defaultDarkTheme()
  th.bgApp = colRgb(15, 20, 30)          # #0f141e
  th.bgSurface = colRgb(22, 29, 43)      # #161d2b
  th.bgElevated = colRgb(30, 39, 56)     # #1e2738
  th.border = colRgb(42, 53, 75)         # #2a354b
  th.textMain = colRgb(230, 236, 245)    # #e6ecf5
  th.textMuted = colRgb(143, 156, 181)   # #8f9cb5
  th.accent = colRgb(13, 148, 136)       # teal primary (#0d9488)
  th.accentHover = colRgb(15, 118, 110)
  th.accentActive = colRgb(17, 94, 89)
  th.accentFg = colRgb(94, 234, 212)
  th.selectionColor = colRgb(124, 58, 237, 107) # violet, rgba(124,58,237,.42)
  th.danger = colRgb(220, 38, 38)        # #dc2626
  th.dangerHover = colRgb(185, 28, 28)
  th.dangerActive = colRgb(153, 27, 27)
  th.onAccent = colRgb(255, 255, 255)
  th.onDanger = colRgb(255, 255, 255)
  th.focusRing = colRgb(124, 58, 237)    # violet focus ring (old search focus)
  th.fontFamily = "Ubuntu"
  th.fontSizeBase = 13.0'f32
  th.fontSizeTitle = 16.0'f32
  th.radiusMd = 6.0'f32
  th.radiusSm = 4.0'f32
  th.radiusLg = 10.0'f32
  th.radiusXl = 12.0'f32
  result = th

# ---------------------------------------------------------------------------
# Small state helpers
# ---------------------------------------------------------------------------

proc tr*(app: AppManagerGui; key: string;
        params: openArray[(string, string)] = []): string =
  app.i18n.resolveText(key, params, "")

proc typeLabel(app: AppManagerGui; kind: string): string =
  result = app.tr("type." & kind)
  if result.len == 0 or result == "type." & kind:
    result = kind.toUpperAscii()

proc busy(app: AppManagerGui): bool =
  app.loading or app.removing or app.updating

proc appKey(app: App): string =
  app.kind & "\x00" & app.name & "\x00" & app.path

proc retainRow(app: AppManagerGui): int32 =
  ## Current table selection from the retained store (authoritative after
  ## syncRetainedState), falling back to the emitted node.
  if TableId in app.retained:
    return app.retained[TableId].selectedRow
  let idx = findNodeIndex(app.screen.nodes, TableId)
  if idx >= 0:
    return app.screen.nodes[idx].tableState.selectedRow
  NoRow

proc selectedApp(app: AppManagerGui): tuple[found: bool, app: App] =
  let row = app.retainRow()
  if row >= 0 and int(row) < app.visibleApps.len:
    return (true, app.visibleApps[int(row)])
  (false, App())

proc setRetainedRow(app: var AppManagerGui; row: int32) =
  if TableId in app.retained:
    var st = app.retained[TableId]
    st.selectedRow = row
    app.retained[TableId] = st

proc statusText(app: AppManagerGui): string =
  if app.statusOverride.len > 0:
    result = app.statusOverride
  elif app.loading:
    result = app.tr("status.loading")
  else:
    result = app.i18n.resolvePlural("status.count",
                                    int32(app.visibleApps.len), [], "")

proc presentKinds*(app: AppManagerGui): seq[string] =
  ## Kinds actually present in the loaded list, in canonical order.
  for kind in KINDS:
    for a in app.apps:
      if a.kind == kind:
        result.add kind
        break

proc filterKinds(app: AppManagerGui): seq[string] =
  result = @["all"] & app.presentKinds()

proc rowStrings(app: AppManagerGui; a: App): seq[string] =
  @[(if a.name.len > 0: a.name else: app.tr("unnamed")),
    app.typeLabel(a.kind),
    (if a.detail.len > 0: a.detail else: "-"),
    a.source]

proc cmpCell(sa, sb: string): int =
  cmp(toLower(sa), toLower(sb))

proc sortVisibleApps(app: var AppManagerGui; col: int32; desc: bool) =
  ## Stable insertion sort (lists are a few hundred rows at most), matching
  ## the core table sorter's lowercase cell comparison. Row strings are
  ## built once per sort (not per comparison) and kept as cachedRows for
  ## the widget tree, so rebuilds never re-derive them.
  var rows: seq[seq[string]] = @[]
  for a in app.visibleApps:
    rows.add(app.rowStrings(a))
  let ci = (if rows.len > 0: clamp(int(col), 0, rows[0].high) else: 0)
  var idx: seq[int] = @[]
  for i in 0 ..< app.visibleApps.len:
    idx.add(i)
  for i in 1 ..< idx.len:
    var j = i
    while j > 0:
      var c = cmpCell(rows[idx[j - 1]][ci], rows[idx[j]][ci])
      if desc: c = -c
      if c <= 0: break
      swap(idx[j - 1], idx[j])
      dec j
  let oldApps = app.visibleApps
  let oldRows = rows
  for i, ix in idx:
    app.visibleApps[i] = oldApps[ix]
    rows[i] = oldRows[ix]
  app.cachedRows = rows

proc applyFilter(app: var AppManagerGui) =
  let query = app.searchQuery.strip().toLower()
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
  # Historical default order: name ascending, engine sort indicator on col 0.
  app.sortVisibleApps(0'i32, false)
  app.lastSortCol = 0'i32
  app.lastSortDesc = false
  app.setRetainedRow(NoRow)
  if TableId in app.retained:
    var st = app.retained[TableId]
    st.scrollY = 0.0'f32
    st.sortCol = 0'i32
    st.sortDescending = false
    app.retained[TableId] = st

# ---------------------------------------------------------------------------
# Widget tree: the App Manager screen, purely declarative
# ---------------------------------------------------------------------------

proc brandIconSpec(): IconSpec =
  ## Four-square grid + circled plus, mirroring the old inline-SVG badge.
  let white = Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 255'u8)
  var paths: seq[VectorPathOp] = @[
    iconRect(2.5'f32, 2.5'f32, 7.0'f32, 7.0'f32, false),
    iconRect(14.5'f32, 2.5'f32, 7.0'f32, 7.0'f32, false),
    iconRect(2.5'f32, 14.5'f32, 7.0'f32, 7.0'f32, false),
    iconRect(14.5'f32, 14.5'f32, 7.0'f32, 7.0'f32, false)]
  # Circled plus at bottom-right: dark disc, white ring, teal crosses.
  var discPts: seq[float32] = @[]
  for i in 0 ..< 24:
    let ang = 6.283185307179586'f32 * float32(i) / 24.0'f32
    discPts.add((18.0'f32 + 4.4'f32 * cos(ang)) / 24.0'f32)
    discPts.add((18.0'f32 + 4.4'f32 * sin(ang)) / 24.0'f32)
  paths.add(VectorPathOp(opKind: voPolyline, points: discPts, closed: true,
                         fillColor: colRgb(15, 23, 42),
                         strokeColor: white, strokeWidth: 0.07'f32,
                         strokeCap: 1'i32, strokeJoin: 1'i32))
  paths.add(VectorPathOp(opKind: voPolyline,
                         points: @[18.0'f32 / 24.0'f32, 15.8'f32 / 24.0'f32,
                                   18.0'f32 / 24.0'f32, 20.2'f32 / 24.0'f32],
                         closed: false, fillColor: colRgb(0, 0, 0, 0),
                         strokeColor: colRgb(94, 234, 212),
                         strokeWidth: 0.08'f32, strokeCap: 1'i32,
                         strokeJoin: 1'i32))
  paths.add(VectorPathOp(opKind: voPolyline,
                         points: @[15.8'f32 / 24.0'f32, 18.0'f32 / 24.0'f32,
                                   20.2'f32 / 24.0'f32, 18.0'f32 / 24.0'f32],
                         closed: false, fillColor: colRgb(0, 0, 0, 0),
                         strokeColor: colRgb(94, 234, 212),
                         strokeWidth: 0.08'f32, strokeCap: 1'i32,
                         strokeJoin: 1'i32))
  # NOTE: the icon emitter skips ikNone specs; ikMenu is only a semantic
  # tag here (mirrorRtl is off, so no flipping happens).
  IconSpec(kind: ikMenu, source: iksVector, codepoint: 0'i32, fontRole: 0'i32,
           paths: paths, viewBoxW: 24.0'f32, viewBoxH: 24.0'f32, imageId: "",
           useCurrentColor: false, mirrorRtl: false)

proc brandBadge(app: AppManagerGui): Widget =
  let th = app.theme
  var badge = container(id = "brandBadge", fixedW = 44.0'f32, fixedH = 44.0'f32,
                        radius = 10.0'f32, theme = th,
                        child = align(0.5'f32, 0.5'f32,
                                      icon(id = "brandIcon",
                                           spec = brandIconSpec(),
                                           size = 36.0'f32, theme = th)))
  badge.styleNormal.bgColor = colRgb(124, 58, 237)
  badge.styleNormal.borderColor = colRgb(255, 255, 255, 64)
  badge.styleNormal.borderWidth = 1.0'f32
  badge.styleNormal.gradient = GradientSpec(
    kind: gkLinear, angleDeg: 135.0'f32,
    stops: @[GradientStop(offset: 0.0'f32, color: colRgb(124, 58, 237)),
             GradientStop(offset: 1.0'f32, color: colRgb(13, 148, 136))])
  result = badge

proc maximizeIconSpec(maximized: bool): IconSpec =
  ## Window maximize (single square) / restore (overlapping squares) icon,
  ## modelled on the shapeshifter showcase helper.
  let ops =
    if not maximized:
      @[iconPoly(@[5.0'f32, 5.0'f32, 19.0'f32, 5.0'f32, 19.0'f32, 19.0'f32,
                  5.0'f32, 19.0'f32], closed = true, filled = false)]
    else:
      @[iconPoly(@[5.0'f32, 8.0'f32, 16.0'f32, 8.0'f32, 16.0'f32, 19.0'f32,
                  5.0'f32, 19.0'f32], closed = true, filled = false),
        iconPoly(@[8.0'f32, 8.0'f32, 8.0'f32, 5.0'f32, 19.0'f32, 5.0'f32,
                  19.0'f32, 19.0'f32, 16.0'f32, 16.0'f32, 16.0'f32, 8.0'f32],
                 closed = true, filled = false)]
  IconSpec(kind: ikNone, source: iksVector, codepoint: 0'i32, fontRole: 0'i32,
           paths: ops, viewBoxW: 24.0'f32, viewBoxH: 24.0'f32, imageId: "",
           useCurrentColor: true, mirrorRtl: false)

proc dimStyle(s: var VisualStyle; th: ThemeData) =
  ## Muted face for a disabled button (the engine draws disabled buttons
  ## with their normal styles, so the app dims them itself).
  s.bgColor = th.bgSurface
  s.borderColor = th.border
  s.textColor = th.textMuted

proc dimDisabled(w: var Widget; th: ThemeData) =
  if not w.disabled:
    return
  w.styleNormal.dimStyle(th)
  w.styleHover.dimStyle(th)
  w.styleActive.dimStyle(th)
  w.styleFocus.dimStyle(th)

proc dangerButton(id, text: string; disabled: bool; th: ThemeData): Widget =
  ## Subtle dark-red normal state, saturated red on hover (old .btn-danger).
  var b = button(id = id, text = text, variant = bvDanger,
                 disabled = disabled, fixedW = 104.0'f32, fixedH = 34.0'f32,
                 theme = th)
  b.styleNormal.bgColor = colRgb(59, 28, 34)
  b.styleNormal.borderColor = colRgb(127, 29, 29)
  b.styleNormal.textColor = colRgb(254, 202, 202)
  b.styleHover.bgColor = colRgb(220, 38, 38)
  b.styleHover.borderColor = colRgb(220, 38, 38)
  b.styleHover.textColor = colRgb(255, 255, 255)
  b.styleActive.bgColor = colRgb(185, 28, 28)
  b.styleActive.textColor = colRgb(255, 255, 255)
  result = b

proc dialogWidget(app: AppManagerGui): Widget =
  let th = app.theme
  # NOTE: the dialog title is a child of our own fixed-width column, not
  # dialog(title=...): the title wrapper column dialog() builds stretches
  # its child to the full loose width, which would blow the card up to
  # window width. With title="" the dialog sizes to our 440px column and
  # the root stack centers it.
  if app.dialogMode == dmRename:
    let col = column(id = "renameCol", fixedW = 440.0'f32, gap = 10.0'f32,
                     padding = padAll(20.0'f32), children = @[
      text(id = "renameTitle", text = app.dialogTitle, fontSize = 16.0'f32,
           fontWeight = 700'i32, color = colRgb(241, 245, 249), theme = th),
      text(id = "renamePrompt", text = app.tr("rename.prompt"),
           fixedW = 400.0'f32, fontSize = 13.0'f32,
           color = colRgb(203, 213, 225), theme = th),
      textInput(id = "renameInput", text = app.renameText,
                fixedH = 34.0'f32, theme = th),
      row(id = "renameBtns", gap = 8.0'f32, mainAlign = maaEnd, children = @[
        button(id = "btnRenameOk", text = app.tr("rename.ok"),
               variant = bvPrimary, fixedW = 110.0'f32, fixedH = 34.0'f32,
               theme = th),
        button(id = "btnRenameCancel", text = app.tr("rename.cancel"),
               fixedW = 110.0'f32, fixedH = 34.0'f32, theme = th)])])
    result = dialog(id = RenameModalId, theme = th, child = col)
  else:
    var btns: seq[Widget] = @[]
    if app.dialogMode == dmConfirmRemove:
      btns.add(dangerButton("btnDialogYes", app.tr("dialog.yes"), false, th))
      btns[0].fixedW = 110.0'f32
      btns.add(button(id = "btnDialogNo", text = app.tr("dialog.no"),
                      fixedW = 110.0'f32, fixedH = 34.0'f32, theme = th))
    elif app.dialogMode == dmConfirmUpdate:
      btns.add(dangerButton("btnDialogYes", app.tr("update.replace"), false, th))
      btns[0].fixedW = 110.0'f32
      btns.add(button(id = "btnDialogNo", text = app.tr("dialog.no"),
                      fixedW = 110.0'f32, fixedH = 34.0'f32, theme = th))
    else:
      btns.add(button(id = "btnDialogOk", text = app.tr("dialog.ok"),
                      variant = bvPrimary, fixedW = 110.0'f32,
                      fixedH = 34.0'f32, theme = th))
    let col = column(id = "confirmCol", fixedW = 440.0'f32, gap = 12.0'f32,
                     padding = padAll(20.0'f32), children = @[
      text(id = "dialogTitle", text = app.dialogTitle, fontSize = 16.0'f32,
           fontWeight = 700'i32, color = colRgb(241, 245, 249), theme = th),
      text(id = "dialogBody", text = app.dialogBody, wrapText = true,
           fixedW = 400.0'f32, fixedH = 104.0'f32, fontSize = 13.0'f32,
           color = colRgb(203, 213, 225), overflow = opClip, theme = th),
      row(id = "confirmBtns", gap = 8.0'f32, mainAlign = maaEnd,
          children = btns)])
    result = dialog(id = ConfirmModalId, theme = th, child = col)

proc buildTree*(app: AppManagerGui): Widget =
  let th = app.theme
  let b = app.busy()
  let (found, sel) = app.selectedApp()

  var refreshBtn = button(id = "btnRefresh", text = app.tr("toolbar.refresh"),
                          disabled = b, fixedW = 104.0'f32, fixedH = 34.0'f32,
                          theme = th)
  refreshBtn.dimDisabled(th)
  # Wayland CSD: the shapeshifter Wayland backend asks the compositor for
  # MODE_CLIENT decorations, so the app must draw its own titlebar —
  # min/max/close buttons plus the appBar drag region that moves the
  # window. On X11 the window manager draws its own titlebar, and the
  # plain container header (below) is kept untouched.
  let header =
    if app.showWindowControls:
      let winActions: seq[Widget] = @[
        refreshBtn,
        fallbackIconButton(id = "btnWinMin", kind = ikRemove,
                           semanticLabel = app.tr("window.minimize"),
                           theme = th),
        iconButton(id = "btnWinMax",
                   spec = maximizeIconSpec(app.windowMaximized),
                   semanticLabel = app.tr(
                     if app.windowMaximized: "window.restore"
                     else: "window.maximize"),
                   theme = th),
        buttonWithIcon(id = "btnWinClose", spec = fallbackIconSpec(ikClose),
                       variant = bvDanger, theme = th)]
      appBar(id = "topBar", title = app.tr("app.title"),
             leading = app.brandBadge(), actions = winActions, theme = th)
    else:
      container(
        id = "topBar", bg = th.bgSurface, border = th.border,
        borderWidth = 1.0'f32, fixedH = 54.0'f32,
        padding = padXY(16.0'f32, 5.0'f32), theme = th,
        child = row(id = "headerRow", gap = 10.0'f32, children = @[
          app.brandBadge(),
          text(id = "appTitle", text = app.tr("app.title"), fontSize = 16.0'f32,
               fontWeight = 700'i32, color = th.textMain, fixedW = 180.0'f32,
               theme = th),
          spacer(),
          refreshBtn]))

  var filterLabels: seq[string] = @[]
  var filterIdx = 0'i32
  for i, kind in app.filterKinds():
    filterLabels.add(if kind == "all": app.tr("filter.all")
                     else: app.typeLabel(kind))
    if kind == app.filterKind:
      filterIdx = int32(i)
  let filterBar = container(
    id = "filterBar", bg = th.bgApp, fixedH = 48.0'f32,
    padding = padXY(16.0'f32, 7.0'f32), theme = th,
    child = row(id = "filterRow", gap = 8.0'f32, children = @[
      text(id = "filterLabel", text = app.tr("filter.label"),
           fontSize = 13.0'f32, fontWeight = 600'i32, color = th.textMuted,
           fixedW = 52.0'f32, theme = th),
      select(id = FilterSelectId, options = filterLabels,
             selectedIndex = filterIdx, fixedW = 168.0'f32,
             fixedH = 34.0'f32, theme = th),
      expanded(child = textInput(id = "searchBox", text = app.searchQuery,
                                 placeholder = app.tr("search.placeholder"),
                                 fixedH = 34.0'f32, theme = th))]))

  var cols: seq[TableColSpec] = @[]
  let colKeys = ["col.name", "col.type", "col.detail", "col.source"]
  let colWidths = [300.0'f32, 130.0'f32, 200.0'f32, 370.0'f32]
  for i in 0 ..< colKeys.len:
    cols.add(TableColSpec(title: app.tr(colKeys[i]), width: colWidths[i],
                          align: taLeft, sortable: true))
  var tbl = table(id = TableId, columns = cols, rows = app.cachedRows,
                  headerHeight = 32.0'f32, rowHeight = 36.0'f32,
                  cellPaddingX = 14.0'f32, theme = th)
  tbl.tableSpec.headerBgColor = colRgb(30, 39, 56)
  tbl.tableSpec.headerTextColor = colRgb(230, 236, 245)
  tbl.tableSpec.rowEvenBgColor = colRgb(22, 29, 43)
  tbl.tableSpec.rowOddBgColor = colRgb(18, 25, 38)
  tbl.tableSpec.rowHoverColor = colRgb(29, 37, 54)
  tbl.tableSpec.rowSelectedColor = colRgb(43, 38, 77)
  tbl.tableSpec.gridLineColor = colRgb(30, 38, 54)
  tbl.tableSpec.scrollbarThumbColor = colRgb(143, 156, 181, 115)
  tbl.tableSpec.scrollbarTrackColor = colRgb(15, 20, 30)
  tbl.tableSpec.scrollbarWidth = 12.0'f32
  tbl.tableSpec.scrollbarRadius = 4.0'f32
  let tableArea = expanded(child = container(
    id = "tableWrap", padding = padTRBL(0.0'f32, 16.0'f32, 6.0'f32, 16.0'f32),
    theme = th, child = tbl))

  var openBtn = button(id = "btnOpen", text = app.tr("action.open"),
                       variant = bvPrimary, disabled = b or not found,
                       fixedW = 104.0'f32, fixedH = 34.0'f32, theme = th)
  openBtn.dimDisabled(th)
  var renameBtn = button(id = "btnRename", text = app.tr("action.rename"),
                         disabled = b or not found or sel.kind != "appimage" or
                                    sel.desktop.len == 0,
                         fixedW = 104.0'f32, fixedH = 34.0'f32, theme = th)
  renameBtn.dimDisabled(th)
  var updateBtn = button(id = "btnUpdate", text = app.tr("action.update"),
                         disabled = b or not found or sel.kind != "appimage",
                         fixedW = 104.0'f32, fixedH = 34.0'f32, theme = th)
  updateBtn.dimDisabled(th)
  var removeBtn = dangerButton("btnRemove", app.tr("action.remove"),
                               b or not found, th)
  removeBtn.dimDisabled(th)
  let actionBar = container(
    id = "actionBar", bg = th.bgApp, fixedH = 54.0'f32,
    padding = padXY(16.0'f32, 10.0'f32), theme = th,
    child = row(id = "actionRow", gap = 8.0'f32, children = @[
      spacer(), openBtn, renameBtn, updateBtn, removeBtn]))

  let statusBar = container(
    id = "statusBar", bg = th.bgSurface, border = th.border,
    borderWidth = 1.0'f32, fixedH = 30.0'f32,
    padding = padXY(16.0'f32, 0.0'f32), theme = th,
    child = row(id = "statusRow", children = @[
      text(id = "statusLabel", text = app.statusText(), fontSize = 12.0'f32,
           color = th.textMuted, overflow = opEllipsis,
           fixedW = 600.0'f32, theme = th)]))

  let body = column(id = "appShell", gap = 0.0'f32,
                    children = @[header, filterBar, tableArea, actionBar,
                                 statusBar])
  var rootChildren: seq[Widget] = @[body]
  if app.dialogMode != dmNone:
    # The root stack (align 0.5/0.5) centers the fixed-width dialog card.
    rootChildren.add(app.dialogWidget())
  result = stack(id = "rootStack", alignX = 0.5'f32, alignY = 0.5'f32,
                 children = rootChildren)

# ---------------------------------------------------------------------------
# Reconcile: widget tree -> nodes (with sort fixup second pass)
# ---------------------------------------------------------------------------

proc syncTableSort(app: var AppManagerGui) =
  ## The reconciler gives a freshly emitted table `sortCol = -1`, and it also
  ## resets the retained sort when the row set changes (first load, filter).
  ## The app's own sort state is authoritative for visibleApps order, so put
  ## it back on the retained entry *and* the emitted node: without this the
  ## header caret disappeared after a load and the first click re-selected
  ## ascending instead of flipping to descending.
  if app.lastSortCol < 0'i32:
    return
  let idx = findNodeIndex(app.screen.nodes, TableId)
  if idx >= 0:
    if app.screen.nodes[idx].tableState.sortCol != app.lastSortCol:
      app.screen.nodes[idx].tableState.sortCol = app.lastSortCol
    if app.screen.nodes[idx].tableState.sortDescending != app.lastSortDesc:
      app.screen.nodes[idx].tableState.sortDescending = app.lastSortDesc
  if TableId in app.retained:
    var st = app.retained[TableId]
    if st.sortCol != app.lastSortCol or st.sortDescending != app.lastSortDesc:
      st.sortCol = app.lastSortCol
      st.sortDescending = app.lastSortDesc
      app.retained[TableId] = st

proc applySortFixup(app: var AppManagerGui) =
  if TableId in app.retained:
    var st = app.retained[TableId]
    st.sortCol = app.fixupSortCol
    st.sortDescending = app.fixupSortDesc
    st.selectedRow = app.fixupSelectedRow
    st.scrollY = app.fixupScrollY
    app.retained[TableId] = st
  app.sortFixupActive = false

proc rebuild*(app: var AppManagerGui) =
  inc app.rebuildCount
  if app.selectResetPending:
    if FilterSelectId in app.retained:
      app.retained.del(FilterSelectId)
    app.selectResetPending = false
  for pass in 0 .. 1:
    let tree = app.buildTree()
    reconcileAndLayout(tree, app.winW, app.winH, app.retained,
                       app.screen.nodes, app.input, app.scratchEvents,
                       app.measure, store = app.i18n, theme = app.theme,
                       metrics = app.metrics)
    app.screen.backgroundColor = app.theme.bgApp
    app.screen.refW1 = app.winW
    app.screen.refH1 = app.winH
    app.overlays = initOverlays(app.screen)
    if app.overlays.openIds != app.prevOpenIds:
      app.animator = initAnimator(app.screen, app.overlays.openIds)
      app.prevOpenIds = app.overlays.openIds
    if not app.sortFixupActive:
      break
    app.applySortFixup()
  app.syncTableSort()
  app.dirty = false

# ---------------------------------------------------------------------------
# Init / layout / draw
# ---------------------------------------------------------------------------

proc initAppManager*(app: var AppManagerGui; enJson, ptJson: string;
                     measure: TextMeasurer;
                     metrics: TextMetricsMeasurer = nil;
                     persistedFilter = "") =
  ## Fills `app` in place (no large-object return).
  app.measure = measure
  app.metrics = metrics
  app.theme = appTheme()
  app.i18n = initI18nStore(fallbackLocale = "en-US", activeLocale = "en-US")
  app.i18n.registerCatalog(parseLocaleCatalog(enJson))
  app.i18n.registerCatalog(parseLocaleCatalog(ptJson))
  app.screen = ScreenIR(schemaVersion: "1.0.0", screenId: "appManager",
                        title: app.tr("app.title"),
                        backgroundColor: app.theme.bgApp, fontFamily: "Ubuntu",
                        refW1: InitialW, refH1: InitialH,
                        minWindowW: MinWindowW, minWindowH: MinWindowH,
                        nodes: @[])
  app.input = UiInputState(hoveredId: "", activeId: "", focusedId: "",
                           caretBlinkTimer: 0.0'f32, caretVisible: false)
  app.retained = initRetainedStore()
  app.apps = @[]
  app.visibleApps = @[]
  app.loaded = false
  app.loading = false
  app.removing = false
  app.updating = false
  app.updateNewPath = ""
  app.showWindowControls = false
  app.windowMaximized = false
  app.filterKind = (if persistedFilter.len > 0: persistedFilter
                    else: loadFilterKind())
  app.searchQuery = ""
  app.renameText = ""
  app.statusOverride = ""
  app.dialogMode = dmNone
  app.dialogTitle = ""
  app.dialogBody = ""
  app.pendingApp = App()
  app.effects = @[]
  app.events = newSeqOfCap[UiEvent](24)
  app.scratchEvents = newSeqOfCap[UiEvent](8)
  app.cmds = newSeqOfCap[DrawCmd](384)
  app.lastClickRow = NoRow
  app.lastClickAge = 1.0'f32
  app.lastSortCol = 0'i32
  app.lastSortDesc = false
  app.sortFixupActive = false
  app.selectResetPending = false
  app.prevOpenIds = @[]
  app.overlays = OverlayState(openIds: @[])
  app.animator = AnimatorState()
  app.winW = InitialW
  app.winH = InitialH
  app.applyFilter()
  app.rebuild()

proc layoutMain*(app: var AppManagerGui; winW, winH: float32) =
  app.winW = max(320.0'f32, winW)
  app.winH = max(240.0'f32, winH)
  app.rebuild()

proc windowTitle*(app: AppManagerGui): string =
  let t = app.tr("app.title")
  if t.len > 0: t else: app.screen.title

proc buildDrawPasses*(app: var AppManagerGui) =
  buildFrameDrawCmds(app.screen, app.input, initTable[string, seq[string]](),
                     app.animator, app.overlays, app.measure, app.cmds,
                     app.winW, app.winH)

# ---------------------------------------------------------------------------
# Data arrival / completion (called by the platform loop)
# ---------------------------------------------------------------------------

proc beginLoad*(app: var AppManagerGui) =
  if app.busy():
    return
  app.loading = true
  app.statusOverride = ""
  app.effects.add(GuiEffect(kind: ekLoad))
  app.dirty = true

proc onAppsLoaded*(app: var AppManagerGui; apps: seq[App]) =
  app.apps = apps
  app.loaded = true
  app.loading = false
  app.statusOverride = ""
  if app.filterKind notin app.filterKinds():
    app.filterKind = "all"
  app.selectResetPending = true
  app.applyFilter()
  app.dirty = true

proc onRemoveFinished*(app: var AppManagerGui) =
  app.removing = false
  app.statusOverride = ""
  app.dirty = true

proc onUpdateFinished*(app: var AppManagerGui) =
  app.updating = false
  app.updateNewPath = ""
  app.statusOverride = ""
  app.dirty = true

proc setStatusOverride*(app: var AppManagerGui; text: string) =
  app.statusOverride = text
  app.dirty = true

# ---------------------------------------------------------------------------
# Dialogs
# ---------------------------------------------------------------------------

proc closeDialog(app: var AppManagerGui) =
  app.dialogMode = dmNone
  app.updateNewPath = ""
  app.dirty = true

proc showMessageDialog(app: var AppManagerGui; title, body: string) =
  app.dialogMode = dmMessage
  app.dialogTitle = title
  app.dialogBody = body
  app.dirty = true

proc fieldOf(fields: seq[(string, string)]; key: string): string =
  for (k, v) in fields:
    if k == key:
      return v
  ""

proc showActionError*(app: var AppManagerGui; code: string;
                      fields: seq[(string, string)] = @[]) =
  ## Maps a backend error code to a localized modal.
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
  of "update_invalid_file":
    body = app.tr("err.updateInvalidFile", [("path", fieldOf(fields, "path"))])
  of "update_same_file":
    body = app.tr("err.updateSameFile", [("path", fieldOf(fields, "path"))])
  of "update_picker_unavailable":
    body = app.tr("err.updatePickerUnavailable", [("err", errText)])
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
  app.dialogTitle = app.tr("confirm.title")
  app.dialogBody = app.confirmMessage(sel)
  app.dirty = true

proc requestRename(app: var AppManagerGui) =
  let (found, sel) = app.selectedApp()
  if not found or sel.kind != "appimage" or sel.desktop.len == 0:
    return
  app.pendingApp = sel
  app.dialogMode = dmRename
  app.dialogTitle = app.tr("rename.title")
  app.dialogBody = ""
  app.renameText = sel.name
  app.input.focusedId = "renameInput"
  app.dirty = true

proc confirmDialogYes(app: var AppManagerGui) =
  if app.dialogMode == dmConfirmUpdate:
    let target = app.pendingApp
    let newPath = app.updateNewPath
    app.closeDialog()
    if newPath.len > 0:
      app.updating = true
      app.statusOverride = app.tr("status.updating", [("name", target.name)])
      app.effects.add(GuiEffect(kind: ekReplaceAppImage, app: target,
                                newPath: newPath))
      app.dirty = true
    return
  if app.dialogMode != dmConfirmRemove:
    return
  let target = app.pendingApp
  app.closeDialog()
  app.removing = true
  app.statusOverride = app.tr("status.removing", [("name", target.name)])
  app.effects.add(GuiEffect(kind: ekRemove, app: target))
  app.dirty = true

proc requestUpdate(app: var AppManagerGui) =
  ## The platform loop opens the native file picker (this module never
  ## spawns processes); the picked path returns via onUpdateFilePicked.
  let (found, sel) = app.selectedApp()
  if not found or sel.kind != "appimage" or sel.path.len == 0:
    return
  app.pendingApp = sel
  app.effects.add(GuiEffect(kind: ekPickUpdateFile, app: sel))

proc onUpdatePickCancelled*(app: var AppManagerGui) =
  app.updateNewPath = ""
  app.dirty = true

proc onUpdateFilePicked*(app: var AppManagerGui; newPath: string) =
  ## Called by the platform loop with the file the user picked.
  if newPath.len == 0:
    app.onUpdatePickCancelled()
    return
  app.updateNewPath = newPath
  app.dialogMode = dmConfirmUpdate
  app.dialogTitle = app.tr("update.confirmTitle")
  app.dialogBody = app.tr("update.confirmBody", [
    ("oldName", app.pendingApp.name), ("oldPath", app.pendingApp.path),
    ("newName", extractFilename(newPath)), ("newPath", newPath)])
  app.dirty = true

proc submitRename(app: var AppManagerGui) =
  if app.dialogMode != dmRename:
    return
  let newName = app.renameText.strip()
  let target = app.pendingApp
  app.closeDialog()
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
  app.selectResetPending = true
  app.applyFilter()
  app.dirty = true

# ---------------------------------------------------------------------------
# Per-frame step
# ---------------------------------------------------------------------------

proc ensureRowVisible(app: var AppManagerGui; row: int32) =
  let idx = findNodeIndex(app.screen.nodes, TableId)
  if idx < 0 or TableId notin app.retained:
    return
  let node = app.screen.nodes[idx]
  let rowH = max(16.0'f32, node.table.rowHeight)
  let hdrH = max(20.0'f32, node.table.headerHeight)
  let bodyH = max(1.0'f32, node.rect.h - hdrH)
  var scrollY = app.retained[TableId].scrollY
  let top = float32(row) * rowH
  if top < scrollY:
    scrollY = top
  elif top + rowH > scrollY + bodyH:
    scrollY = top + rowH - bodyH
  var st = app.retained[TableId]
  st.scrollY = scrollY
  app.retained[TableId] = st

proc moveSelection(app: var AppManagerGui; delta: int32) =
  if app.visibleApps.len == 0:
    return
  let cur = app.retainRow()
  let count = int32(app.visibleApps.len)
  var next: int32
  if cur == NoRow:
    next = (if delta >= 0: 0'i32 else: count - 1'i32)
  else:
    next = clamp(cur + delta, 0'i32, count - 1'i32)
  if next != cur:
    app.setRetainedRow(next)
    app.ensureRowVisible(next)
    app.dirty = true

proc handleClick(app: var AppManagerGui; targetId: string) =
  case targetId
  of "btnRefresh":
    app.beginLoad()
  of "btnOpen":
    app.openSelected()
  of "btnRename":
    app.requestRename()
  of "btnUpdate":
    app.requestUpdate()
  of "btnWinMin":
    app.effects.add(GuiEffect(kind: ekMinimize))
  of "btnWinMax":
    app.windowMaximized = not app.windowMaximized
    app.effects.add(GuiEffect(kind: ekToggleMaximize))
    app.dirty = true
  of "btnWinClose":
    app.effects.add(GuiEffect(kind: ekCloseWindow))
  of "btnRemove":
    app.requestRemove()
  of "btnDialogYes":
    app.confirmDialogYes()
  of "btnDialogNo", "btnDialogOk":
    app.closeDialog()
  of "btnRenameOk":
    app.submitRename()
  of "btnRenameCancel":
    app.closeDialog()
  else:
    discard

proc handleEvent(app: var AppManagerGui; ev: UiEvent) =
  case ev.kind
  of evClick:
    app.handleClick(ev.targetId)
  of evChange:
    if ev.targetId == FilterSelectId:
      let kinds = app.filterKinds()
      if ev.rowIndex >= 0 and int(ev.rowIndex) < kinds.len:
        app.setFilterKind(kinds[int(ev.rowIndex)])
    # searchBox/renameInput text changes are synced from the nodes in
    # stepFrame (covers backspace and direct node edits too).
  of evListSelect:
    if ev.targetId == TableId:
      app.dirty = true
      if ev.rowIndex >= 0 and ev.rowIndex == app.lastClickRow and
          app.lastClickAge < 0.42'f32:
        app.lastClickAge = 1.0'f32
        app.openSelected()
      else:
        app.lastClickRow = ev.rowIndex
        app.lastClickAge = 0.0'f32
  of evSubmit:
    if ev.targetId == "searchBox":
      if app.visibleApps.len > 0:
        app.setRetainedRow(0'i32)
        app.dirty = true
    elif ev.targetId == "renameInput":
      app.submitRename()
  of evOverlayClose:
    if ev.targetId == ConfirmModalId and
        app.dialogMode in {dmConfirmRemove, dmConfirmUpdate, dmMessage}:
      app.dialogMode = dmNone
      app.dirty = true
    elif ev.targetId == RenameModalId and app.dialogMode == dmRename:
      app.dialogMode = dmNone
      app.dirty = true
  of evMouseEnter, evMouseLeave, evFocus, evBlur, evOverlayOpen, evLinkClick,
     evTap, evDoubleTap, evLongPress, evPanStart, evPanUpdate, evPanEnd,
     evScaleUpdate, evPointerMove, evPointerCancel:
    discard

proc modalOpen(app: AppManagerGui): bool =
  app.dialogMode != dmNone

proc selectPopupOpen(app: AppManagerGui): bool =
  let idx = findNodeIndex(app.screen.nodes, FilterSelectId)
  idx >= 0 and app.screen.nodes[idx].form.open

proc stepFrame*(app: var AppManagerGui; keyEv: TextInputEvent;
                clipboard: ClipboardOps; dt: float32): bool =
  app.events.setLen(0)
  app.scratchEvents.setLen(0)
  # NOTE: app.dirty is not reset here: external callers (beginLoad,
  # showActionError, onAppsLoaded) may have marked the tree dirty since
  # the last frame; rebuild() clears the flag once it has run.
  let prevHov = app.input.hoveredId
  let prevCaret = app.input.caretVisible
  let hadInput = app.input.mouseJustPressed or app.input.mouseJustReleased or
                 app.input.wheelDeltaY != 0.0'f32 or
                 keyEv.keyAction != kaNone or keyEv.textInput.len > 0
  # Capture the selected app before the core step: a header sort reorders
  # the core rows in place, and the mirror below must follow the same app.
  var preSelKey = ""
  var preSelFound = false
  let preRow = app.retainRow()
  if preRow >= 0 and int(preRow) < app.visibleApps.len:
    preSelFound = true
    preSelKey = appKey(app.visibleApps[int(preRow)])
  let popupWasOpen = app.selectPopupOpen()

  let stepped = stepCoreFrameWithOverlays(
      app.screen, app.overlays, app.animator, app.input, keyEv, clipboard,
      dt, app.measure, app.winH, app.events)
  syncRetainedState(app.screen.nodes, app.retained, app.input.hoveredId, dt)
  stepAnimations(app.animator, app.screen, app.input, app.overlays.openIds, dt)

  # Sync text inputs back into state; search edits re-filter immediately.
  let searchIdx = findNodeIndex(app.screen.nodes, "searchBox")
  if searchIdx >= 0 and app.screen.nodes[searchIdx].text != app.searchQuery:
    app.searchQuery = app.screen.nodes[searchIdx].text
    app.statusOverride = ""
    app.applyFilter()
    app.dirty = true
  let renameIdx = findNodeIndex(app.screen.nodes, "renameInput")
  if renameIdx >= 0:
    app.renameText = app.screen.nodes[renameIdx].text

  # Mirror a header sort from the retained table state into visibleApps.
  if TableId in app.retained:
    let st = app.retained[TableId]
    if st.sortCol >= 0'i32 and
        (st.sortCol != app.lastSortCol or
         st.sortDescending != app.lastSortDesc):
      app.sortVisibleApps(st.sortCol, st.sortDescending)
      app.fixupSortCol = st.sortCol
      app.fixupSortDesc = st.sortDescending
      app.fixupScrollY = st.scrollY
      app.fixupSelectedRow = NoRow
      if preSelFound:
        for i, a in app.visibleApps:
          if appKey(a) == preSelKey:
            app.fixupSelectedRow = int32(i)
            break
      app.sortFixupActive = true
      app.lastSortCol = st.sortCol
      app.lastSortDesc = st.sortDescending
      app.dirty = true

  # Enter activates the open dialog's default action (buttons keep their
  # own Enter handling via focus navigation).
  if app.modalOpen() and keyEv.keyAction == kaEnter and
      app.input.focusedId != "renameInput" and
      not stepped.navHandled and not stepped.consumedOverlay:
    case app.dialogMode
    of dmConfirmRemove, dmConfirmUpdate:
      app.confirmDialogYes()
    of dmMessage:
      app.closeDialog()
    of dmRename:
      app.submitRename()
    of dmNone:
      discard

  # Table keyboard navigation (app-level, like the previous UI).
  let textFocused = app.input.focusedId in ["searchBox", "renameInput"]
  if not app.modalOpen() and not popupWasOpen and not textFocused and
      not stepped.consumedOverlay:
    case keyEv.keyAction
    of kaDown:
      app.moveSelection(1'i32)
    of kaUp:
      app.moveSelection(-1'i32)
    of kaEnter:
      if not stepped.navHandled:
        app.openSelected()
    else:
      discard

  var i = 0
  while i < app.events.len:
    app.handleEvent(app.events[i])
    inc i

  app.lastClickAge += dt

  # Rebuild the widget tree only when application state that the tree
  # depends on changed (app.dirty: filter/search text, selection, sort,
  # dialogs, busy/status). Pure input feedback that the core already
  # applied to the emitted nodes in place — table wheel/drag scroll,
  # hover, caret/selection, focus rings, popup open/close — is redrawn
  # from those nodes without a rebuild. This keeps heap churn (and the
  # ORC arena high-water mark) down during scrolling/typing.
  let treeDirty = app.dirty
  if treeDirty:
    app.rebuild()

  result = hadInput or treeDirty or app.events.len > 0 or
           app.input.caretVisible != prevCaret or
           app.input.hoveredId != prevHov or
           hasActiveAnimations(app.animator)
