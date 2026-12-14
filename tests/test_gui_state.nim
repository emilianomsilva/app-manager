## Headless tests for gui_state: filter/search, selection enable matrix,
## dialogs, effects, locale detection, settings persistence. No display.
## The UI under test is the shapeshifter widget tree built by buildTree and
## reconciled into nodes by the widget layer; interactions go through the
## real core frame step (interaction/text/forms/table/overlays).

import std/[algorithm, os, sequtils, strutils, unicode]
import contracts/[events, i18n_types, nodes]
import core/interaction
import core/widgets_forms
import gui_state
import collectors
import actions

const RootDir = parentDir(parentDir(currentSourcePath()))

let measure: TextMeasurer =
  proc (text: string; fontSize: float32; weight: int32;
        mono: bool = false): float32 {.closure, gcsafe, raises: [].} =
    float32(text.runeLen) * fontSize * 0.5'f32

proc noClipboard(): ClipboardOps =
  ClipboardOps(
    getText: proc (): string {.closure, gcsafe, raises: [].} = "",
    setText: proc (text: string) {.closure, gcsafe, raises: [].} = discard)

proc sampleApps(): seq[App] =
  @[
    App(kind: "apt", name: "Firefox", detail: "133.0.3", source: "apt",
        path: "/usr/bin/firefox"),
    App(kind: "apt", name: "Ação Tools", detail: "1.0", source: "apt",
        path: "/usr/bin/acao"),
    App(kind: "snap", name: "Code", detail: "1.96.2", source: "snap",
        path: "/snap/code"),
    App(kind: "appimage", name: "Kdenlive", detail: "", source: "/home/u/Applications",
        path: "/home/u/Applications/Kdenlive.AppImage",
        desktop: "/home/u/.local/share/applications/appimagekit_x.desktop"),
    App(kind: "appimage", name: "RawImage", detail: "", source: "/opt",
        path: "/opt/RawImage.AppImage"),
    App(kind: "manual", name: "mytool", detail: "local/curl",
        source: "/home/u/.local/bin", path: "/home/u/.local/bin/mytool")]

proc loadSampleData(app: var AppManagerGui) =
  app.layoutMain(980.0'f32, 560.0'f32)
  app.onAppsLoaded(sampleApps())
  app.rebuild()

proc nodeById(app: AppManagerGui; id: string): InteractiveNode =
  let idx = findNodeIndex(app.screen.nodes, id)
  doAssert idx >= 0, "missing node " & id
  app.screen.nodes[idx]

proc step(app: var AppManagerGui; dt = 0.016'f32) =
  discard app.stepFrame(TextInputEvent(), noClipboard(), dt)

proc settle(app: var AppManagerGui; frames = 8) =
  ## Let overlay open animations progress past the visibility threshold.
  for _ in 0 ..< frames:
    app.step()

proc clickAt(app: var AppManagerGui; x, y: float32) =
  app.input.mouseX = x
  app.input.mouseY = y
  app.input.mouseJustPressed = true
  app.input.mouseDown = true
  app.step()
  app.input.mouseJustPressed = false
  app.input.mouseJustReleased = true
  app.step()
  app.input.mouseJustReleased = false
  app.input.mouseDown = false

proc clickNode(app: var AppManagerGui; id: string) =
  let n = app.nodeById(id)
  clickAt(app, n.rect.x + n.rect.w * 0.5'f32, n.rect.y + n.rect.h * 0.5'f32)

proc clickRow(app: var AppManagerGui; row: int) =
  let t = app.nodeById("appsTable")
  let y = t.rect.y + t.table.headerHeight +
          (float32(row) + 0.5'f32) * t.table.rowHeight
  clickAt(app, t.rect.x + 40.0'f32, y)

proc drainKinds(app: var AppManagerGui): seq[EffectKind] =
  result = app.effects.mapIt(it.kind)
  app.effects.setLen(0)

proc hasEffect(app: AppManagerGui; kind: EffectKind): bool =
  app.effects.anyIt(it.kind == kind)

var passed = 0
proc check(cond: bool; msg: string) =
  doAssert cond, msg
  inc passed
  echo "ok - ", msg

# Fake HOME/XDG so filter persistence stays inside a temp dir.
let tmpRoot = getTempDir() / "app_manager_gui_test"
if dirExists(tmpRoot):
  removeDir(tmpRoot)
createDir(tmpRoot / "config")
putEnv("HOME", tmpRoot)
putEnv("XDG_CONFIG_HOME", tmpRoot / "config")
putEnv("LC_ALL", "en-US")

# --- pure helpers ------------------------------------------------------------
check(detectLocaleFrom(["pt_BR"]) == "pt-BR", "locale pt_BR -> pt-BR")
check(detectLocaleFrom(["", "pt-PT"]) == "pt-BR", "locale fallback chain")
check(detectLocaleFrom(["C.UTF-8"]) == "en-US", "locale C -> en-US")
check(detectLocaleFrom([]) == "en-US", "locale empty -> en-US")
check(parseFilterSetting("filter=snap\n") == "snap", "settings parse snap")
check(parseFilterSetting("garbage\n") == "all", "settings parse fallback")
check(parseFilterSetting("filter=bogus\n") == "all", "settings parse bogus kind")

# --- load + initial state ------------------------------------------------------
var gui: AppManagerGui
gui.initAppManager(
  readFile(RootDir / "locales" / "en-US.json"),
  readFile(RootDir / "locales" / "pt-BR.json"),
  measure,
  persistedFilter = "all")
gui.loadSampleData()
check(gui.visibleApps.len == 6, "all apps visible after load")
check(gui.visibleApps[0].name == "Ação Tools",
      "sorted by name ascending, UTF-8 preserved")
check(gui.nodeById("statusLabel").displayText == "6 applications",
      "status shows plural count")
check(gui.nodeById("btnOpen").disabled, "open disabled with no selection")
check(not gui.nodeById("btnRefresh").disabled, "refresh enabled after load")
check(gui.nodeById("btnRename").disabled, "rename disabled with no selection")

# --- widget tree shape (100% widgets, no baked nodes) ---------------------------
check(gui.nodeById("appsTable").kind == nkTable, "appsTable is a table widget")
check(gui.nodeById("selFilter").kind == nkSelect, "selFilter is a select widget")
check(gui.nodeById("searchBox").kind == nkTextInput, "searchBox is a text input")
check(gui.nodeById("btnOpen").kind == nkButton, "btnOpen is a button widget")
check(gui.nodeById("appsTable").rect.w > 800.0'f32 and
      gui.nodeById("appsTable").rect.x >= 16.0'f32,
      "table fills the window width inside its padding")
check(gui.nodeById("btnRemove").rect.y > gui.nodeById("appsTable").rect.y,
      "action buttons are laid out below the table")
check(gui.cachedRows.len == 6 and gui.cachedRows[0][0] == gui.visibleApps[0].name,
      "cached table rows match visible apps")

# --- selection + enable matrix ---------------------------------------------------
# Sorted order: Ação Tools(apt), Code(snap), Firefox(apt), Kdenlive(appimage+desktop),
# mytool(manual), RawImage(appimage)
gui.clickRow(3) # Kdenlive
check(not gui.nodeById("btnOpen").disabled, "open enabled after selection")
check(not gui.nodeById("btnRename").disabled, "rename enabled for integrated AppImage")
check(not gui.nodeById("btnUpdate").disabled, "update enabled for AppImage")
check(not gui.nodeById("btnRemove").disabled, "remove enabled after selection")

gui.clickRow(5) # RawImage, no desktop file
check(gui.nodeById("btnRename").disabled, "rename disabled without desktop file")
check(not gui.nodeById("btnUpdate").disabled, "update enabled for raw AppImage")

gui.clickRow(0) # Ação Tools (apt)
check(gui.nodeById("btnRename").disabled, "rename disabled for apt")
check(gui.nodeById("btnUpdate").disabled, "update disabled for apt")

# --- double-click opens ---------------------------------------------------------
gui.effects.setLen(0)
gui.clickRow(0)
gui.clickRow(0)
check(gui.hasEffect(ekOpen), "double-click emits open effect")

# --- keyboard navigation ---------------------------------------------------------
gui.effects.setLen(0)
discard gui.stepFrame(TextInputEvent(keyAction: kaDown), noClipboard(),
                      0.016'f32)
check(gui.nodeById("appsTable").tableState.selectedRow == 1'i32,
      "Down arrow moves selection")
discard gui.stepFrame(TextInputEvent(keyAction: kaUp), noClipboard(),
                      0.016'f32)
check(gui.nodeById("appsTable").tableState.selectedRow == 0'i32,
      "Up arrow moves selection")

# --- rebuild discipline: scroll is in-place, typing rebuilds -----------------------
let rcBeforeWheel = gui.rebuildCount
gui.input.wheelDeltaY = 3.0'f32
gui.step()
gui.input.wheelDeltaY = 0.0'f32
check(gui.rebuildCount == rcBeforeWheel,
      "wheel scroll does not rebuild the widget tree")

# --- filter dropdown: only kinds present on this machine ---------------------------
check(gui.nodeById("selFilter").form.options ==
      @["All", "APT", "SNAP", "APPIMAGE", "MANUAL"],
      "dropdown lists All + present kinds only (no FLATPAK)")
check(gui.nodeById("selFilter").form.selectedIndex == 0'i32,
      "dropdown starts on All")

proc chooseFilterOption(gui: var AppManagerGui; idx: int) =
  gui.clickNode("selFilter")
  doAssert gui.nodeById("selFilter").form.open, "dropdown popup opened"
  let sel = gui.nodeById("selFilter")
  let popY = sel.rect.y + sel.rect.h + 4.0'f32
  gui.clickAt(sel.rect.x + 20.0'f32,
              popY + float32(idx) * OptionRowHeight + OptionRowHeight * 0.5'f32)

# Options: 0=All 1=APT 2=SNAP 3=APPIMAGE 4=MANUAL
gui.chooseFilterOption(2)
check(gui.filterKind == "snap", "dropdown SNAP applies snap filter")
check(gui.visibleApps.len == 1 and gui.visibleApps[0].name == "Code",
      "snap filter shows snap only")
check(gui.nodeById("statusLabel").displayText == "1 application",
      "status shows singular count")
check(gui.nodeById("selFilter").form.selectedIndex == 2'i32,
      "dropdown selection syncs to SNAP")
let saved = readFile(settingsPath())
check(parseFilterSetting(saved) == "snap", "filter persisted to settings file")
gui.chooseFilterOption(0)
check(gui.visibleApps.len == 6, "dropdown All restores full list")

# Persisted kind that does not exist on this machine falls back to All.
var gui2: AppManagerGui
gui2.initAppManager(
  readFile(RootDir / "locales" / "en-US.json"),
  readFile(RootDir / "locales" / "pt-BR.json"),
  measure,
  persistedFilter = "flatpak")
gui2.loadSampleData()
check(gui2.filterKind == "all",
      "persisted FLATPAK filter falls back to All when absent")
check("FLATPAK" notin gui2.nodeById("selFilter").form.options,
      "absent kind not offered in dropdown")

# --- search typing (UTF-8) ----------------------------------------------------------
let sIdx = findNodeIndex(gui.screen.nodes, "searchBox")
gui.screen.nodes[sIdx].text = ""
gui.input.focusedId = "searchBox"
for ch in ["f", "i", "r"]:
  discard gui.stepFrame(TextInputEvent(textInput: ch), noClipboard(),
                        0.016'f32)
check(gui.visibleApps.len == 1 and gui.visibleApps[0].name == "Firefox",
      "typing 'fir' filters to Firefox")
gui.input.focusedId = "searchBox"
gui.screen.nodes[sIdx].text = ""
gui.screen.nodes[sIdx].caretRuneIdx = 0'i32
gui.screen.nodes[sIdx].selectionAnchor = 0'i32
for ch in ["a", "ç", "ã", "o"]:
  discard gui.stepFrame(TextInputEvent(textInput: ch), noClipboard(),
                        0.016'f32)
gui.input.focusedId = ""
check(gui.visibleApps.len == 1 and gui.visibleApps[0].name == "Ação Tools",
      "lowercase accented search matches accented name")
gui.input.focusedId = "searchBox"
for _ in 0 ..< 4:
  discard gui.stepFrame(TextInputEvent(keyAction: kaBackspace), noClipboard(),
                        0.016'f32)
gui.input.focusedId = ""
check(gui.visibleApps.len == 6, "clearing search restores full list")

let rcBeforeType = gui.rebuildCount
gui.input.focusedId = "searchBox"
discard gui.stepFrame(TextInputEvent(textInput: "x"), noClipboard(), 0.016'f32)
check(gui.rebuildCount > rcBeforeType, "typing in search rebuilds the tree")
discard gui.stepFrame(TextInputEvent(keyAction: kaBackspace), noClipboard(),
                      0.016'f32)
gui.input.focusedId = ""

# --- remove dialog: cancel then confirm ---------------------------------------------
discard drainKinds(gui)
gui.clickRow(2) # Firefox (sorted: Ação, Code, Firefox, ...)
gui.clickNode("btnRemove")
check(gui.dialogMode == dmConfirmRemove, "remove opens confirm dialog")
check("confirmModal" in gui.overlays.openIds, "confirm modal is open")
gui.settle()
check("pkexec" in gui.nodeById("dialogBody").displayText and
      "remove" in gui.nodeById("dialogBody").displayText,
      "confirm body shows native remove command")
gui.clickNode("btnDialogNo")
check(gui.dialogMode == dmNone, "No closes confirm dialog")
check(not gui.hasEffect(ekRemove), "No emits no remove effect")
check(findNodeIndex(gui.screen.nodes, "confirmModal") < 0,
      "dialog leaves the widget tree after close")

gui.clickRow(2)
gui.clickNode("btnRemove")
gui.clickNode("btnDialogYes")
check(gui.hasEffect(ekRemove), "Yes emits remove effect")
check(gui.effects[0].app.name == "Firefox", "remove effect targets Firefox")
check(gui.removing, "removing flag set while removal runs")
gui.onRemoveFinished()
check(not gui.removing, "removing flag cleared on finish")
discard drainKinds(gui)

# --- rename dialog ---------------------------------------------------------------------
gui.clickRow(3)
gui.clickNode("btnRename")
check(gui.dialogMode == dmRename, "rename opens rename dialog")
gui.settle()
check(gui.nodeById("renameInput").text == "Kdenlive",
      "rename input prefilled with app name")
let rIdx = findNodeIndex(gui.screen.nodes, "renameInput")
gui.screen.nodes[rIdx].text = "  Kdenlive LTS  "
gui.clickNode("btnRenameOk")
check(gui.hasEffect(ekRename), "rename OK emits rename effect")
check(gui.effects[0].newName == "Kdenlive LTS", "rename effect carries trimmed name")
discard drainKinds(gui)

# --- error dialog mapping ---------------------------------------------------------------
gui.showActionError("not_found", @[("path", "/missing/app")])
gui.rebuild()
check(gui.dialogMode == dmMessage, "error opens message dialog")
check("/missing/app" in gui.nodeById("dialogBody").displayText,
      "error body carries path")
check(findNodeIndex(gui.screen.nodes, "btnDialogOk") >= 0,
      "error dialog shows OK")
check(findNodeIndex(gui.screen.nodes, "btnDialogYes") < 0,
      "error dialog hides Yes")
gui.settle()
gui.clickNode("btnDialogOk")
check(gui.dialogMode == dmNone, "OK closes error dialog")

# --- English-only UI (no locale toggles; pt-BR catalog retained in tree) -----------------
check(findNodeIndex(gui.screen.nodes, "btnLangEn") < 0 and
      findNodeIndex(gui.screen.nodes, "btnLangPt") < 0,
      "no language toggle buttons in the UI")
putEnv("LC_ALL", "pt_BR.UTF-8")
var gui3: AppManagerGui
gui3.initAppManager(
  readFile(RootDir / "locales" / "en-US.json"),
  readFile(RootDir / "locales" / "pt-BR.json"),
  measure,
  persistedFilter = "all")
gui3.loadSampleData()
check(gui3.i18n.activeLocale == "en-US",
      "UI stays English even under a pt_BR locale env")
check(gui3.nodeById("appTitle").displayText == "App Manager",
      "title rendered in English")
putEnv("LC_ALL", "en-US")

# --- header sort mirrors into visibleApps ---------------------------------------------------
let before = gui.visibleApps.mapIt(it.name)
let tIdx2 = findNodeIndex(gui.screen.nodes, "appsTable")
let tNode = gui.screen.nodes[tIdx2]
check(gui.nodeById("appsTable").tableState.sortCol == 0'i32 and
      not gui.nodeById("appsTable").tableState.sortDescending,
      "load keeps the name-ascending sort indicator on the table")
clickAt(gui, tNode.rect.x + 40.0'f32, tNode.rect.y + 16.0'f32)
let after = gui.visibleApps.mapIt(it.name)
check(after != before, "header click changes visible order")
var desc = after
desc.sort(proc (a, b: string): int = cmp(b.toLowerAscii(), a.toLowerAscii()))
check(after == desc, "header click sorts descending (engine flips first)")
check(gui.cachedRows[0][0] == gui.visibleApps[0].name,
      "cached rows follow the mirrored sort order")

# --- AppImage update: pick -> confirm -> replace effect ------------------------------
discard drainKinds(gui)
var kdenliveRow = -1
for i, a in gui.visibleApps:
  if a.name == "Kdenlive":
    kdenliveRow = i
check(kdenliveRow >= 0, "Kdenlive present in visible apps")
gui.clickRow(kdenliveRow)
gui.clickNode("btnUpdate")
check(gui.hasEffect(ekPickUpdateFile), "Update asks platform loop to pick a file")
check(gui.dialogMode == dmNone, "no confirm dialog before a file is picked")
discard drainKinds(gui)
gui.onUpdatePickCancelled()
check(gui.dialogMode == dmNone, "cancelling the picker leaves state untouched")
gui.clickNode("btnUpdate")
discard drainKinds(gui)
gui.onUpdateFilePicked("/home/u/Downloads/Kdenlive-24.08.AppImage")
gui.settle()
check(gui.dialogMode == dmConfirmUpdate, "picked file opens replace confirm")
check("Kdenlive-24.08.AppImage" in gui.nodeById("dialogBody").displayText,
      "confirm body shows picked filename")
check("Kdenlive.AppImage" in gui.nodeById("dialogBody").displayText,
      "confirm body shows installed file")
gui.clickNode("btnDialogNo")
check(gui.dialogMode == dmNone, "No closes update confirm")
check(not gui.hasEffect(ekReplaceAppImage), "No emits no replace effect")
gui.clickNode("btnUpdate")
discard drainKinds(gui)
gui.onUpdateFilePicked("/home/u/Downloads/Kdenlive-24.08.AppImage")
gui.settle()
gui.clickNode("btnDialogYes")
check(gui.hasEffect(ekReplaceAppImage), "Yes emits replace effect")
check(gui.effects[0].newPath == "/home/u/Downloads/Kdenlive-24.08.AppImage",
      "replace effect carries picked path")
check(gui.effects[0].app.name == "Kdenlive", "replace effect targets selected AppImage")
check(gui.updating, "updating flag set while replacement runs")
gui.onUpdateFinished()
check(not gui.updating, "updating flag cleared on finish")
discard drainKinds(gui)

# --- CSD window controls (Wayland appBar) ---------------------------------------------
check(findNodeIndex(gui.screen.nodes, "btnWinMin") < 0,
      "default (server-decorated) header has no CSD buttons")
var gui4: AppManagerGui
gui4.initAppManager(
  readFile(RootDir / "locales" / "en-US.json"),
  readFile(RootDir / "locales" / "pt-BR.json"),
  measure,
  persistedFilter = "all")
gui4.showWindowControls = true
gui4.loadSampleData()
check(gui4.nodeById("topBar").dragRegion, "CSD appBar is a window drag region")
check(gui4.nodeById("btnWinMin").kind == nkButton, "minimize is a button widget")
check(gui4.nodeById("btnWinClose").rect.x > gui4.nodeById("btnWinMax").rect.x and
      gui4.nodeById("btnWinMax").rect.x > gui4.nodeById("btnWinMin").rect.x,
      "min/max/close laid out left to right at the right edge")
check(gui4.nodeById("btnWinMin").rect.x > gui4.nodeById("btnRefresh").rect.x,
      "window buttons sit after Refresh in the appBar")
discard drainKinds(gui4)
gui4.clickNode("btnWinMin")
check(gui4.hasEffect(ekMinimize), "minimize button emits minimize effect")
discard drainKinds(gui4)
gui4.clickNode("btnWinMax")
check(gui4.hasEffect(ekToggleMaximize), "maximize button emits toggle effect")
check(gui4.windowMaximized, "maximize flips window state")
discard drainKinds(gui4)
gui4.clickNode("btnWinMax")
check(gui4.hasEffect(ekToggleMaximize), "restore button emits toggle effect")
check(not gui4.windowMaximized, "second click restores the window")
discard drainKinds(gui4)
gui4.clickNode("btnWinClose")
check(gui4.hasEffect(ekCloseWindow), "close button emits close effect")
discard drainKinds(gui4)

# --- replaceAppImageFile on real temp files ----------------------------------------------
proc fakeAppImage(payload: string): string =
  "\x7fELF\x00\x00\x00\x00AI\x02" & payload

let updDir = tmpRoot / "upd"
createDir(updDir)
let installed = updDir / "Foo.AppImage"
let downloaded = updDir / "Foo-2.0.AppImage"
writeFile(installed, fakeAppImage("v1"))
setFilePermissions(installed, {fpUserRead, fpUserExec})
writeFile(downloaded, fakeAppImage("v2-new"))
let fooApp = App(kind: "appimage", name: "Foo", path: installed)
check(isAppImageFile(downloaded), "AppImage magic detected")
check(not isAppImageFile(installed & ".missing"), "missing file is not an AppImage")
replaceAppImageFile(fooApp, downloaded)
check(readFile(installed) == fakeAppImage("v2-new"),
      "picked file replaces installed AppImage content")
check(fpUserExec in getFilePermissions(installed),
      "replaced AppImage keeps executable permission")
check(not fileExists(updDir / ".Foo.AppImage.update-tmp"),
      "no temp sibling left behind")
let notApp = updDir / "notes.txt"
writeFile(notApp, "hello")
var errCode = ""
try:
  replaceAppImageFile(fooApp, notApp)
except ActionError as e:
  errCode = e.code
check(errCode == "update_invalid_file", "non-AppImage pick rejected")
check(readFile(installed) == fakeAppImage("v2-new"),
      "rejected pick leaves installed file untouched")
errCode = ""
try:
  replaceAppImageFile(fooApp, installed)
except ActionError as e:
  errCode = e.code
check(errCode == "update_same_file", "picking the installed file itself rejected")

echo "PASS: ", passed, " checks"
