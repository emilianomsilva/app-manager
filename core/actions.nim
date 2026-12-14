## Management actions for installed applications.
##
## The dialogs live in the Python UI; this module performs the operations and
## reports failures as structured ``ActionError`` values that the JSON bridge
## forwards to the UI for translation.

import std/[os, osproc, sequtils, streams, strutils]
import collectors

type
  ActionError* = object of CatchableError
    code*: string                 ## machine-readable error code
    fields*: seq[(string, string)] ## extra data (path, name, err, ...)

proc newActionError*(code: string,
                     fields: openArray[(string, string)] = []): ref ActionError =
  new(result)
  result.code = code
  result.fields = @fields
  result.msg = code

proc shellQuote(s: string): string =
  "'" & s.replace("'", "'\\''") & "'"

proc spawnDetached*(cmd: seq[string]) =
  ## Launch a program detached from this process with stdio redirected to
  ## /dev/null, so it can never corrupt the JSON protocol on stdout.
  if cmd.len == 0:
    return
  let script = "exec " & cmd.mapIt(shellQuote(it)).join(" ") &
               " </dev/null >/dev/null 2>&1"
  discard execShellCmd("setsid -f sh -c " & shellQuote(script))

# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------

proc openApp*(app: App) =
  ## Launch the selected application with its native command.
  var cmd: seq[string]
  case app.kind
  of "appimage", "manual":
    if app.path.len == 0 or not fileExists(app.path):
      raise newActionError("not_found", {"path": app.path})
    cmd = @[app.path]
  of "snap":
    if findExe("snap").len == 0:
      raise newActionError("open_failed", {"name": app.name, "err": "snap not found"})
    cmd = @["snap", "run", app.name]
  of "flatpak":
    if findExe("flatpak").len == 0:
      raise newActionError("open_failed", {"name": app.name, "err": "flatpak not found"})
    cmd = @["flatpak", "run", (if app.source.len > 0: app.source else: app.name)]
  of "apt":
    let exe = findExe(app.name)
    if exe.len == 0:
      raise newActionError("open_unavailable", {"name": app.name})
    cmd = @[exe]
  else:
    return
  spawnDetached(cmd)

proc removeCommand*(app: App): seq[string] =
  ## Return the native uninstall command for package-managed applications.
  case app.kind
  of "apt":
    @["pkexec", "apt", "remove", "-y", app.name]
  of "snap":
    @["pkexec", "snap", "remove", app.name]
  of "flatpak":
    @["flatpak", "uninstall", "-y", (if app.source.len > 0: app.source else: app.name)]
  else:
    @[]

proc removeApp*(app: App) =
  ## Remove the application. Raises ActionError on failure.
  let cmd = removeCommand(app)
  try:
    if app.kind == "appimage":
      if app.path.len > 0 and fileExists(app.path):
        removeFile(app.path)
      if app.desktop.len > 0 and fileExists(app.desktop):
        removeFile(app.desktop)
    elif cmd.len > 0:
      let p = startProcess("timeout", args = @["180"] & cmd,
                           options = {poUsePath, poStdErrToStdOut})
      let outp = p.outputStream.readAll()
      let code = p.waitForExit()
      p.close()
      if code != 0:
        let msg = outp.strip()
        raise newActionError("remove_failed",
                             {"err": (if msg.len > 0: msg else: "exit " & $code)})
    else:
      if app.path.len > 0 and fileExists(app.path):
        removeFile(app.path)
      elif app.path.len > 0 and dirExists(app.path):
        removeDir(app.path)
  except ActionError:
    raise
  except CatchableError as e:
    raise newActionError("remove_failed", {"err": e.msg})

proc renameAppImage*(app: App, newName: string): bool =
  ## Rename an integrated AppImage by editing its .desktop file.
  if app.kind != "appimage" or app.desktop.len == 0:
    return false
  let trimmed = newName.strip()
  if trimmed.len == 0:
    return false
  var content: string
  try:
    content = readFile(app.desktop)
  except CatchableError as e:
    raise newActionError("rename_failed", {"err": e.msg})

  var output: seq[string]
  var replaced = false
  for line in content.splitLines(keepEol = true):
    if not replaced and line.startsWith("Name="):
      let eol =
        if line.endsWith("\r\n"): "\r\n"
        elif line.endsWith("\n"): "\n"
        else: ""
      output.add "Name=" & trimmed & eol
      replaced = true
    else:
      output.add line
  if not replaced:
    return false
  try:
    writeFile(app.desktop, output.join(""))
  except CatchableError as e:
    raise newActionError("rename_failed", {"err": e.msg})
  true

proc isAppImageFile*(path: string): bool =
  ## True when `path` carries the AppImage magic: ELF header plus the
  ## "AI" marker at offset 8 (type 1 and type 2 AppImages alike).
  var f: File
  if not open(f, path, fmRead):
    return false
  defer: close(f)
  var header: array[11, char]
  if readBuffer(f, addr header, sizeof(header)) != sizeof(header):
    return false
  header[0] == '\x7f' and header[1] == 'E' and header[2] == 'L' and
    header[3] == 'F' and header[8] == 'A' and header[9] == 'I'

proc replaceAppImageFile*(app: App, newPath: string) =
  ## Replace the installed AppImage file with a newer downloaded one.
  ## The copy lands on a temporary sibling first and is renamed over the
  ## installed file, so a failed/interrupted copy keeps the old version.
  ## The destination path (and therefore the .desktop Exec= entry, the
  ## app name and the menu icon) stays untouched.
  if app.kind != "appimage":
    raise newActionError("update_invalid_file", {"path": newPath})
  if app.path.len == 0 or not fileExists(app.path):
    raise newActionError("not_found", {"path": app.path})
  if newPath.len == 0 or not fileExists(newPath):
    raise newActionError("update_invalid_file", {"path": newPath})
  let src = resolvePath(newPath)
  let dst = resolvePath(app.path)
  if src == dst:
    raise newActionError("update_same_file", {"path": newPath})
  if not isAppImageFile(src):
    raise newActionError("update_invalid_file", {"path": newPath})
  let tmp = parentDir(dst) / ("." & extractFilename(dst) & ".update-tmp")
  try:
    if fileExists(tmp):
      removeFile(tmp)
    copyFile(src, tmp)
    var perms = getFilePermissions(dst)
    perms.incl(fpUserExec)
    setFilePermissions(tmp, perms)
    moveFile(tmp, dst)
  except ActionError:
    raise
  except CatchableError as e:
    try:
      if fileExists(tmp):
        removeFile(tmp)
    except CatchableError:
      discard
    raise newActionError("update_failed", {"err": e.msg})
