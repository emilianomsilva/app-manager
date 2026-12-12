## Native platform loop for App Manager.
## Wires the headless state machine (gui_state) to the native windowing,
## OpenGL renderer and font engine, runs system scans/removals on worker
## threads, and executes the effects emitted by the state machine.

import contracts/events
import core/animator
import backends/[font_stb, platform_native, render_gl]
import collectors
import actions
import gui_state

const
  EmbeddedIr = staticRead("ui/app_manager.ssir.json")
  EmbeddedLocaleEn = staticRead("locales/en-US.json")
  EmbeddedLocalePt = staticRead("locales/pt-BR.json")
  EmbeddedFontRegular = staticRead("native/assets/fonts/Ubuntu-Regular.ttf")
  EmbeddedFontBold = staticRead("native/assets/fonts/Ubuntu-Bold.ttf")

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

proc runGui*() =
  let font = initFontEngine(EmbeddedFontRegular, EmbeddedFontBold)
  let measure = font.makeTextMeasurer()
  var app: AppManagerGui
  app.initAppManager(EmbeddedIr, EmbeddedLocaleEn, EmbeddedLocalePt)

  let plat = initNativePlatform(
    title = app.windowTitle(),
    width = int32(app.screen.refW1), height = int32(app.screen.refH1),
    minW = int32(app.screen.minWindowW), minH = int32(app.screen.minWindowH),
    hidden = false)
  defer: plat.destroy()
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

  proc startLoad() =
    if loadPending:
      return
    loadPending = true
    createThread(loadThread, loadWorker, LoadArg(channel: addr loadChan))

  proc drainEffects() =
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
      of ekUpdate:
        try:
          updateAppImage(effect.app)
          app.setStatusOverride(
            app.tr("status.updateStarted", [("name", effect.app.name)]))
        except ActionError as e:
          app.showActionError(e.code, e.fields)
        except CatchableError as e:
          app.showActionError("update_failed", @[("err", e.msg)])

  app.beginLoad()
  drainEffects()

  var keyEv = TextInputEvent()
  var dt = 0.016'f32
  var hadInput = false
  var prevW = 0'i32
  var prevH = 0'i32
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
        needsRedraw = true

    if needsRedraw:
      app.buildDrawPasses(measure)
      ren.renderFrame(sz.logicalW, sz.logicalH, sz.drawableW, sz.drawableH,
                      app.screen.backgroundColor, app.cmds)
      plat.swapBuffers()
      needsRedraw = false

    let timeoutMs =
      if loadPending or removePending or hasActiveAnimations(app.animator):
        16'i32
      elif app.input.focusedId.len > 0:
        100'i32
      else:
        250'i32
    if not plat.pollEvents(timeoutMs, app.input, keyEv, dt, hadInput):
      break

    if app.stepFrame(keyEv, clip, measure, dt) or hadInput:
      needsRedraw = true
    drainEffects()
    plat.syncCursor(app.input.hoveredId, app.screen.nodes)
    plat.syncIme(app.input.focusedId, app.screen.nodes)

  if loadPending:
    discard loadChan.recv()
    joinThread(loadThread)
  if removePending:
    discard removeChan.recv()
    joinThread(removeThread)
