## Pure-Nim Native OS Services: File/Folder Dialogs, Tray, Menu Bar, OpenURL, and Drag-and-Drop URI decoding.
## Layer 3 (backends): imports contracts/* and Nim stdlib ONLY; zero SDL2.

import std/[base64, os, osproc, strutils]
import contracts/os_types

proc escapeAppleScriptStr*(s: string): string =
  result = newStringOfCap(s.len)
  for ch in s:
    if ch == '\\': result.add("\\\\")
    elif ch == '"': result.add("\\\"")
    elif ch notin {'\0', '\r', '\n'}: result.add(ch)

proc encodePowerShellUtf16B64*(script: string): string =
  var bytes = newSeqOfCap[byte](script.len * 2)
  for ch in script:
    let u = uint16(ord(ch))
    bytes.add(byte(u and 0xFF'u16))
    bytes.add(byte((u shr 8) and 0xFF'u16))
  result = encode(bytes)

proc escapePsSingleQuoted*(s: string): string {.inline.} =
  s.replace("'", "''")

proc decodePercentUri*(uri: string): string =
  ## Decodes file:///path%20with%20spaces URIs into local filesystem paths (POSIX / Windows).
  var body = uri.strip()
  if body.len == 0 or body.startsWith("#"): return ""
  if body.startsWith("file://"):
    body = body[7 .. ^1]
    if body.startsWith("localhost/"): body = body[9 .. ^1]
    when defined(windows):
      if body.len >= 3 and body[0] == '/' and body[2] == ':': body = body[1 .. ^1]
  var i = 0
  while i < body.len:
    if body[i] == '%' and i + 2 < body.len:
      try:
        let b = parseHexInt(body[i + 1 .. i + 2])
        result.add(char(b)); i += 3; continue
      except ValueError: discard
    result.add(body[i]); inc i

proc parseUriDropList*(payload: string): seq[string] =
  ## Parses RFC 2483 text/uri-list payloads from Xdnd / Wayland wl_data_device / OS drop.
  result = @[]
  for rawLine in payload.splitLines():
    let path = decodePercentUri(rawLine)
    if path.len > 0: result.add(path)

proc openFileDialog*(spec: FileDialogSpec): FileDialogResult =
  ## Invokes OS native file/folder picker (zenity/kdialog, PowerShell -EncodedCommand, escaped osascript).
  when defined(windows):
    let p = findExe("powershell")
    if p.len == 0: return FileDialogResult(accepted: false, error: "PowerShell unavailable")
    let titlePs = escapePsSingleQuoted(spec.title)
    let dirPs = escapePsSingleQuoted(spec.defaultDir)
    let namePs = escapePsSingleQuoted(spec.defaultName)
    let script =
      case spec.kind
      of fdSelectFolder:
        "Add-Type -AssemblyName System.Windows.Forms; $d=New-Object System.Windows.Forms.FolderBrowserDialog; " &
        "$d.Description='" & titlePs & "'; if('" & dirPs & "' -ne ''){$d.SelectedPath='" & dirPs & "'}; " &
        "if($d.ShowDialog() -eq 'OK'){Write-Output $d.SelectedPath}"
      of fdSaveFile:
        "Add-Type -AssemblyName System.Windows.Forms; $d=New-Object System.Windows.Forms.SaveFileDialog; " &
        "$d.Title='" & titlePs & "'; $d.InitialDirectory='" & dirPs & "'; $d.FileName='" & namePs & "'; " &
        "if($d.ShowDialog() -eq 'OK'){Write-Output $d.FileName}"
      of fdOpenMultiple:
        "Add-Type -AssemblyName System.Windows.Forms; $d=New-Object System.Windows.Forms.OpenFileDialog; " &
        "$d.Multiselect=$true; $d.Title='" & titlePs & "'; $d.InitialDirectory='" & dirPs & "'; " &
        "if($d.ShowDialog() -eq 'OK'){foreach($f in $d.FileNames){Write-Output $f}}"
      of fdOpenFile:
        "Add-Type -AssemblyName System.Windows.Forms; $d=New-Object System.Windows.Forms.OpenFileDialog; " &
        "$d.Title='" & titlePs & "'; $d.InitialDirectory='" & dirPs & "'; " &
        "if($d.ShowDialog() -eq 'OK'){Write-Output $d.FileName}"
    try:
      let (outStr, code) = execCmdEx(quoteShell(p) & " -NoProfile -STA -EncodedCommand " & encodePowerShellUtf16B64(script))
      if code != 0 or outStr.strip().len == 0: return FileDialogResult(accepted: false)
      var paths: seq[string] = @[]
      for line in outStr.splitLines():
        let s = line.strip()
        if s.len > 0: paths.add(s)
      return FileDialogResult(accepted: paths.len > 0, paths: paths)
    except CatchableError as e: return FileDialogResult(accepted: false, error: e.msg)
  elif defined(macosx):
    let osa = findExe("osascript")
    if osa.len == 0: return FileDialogResult(accepted: false, error: "osascript unavailable")
    let t = escapeAppleScriptStr(spec.title)
    let script =
      case spec.kind
      of fdSelectFolder: "POSIX path of (choose folder with prompt \"" & t & "\")"
      of fdSaveFile: "POSIX path of (choose file name with prompt \"" & t & "\")"
      of fdOpenMultiple, fdOpenFile: "POSIX path of (choose file with prompt \"" & t & "\")"
    try:
      let (outStr, code) = execCmdEx(quoteShell(osa) & " -e " & quoteShell(script))
      if code != 0 or outStr.strip().len == 0: return FileDialogResult(accepted: false)
      return FileDialogResult(accepted: true, paths: @[outStr.strip()])
    except CatchableError as e: return FileDialogResult(accepted: false, error: e.msg)
  else:
    let zen = findExe("zenity")
    if zen.len > 0:
      var cmd = quoteShell(zen) & " --file-selection --separator=" & quoteShell("\n")
      if spec.title.len > 0: cmd.add(" --title=" & quoteShell(spec.title))
      if spec.defaultDir.len > 0 or spec.defaultName.len > 0:
        let fullDef = if spec.defaultDir.len > 0 and spec.defaultName.len > 0: spec.defaultDir / spec.defaultName
                      elif spec.defaultDir.len > 0: spec.defaultDir else: spec.defaultName
        cmd.add(" --filename=" & quoteShell(fullDef))
      case spec.kind
      of fdOpenFile: discard
      of fdOpenMultiple: cmd.add(" --multiple")
      of fdSaveFile: cmd.add(" --save --confirm-overwrite")
      of fdSelectFolder: cmd.add(" --directory")
      for flt in spec.filters:
        if flt.patterns.len > 0: cmd.add(" --file-filter=" & quoteShell(flt.label & " | " & flt.patterns.join(" ")))
      try:
        let (outStr, code) = execCmdEx(cmd)
        if code != 0: return FileDialogResult(accepted: false)
        var paths: seq[string] = @[]
        for line in outStr.splitLines():
          let s = line.strip()
          if s.len > 0: paths.add(s)
        return FileDialogResult(accepted: paths.len > 0, paths: paths)
      except CatchableError as e: return FileDialogResult(accepted: false, error: e.msg)

    let kd = findExe("kdialog")
    if kd.len > 0:
      let flag =
        case spec.kind
        of fdOpenFile, fdOpenMultiple: "--getopenfilename"
        of fdSaveFile: "--getsavefilename"
        of fdSelectFolder: "--getexistingdirectory"
      let startDir = if spec.defaultDir.len > 0: spec.defaultDir else: getCurrentDir()
      var cmd = quoteShell(kd) & " " & flag & " " & quoteShell(startDir)
      if spec.kind == fdOpenMultiple: cmd.add(" --multiple")
      try:
        let (outStr, code) = execCmdEx(cmd)
        if code != 0: return FileDialogResult(accepted: false)
        var paths: seq[string] = @[]
        for line in outStr.splitLines():
          let s = line.strip()
          if s.len > 0: paths.add(s)
        return FileDialogResult(accepted: paths.len > 0, paths: paths)
      except CatchableError as e: return FileDialogResult(accepted: false, error: e.msg)
    result = FileDialogResult(accepted: false, error: "No native dialog tool found (zenity/kdialog)")

proc sendDesktopNotification*(title, body: string): bool =
  ## Dispatches an OS notification cleanly and reaps short-lived helper child to prevent zombies.
  when defined(linux):
    let ns = findExe("notify-send")
    if ns.len == 0: return false
    try:
      let p = startProcess(ns, args = @["--", title, body], options = {poUsePath})
      discard p.waitForExit(); p.close(); return true
    except CatchableError: return false
  elif defined(macosx):
    let osa = findExe("osascript")
    if osa.len == 0: return false
    try:
      let (_, code) = execCmdEx(quoteShell(osa) & " -e " & quoteShell("display notification \"" & escapeAppleScriptStr(body) & "\" with title \"" & escapeAppleScriptStr(title) & "\""))
      return code == 0
    except CatchableError: return false
  else:
    result = false

proc openUrlInOsBrowser*(url: string): bool =
  if not (url.startsWith("https://") or url.startsWith("http://") or url.startsWith("file://")):
    return false
  when defined(linux):
    let xo = findExe("xdg-open")
    if xo.len == 0: return false
    try:
      let p = startProcess(xo, args = @[url], options = {poUsePath})
      discard p.waitForExit(); p.close(); return true
    except CatchableError: return false
  else:
    result = false

proc buildVaultDefaultMenu*(): MenuSpec =
  MenuSpec(
    id: "mainMenu", title: "File",
    items: @[
      MenuItemSpec(id: "mnuOpen", label: "Open Media Files...", shortcut: "Ctrl+O", kind: mkAction, enabled: true),
      MenuItemSpec(id: "mnuFolder", label: "Select Watch Folder...", shortcut: "Ctrl+Shift+O", kind: mkAction, enabled: true),
      MenuItemSpec(id: "mnuSave", label: "Export Manifest...", shortcut: "Ctrl+S", kind: mkAction, enabled: true),
      MenuItemSpec(id: "mnuSep", label: "", kind: mkSeparator, enabled: false),
      MenuItemSpec(id: "mnuA11y", label: "AT-SPI2 Reader Announcements", shortcut: "F6", kind: mkCheckbox, checked: true, enabled: true)
    ]
  )

proc buildVaultTraySpec*(): TraySpec =
  TraySpec(id: "vaultTray", tooltip: "App Manager", visible: true, menu: buildVaultDefaultMenu())
