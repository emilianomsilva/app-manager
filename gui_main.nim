## Native platform loop for App Manager.
## Wires the widget-based state machine (gui_state) to the native windowing,
## OpenGL renderer and font engine, runs system scans/removals on worker
## threads, and executes the effects emitted by the state machine.
## The UI tree itself is 100% shapeshifter widgets (see gui_state.buildTree).

import std/os
import contracts/[events, os_types]
import core/animator
import backends/[font_stb, os_services, platform_native, render_gl]
import collectors
import actions
import gui_state
import woff_font

const
  EmbeddedLocaleEn = staticRead("locales/en-US.json")
  EmbeddedLocalePt = staticRead("locales/pt-BR.json")
  # WOFF keeps the embedded faces at 328 KB instead of 672 KB of raw TTF;
  # decodeWoff expands them to sfnt bytes once at startup.
  EmbeddedFontRegular = staticRead("assets/fonts/Ubuntu-Regular.woff")
  EmbeddedFontBold = staticRead("assets/fonts/Ubuntu-Bold.woff")

type
  LoadArg = object
    channel: ptr Channel[seq[App]]

  RemoveResult = object
    ok: bool
    code: string
    fields: seq[(string, string)]

  RemoveArg = object
    channel: ptr Channel[RemoveResult]
    app: App

  UpdateWorkerArg = object
    channel: ptr Channel[RemoveResult]
    app: App
    newPath: string

proc loadWorker(arg: LoadArg) {.thread.} =
  var apps: seq[App]
  try:
    apps = collectApps()
  except CatchableError:
    apps = @[]
  arg.channel[].send(apps)

proc removeWorker(arg: RemoveArg) {.thread.} =
  var res = RemoveResult(ok: true, code: "", fields: @[])
  try:
    removeApp(arg.app)
  except ActionError as e:
    res = RemoveResult(ok: false, code: e.code, fields: e.fields)
  except CatchableError as e:
    res = RemoveResult(ok: false, code: "remove_failed",
                       fields: @[("err", e.msg)])
  arg.channel[].send(res)

proc updateWorker(arg: UpdateWorkerArg) {.thread.} =
  var res = RemoveResult(ok: true, code: "", fields: @[])
  try:
    replaceAppImageFile(arg.app, arg.newPath)
  except ActionError as e:
    res = RemoveResult(ok: false, code: e.code, fields: e.fields)
  except CatchableError as e:
    res = RemoveResult(ok: false, code: "update_failed",
                       fields: @[("err", e.msg)])
  arg.channel[].send(res)

proc runGui*() =
  let font = initFontEngine(decodeWoff(EmbeddedFontRegular),
                            decodeWoff(EmbeddedFontBold))
  let measure = font.makeTextMeasurer()
  let metrics = font.makeTextMetricsMeasurer()
  var app: AppManagerGui
  app.initAppManager(EmbeddedLocaleEn, EmbeddedLocalePt, measure, metrics)

  let plat = initNativePlatform(
    title = app.windowTitle(),
    width = int32(InitialW), height = int32(InitialH),
    minW = int32(MinWindowW), minH = int32(MinWindowH),
    hidden = false)
  defer: plat.destroy()
  # Wayland CSD (canInteractiveMoveResize): the compositor draws no
  # titlebar, so gui_state shows its own min/max/close on the appBar.
  # X11 keeps the WM titlebar and the plain header.
  app.showWindowControls = plat.capabilities().canInteractiveMoveResize
  app.dirty = true
  let ren = initGlRenderer(nativeGlGetProcAddress, font)
  defer: ren.destroy()
  ren.registerImages(app.screen.images)
  let clip = plat.makeClipboardOps()

  var loadChan: Channel[seq[App]]
  loadChan.open()
  defer: loadChan.close()
  var loadThread: Thread[LoadArg]
  var loadPending = false

  var removeChan: Channel[RemoveResult]
  removeChan.open()
  defer: removeChan.close()
  var removeThread: Thread[RemoveArg]
  var removePending = false

  var updateChan: Channel[RemoveResult]
  updateChan.open()
  defer: updateChan.close()
  var updateThread: Thread[UpdateWorkerArg]
  var updatePending = false

  proc startLoad() =
    if loadPending:
      return
    loadPending = true
    createThread(loadThread, loadWorker, LoadArg(channel: addr loadChan))

  proc drainEffects(): bool =
    ## Executes the state machine's effects; returns true when the window
    ## close button asked the main loop to quit.
    result = false
    if app.effects.len == 0:
      return
    let pending = app.effects
    app.effects.setLen(0)
    for effect in pending:
      case effect.kind
      of ekLoad:
        startLoad()
      of ekOpen:
        try:
          openApp(effect.app)
        except ActionError as e:
          app.showActionError(e.code, e.fields)
        except CatchableError as e:
          app.showActionError("open_failed",
                              @[("name", effect.app.name), ("err", e.msg)])
      of ekRemove:
        if not removePending:
          removePending = true
          createThread(removeThread, removeWorker,
                       RemoveArg(channel: addr removeChan, app: effect.app))
      of ekRename:
        try:
          if renameAppImage(effect.app, effect.newName):
            app.beginLoad()
        except ActionError as e:
          app.showActionError(e.code, e.fields)
        except CatchableError as e:
          app.showActionError("rename_failed", @[("err", e.msg)])
      of ekMinimize:
        plat.minimizeWindow()
      of ekToggleMaximize:
        plat.setWindowMaximized(app.windowMaximized)
      of ekCloseWindow:
        result = true
      of ekPickUpdateFile:
        # Blocking native picker (zenity/kdialog via shapeshifter); new
        # downloads normally land in ~/Downloads.
        let downloads = getHomeDir() / "Downloads"
        let startDir = if dirExists(downloads): downloads
                       else: parentDir(effect.app.path)
        let picked = openFileDialog(FileDialogSpec(
          kind: fdOpenFile, title: app.tr("update.pickTitle"),
          defaultDir: startDir,
          filters: @[FileFilterSpec(
            label: app.tr("update.filterAppImages"),
            patterns: @["*.AppImage", "*.appimage"])]))
        if picked.accepted and picked.paths.len > 0:
          app.onUpdateFilePicked(picked.paths[0])
        elif picked.error.len > 0:
          app.showActionError("update_picker_unavailable",
                              @[("err", picked.error)])
        else:
          app.onUpdatePickCancelled()
      of ekReplaceAppImage:
        if not updatePending:
          updatePending = true
          createThread(updateThread, updateWorker,
                       UpdateWorkerArg(channel: addr updateChan,
                                       app: effect.app,
                                       newPath: effect.newPath))

  app.beginLoad()
  discard drainEffects()

  var keyEv = TextInputEvent()
  var dt = 0.016'f32
  var hadInput = false
  # Seed prev sizes from the platform so the first loop iteration does not
  # redundantly rebuild the tree at the size initAppManager already used.
  var prevW = 0'i32
  var prevH = 0'i32
  let firstSz = plat.getSizes()
  if firstSz.logicalW > 0 and firstSz.logicalH > 0:
    prevW = firstSz.logicalW
    prevH = firstSz.logicalH
    if float32(firstSz.logicalW) != InitialW or
        float32(firstSz.logicalH) != InitialH:
      app.layoutMain(float32(firstSz.logicalW), float32(firstSz.logicalH))
  var needsRedraw = true

  while true:
    let sz = plat.getSizes()
    if sz.logicalW != prevW or sz.logicalH != prevH:
      prevW = sz.logicalW
      prevH = sz.logicalH
      app.layoutMain(float32(sz.logicalW), float32(sz.logicalH))
      needsRedraw = true

    if loadPending:
      let (avail, apps) = loadChan.tryRecv()
      if avail:
        joinThread(loadThread)
        loadPending = false
        app.onAppsLoaded(apps)
        app.rebuild()
        needsRedraw = true
    if removePending:
      let (avail, res) = removeChan.tryRecv()
      if avail:
        joinThread(removeThread)
        removePending = false
        app.onRemoveFinished()
        if res.ok:
          app.beginLoad()
        else:
          app.showActionError(res.code, res.fields)
        app.rebuild()
        needsRedraw = true
    if updatePending:
      let (avail, res) = updateChan.tryRecv()
      if avail:
        joinThread(updateThread)
        updatePending = false
        app.onUpdateFinished()
        if res.ok:
          app.beginLoad()
        else:
          app.showActionError(res.code, res.fields)
        app.rebuild()
        needsRedraw = true

    if needsRedraw:
      if app.dirty:
        app.rebuild()
      app.buildDrawPasses()
      ren.renderFrame(sz.logicalW, sz.logicalH, sz.drawableW, sz.drawableH,
                      app.theme.bgApp, app.cmds)
      plat.swapBuffers()
      needsRedraw = false

    let timeoutMs =
      if loadPending or removePending or updatePending or
          hasActiveAnimations(app.animator):
        16'i32
      elif app.input.focusedId.len > 0:
        100'i32
      else:
        250'i32
    if not plat.pollEvents(timeoutMs, app.input, keyEv, dt, hadInput):
      break

    if app.stepFrame(keyEv, clip, dt) or hadInput:
      needsRedraw = true
    if drainEffects():
      break
    if app.dirty:
      # Effects may have opened a dialog / changed status after the step.
      app.rebuild()
      needsRedraw = true
    plat.syncCursor(app.input.hoveredId, app.screen.nodes)
    plat.syncIme(app.input.focusedId, app.screen.nodes)

  if loadPending:
    discard loadChan.recv()
    joinThread(loadThread)
  if removePending:
    discard removeChan.recv()
    joinThread(removeThread)
  if updatePending:
    discard updateChan.recv()
    joinThread(updateThread)
