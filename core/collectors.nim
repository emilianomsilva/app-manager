## Collect every installed application on Debian-based Linux systems.
##
## Port of the original Python ``collectors`` module. This module is used by
## both the JSON bridge (GUI) and the human-readable CLI
## (``app-manager-core --cli``).

import std/[algorithm, os, osproc, posix, sequtils, sets, strutils, streams, syncio, tables]

type
  App* = object
    kind*: string     ## "apt", "snap", "flatpak", "appimage" or "manual"
    name*: string
    detail*: string   ## version, tag, or other extra information
    source*: string   ## origin: path, Flatpak ID, apt, etc.
    path*: string     ## executable / AppImage file / action target
    desktop*: string  ## integrated .desktop file (AppImages only)

const
  KINDS* = ["apt", "snap", "flatpak", "appimage", "manual"]

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

proc resolvePath*(path: string): string =
  ## Resolve symlinks like Python's Path.resolve(); never raises.
  var buffer = newString(4096)
  let resolved = realpath(path.cstring, buffer.cstring)
  if resolved != nil:
    return $resolved
  expandFilename(path)

proc runCmd*(command: string, args: openArray[string]): string =
  ## Run a command silently and return its stripped stdout.
  if findExe(command).len == 0:
    return ""
  try:
    let p = startProcess(command, args = args, options = {poUsePath, poStdErrToStdOut})
    result = p.outputStream.readAll().strip()
    discard p.waitForExit()
    p.close()
  except CatchableError:
    result = ""

proc byName(a, b: App): int =
  cmp(a.name.toLowerAscii(), b.name.toLowerAscii())

# ---------------------------------------------------------------------------
# Collectors
# ---------------------------------------------------------------------------

proc getAptApps*(): seq[App] =
  ## List manually installed APT packages (excluding lib* and *-dev).
  let manualRaw = runCmd("apt-mark", ["showmanual"])
  if manualRaw.len == 0:
    return @[]
  var packages: seq[string]
  for pkg in manualRaw.splitLines():
    if pkg.len == 0 or pkg.startsWith("lib") or pkg.endsWith("-dev"):
      continue
    packages.add pkg
  var versions = initTable[string, string]()
  if packages.len > 0:
    let output = runCmd("dpkg-query", @["-W", "-f=${Package}\t${Version}\n"] & packages)
    for line in output.splitLines():
      let parts = line.split('\t')
      if parts.len == 2:
        versions[parts[0]] = parts[1]
  packages.sort()
  for pkg in packages:
    result.add App(kind: "apt", name: pkg,
                   detail: versions.getOrDefault(pkg), source: "apt")

proc getSnapApps*(): seq[App] =
  ## List installed Snap packages.
  let output = runCmd("snap", ["list"])
  if output.len == 0:
    return @[]
  const ignore = ["bare", "core", "core18", "core20", "core22", "core24", "snapd"]
  let lines = output.splitLines()
  for i in 1 ..< lines.len: # Skip the header
    let parts = lines[i].splitWhitespace()
    if parts.len == 0:
      continue
    if parts[0] in ignore or parts[0].startsWith("gnome-"):
      continue
    result.add App(kind: "snap", name: parts[0],
                   detail: (if parts.len > 1: parts[1] else: ""),
                   source: "snap")
  result.sort(byName)

proc getFlatpakApps*(): seq[App] =
  ## List installed Flatpak applications (runtimes excluded).
  let output = runCmd("flatpak", ["list", "--app", "--columns=name,application,version"])
  if output.len == 0:
    return @[]
  for line in output.splitLines():
    let parts = line.split('\t')
    if parts.len >= 2:
      result.add App(kind: "flatpak", name: parts[0],
                     detail: (if parts.len > 2: parts[2] else: ""),
                     source: parts[1], path: parts[1])
    elif parts.len >= 1 and parts[0].len > 0:
      result.add App(kind: "flatpak", name: parts[0],
                     source: parts[0], path: parts[0])
  result.sort(byName)

proc firstExecToken(execLine: string): string =
  ## Extract the executable (first token) from an Exec= line, honouring
  ## simple quotes like shlex does for the common cases.
  var tokens: seq[string]
  var current = ""
  var quote = '\0'
  for c in execLine:
    if quote != '\0':
      if c == quote:
        quote = '\0'
      else:
        current.add c
    elif c == '"' or c == '\'':
      quote = c
    elif c == ' ' or c == '\t':
      if current.len > 0:
        tokens.add current
        current = ""
    else:
      current.add c
  if current.len > 0:
    tokens.add current
  if tokens.len > 0: tokens[0] else: ""

proc parseDesktopFile*(path: string): tuple[name, execPath: string] =
  ## Extract Name and the Exec target from a .desktop file.
  var name, execLine = ""
  try:
    for line in lines(path):
      let s = line.strip()
      if s.startsWith("Name=") and name.len == 0:
        name = s[5 .. ^1]
      elif s.startsWith("Exec=") and execLine.len == 0:
        execLine = s[5 .. ^1]
  except CatchableError:
    discard
  var execPath = ""
  if execLine.len > 0:
    execPath = firstExecToken(execLine)
  (name, execPath)

proc getAppImages*(): seq[App] =
  ## Find .AppImage files in standard directories and merge desktop entries.
  let home = getHomeDir()
  let searchDirs = [
    home / "Applications",
    home / "AppImages",
    home / "Downloads",
    home / ".local" / "bin",
    "/opt",
  ]
  var found = initTable[string, App]()
  for base in searchDirs:
    if not dirExists(base):
      continue
    try:
      for item in walkDirRec(base, yieldFilter = {pcFile, pcLinkToFile}):
        if item.toLowerAscii().endsWith(".appimage"):
          let key = resolvePath(item)
          found[key] = App(kind: "appimage", name: splitFile(item).name,
                           source: parentDir(key), path: key)
    except OSError:
      continue

  let appsDir = home / ".local" / "share" / "applications"
  var desktops: seq[string]
  for desktop in walkFiles(appsDir / "appimagekit_*.desktop"):
    desktops.add desktop
  desktops.sort()
  for desktop in desktops:
    let (name, execPath) = parseDesktopFile(desktop)
    if execPath.len == 0:
      continue
    let key = resolvePath(execPath)
    if found.hasKey(key):
      found[key].path = key
      found[key].desktop = desktop
      if name.len > 0:
        found[key].name = name
    else:
      found[key] = App(kind: "appimage",
                       name: (if name.len > 0: name else: extractFilename(execPath)),
                       source: parentDir(key), path: execPath, desktop: desktop)

  for app in found.values:
    result.add app
  result.sort(byName)

proc dpkgOwnedPaths*(paths: seq[string]): HashSet[string] =
  ## Query dpkg for many paths at once (a single call is much cheaper).
  result = initHashSet[string]()
  var start = 0
  while start < paths.len:
    let chunk = paths[start ..< min(start + 100, paths.len)]
    start += 100
    try:
      let p = startProcess("timeout",
                           args = @["30", "dpkg", "-S"] & chunk,
                           options = {poUsePath, poStdErrToStdOut})
      let outp = p.outputStream.readAll()
      discard p.waitForExit()
      p.close()
      for line in outp.splitLines():
        let idx = line.find(": ")
        if idx >= 0:
          result.incl line[idx + 2 .. ^1]
    except CatchableError:
      continue

proc isExecutable(path: string): bool =
  try:
    getFilePermissions(path) * {fpUserExec, fpGroupExec, fpOthersExec} != {}
  except OSError:
    false

proc getManualBinaries*(): seq[App] =
  ## Find executables in local/manual directories that dpkg does not track.
  let home = getHomeDir()
  let binDirs = [
    "/usr/local/bin",
    home / "bin",
    home / ".local" / "bin",
    home / ".cargo" / "bin",
    home / "go" / "bin",
  ]
  var candidates: seq[tuple[app: App, paths: HashSet[string]]]
  for directory in binDirs:
    if not dirExists(directory):
      continue
    for kind, entry in walkDir(directory):
      if kind in {pcFile, pcLinkToFile} and isExecutable(entry) and
          not entry.toLowerAscii().endsWith(".appimage"):
        let tag = if ".cargo" in directory: "cargo" else: "local/curl"
        candidates.add (App(kind: "manual", name: extractFilename(entry),
                            detail: tag, source: directory, path: entry),
                        toHashSet([resolvePath(entry), entry]))

  if dirExists("/opt"):
    for kind, entry in walkDir("/opt"):
      if kind in {pcDir, pcLinkToDir}:
        candidates.add (App(kind: "manual", name: extractFilename(entry) & "/",
                            detail: "manual/curl", source: "/opt", path: entry),
                        toHashSet([entry]))

  var allPaths: seq[string]
  var seen = initHashSet[string]()
  for candidate in candidates:
    for path in candidate.paths:
      if path notin seen:
        seen.incl path
        allPaths.add path
  allPaths.sort()
  let owned = dpkgOwnedPaths(allPaths)
  for candidate in candidates:
    var isOwned = false
    for path in candidate.paths:
      if path in owned:
        isOwned = true
        break
    if not isOwned:
      result.add candidate.app
  result.sort(byName)

# ---------------------------------------------------------------------------
# Parallel collection
# ---------------------------------------------------------------------------

type
  CollectorKind = enum
    ckApt, ckSnap, ckFlatpak, ckAppimage, ckManual

  WorkerArg = object
    channel: ptr Channel[seq[App]]
    kind: CollectorKind

proc collectOne(kind: CollectorKind): seq[App] =
  case kind
  of ckApt: getAptApps()
  of ckSnap: getSnapApps()
  of ckFlatpak: getFlatpakApps()
  of ckAppimage: getAppImages()
  of ckManual: getManualBinaries()

proc collectorWorker(arg: WorkerArg) {.thread.} =
  var apps: seq[App]
  try:
    apps = collectOne(arg.kind)
  except CatchableError:
    apps = @[]
  arg.channel[].send(apps)

proc collectApps*(): seq[App] =
  ## Collect all categories in parallel and return a single list.
  var channel: Channel[seq[App]]
  channel.open()
  var threads: array[CollectorKind, Thread[WorkerArg]]
  for kind in CollectorKind:
    createThread(threads[kind], collectorWorker,
                 WorkerArg(channel: addr channel, kind: kind))
  for _ in CollectorKind:
    result.add channel.recv()
  for kind in CollectorKind:
    joinThread(threads[kind])
  channel.close()

# ---------------------------------------------------------------------------
# CLI (human-readable output)
# ---------------------------------------------------------------------------

const
  BOLD = "\e[1m"
  CYAN = "\e[96m"
  GREEN = "\e[92m"
  YELLOW = "\e[93m"
  DIM = "\e[2m"
  RESET = "\e[0m"

proc formatApp(app: App): string =
  ## Format an App for colored terminal output.
  case app.kind
  of "snap":
    if app.detail.len > 0: app.name & " " & DIM & "(" & app.detail & ")" & RESET
    else: app.name
  of "flatpak":
    if app.source.len > 0: app.name & " " & DIM & "[" & app.source & "]" & RESET
    else: app.name
  of "apt":
    if app.detail.len > 0: app.name & " " & DIM & "(" & app.detail & ")" & RESET
    else: app.name
  of "appimage":
    app.name & " " & DIM & "(" & app.source & ")" & RESET
  else:
    app.name & " " & DIM & "(" & app.source & " - " & app.detail & ")" & RESET

proc printSection(title: string, items: seq[string], color: string) =
  echo ""
  echo BOLD & color & "=== " & title & " (" & $items.len & ") ===" & RESET
  if items.len == 0:
    echo "  " & DIM & "No applications found." & RESET
    return
  for item in items:
    echo "  • " & item

proc cliMain*() =
  let apps = collectApps()
  let sections = [
    ("APT (Manually Installed)", "apt", GREEN),
    ("SNAP", "snap", YELLOW),
    ("FLATPAK", "flatpak", CYAN),
    ("APPIMAGE", "appimage", GREEN),
    ("LOCAL BINARIES / CURL / CARGO / /OPT", "manual", YELLOW),
  ]
  for section in sections:
    let items = apps.filterIt(it.kind == section[1]).mapIt(formatApp(it))
    printSection(section[0], items, section[2])
