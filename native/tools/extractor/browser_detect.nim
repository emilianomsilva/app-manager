## Cross-platform browser discovery and isolated headless browser lifecycle.
## Layer: tools/extractor (pure Nim stdlib only; no Node.js or Python).

import std/[os, osproc, strformat, strutils, times]

type
  BrowserConfig* = object
    browserBin*: string
    port*: int       ## 0 = OS-assigned ephemeral port via DevToolsActivePort
    w1*: int
    h1*: int
    w2*: int
    h2*: int
    timeoutMs*: int

  LaunchedBrowser* = object
    process*: Process
    profileDir*: string
    port*: int

proc detectBrowser*(overridePath = ""): string =
  ## Locates locally installed Chrome, Chromium, Brave, or Edge.
  if overridePath.len > 0:
    if fileExists(overridePath):
      return overridePath
    raise newException(
      IOError,
      fmt"Specified browser binary does not exist: {overridePath}"
    )

  let envBrowser = getEnv("APP_MANAGER_BROWSER")
  if envBrowser.len > 0 and fileExists(envBrowser):
    return envBrowser

  when defined(windows):
    let candidates = [
      r"C:\Program Files\Google\Chrome\Application\chrome.exe",
      r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
      getEnv("LOCALAPPDATA") / r"Google\Chrome\Application\chrome.exe",
      r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
      r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"
    ]
    for path in candidates:
      if fileExists(path):
        return path
    for exe in ["chrome.exe", "chromium.exe", "msedge.exe"]:
      let found = findExe(exe)
      if found.len > 0:
        return found
  elif defined(macosx):
    let candidates = [
      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
      "/Applications/Chromium.app/Contents/MacOS/Chromium",
      "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
    ]
    for path in candidates:
      if fileExists(path):
        return path
  else:
    for exe in ["chromium", "chromium-browser", "google-chrome",
                "google-chrome-stable", "brave-browser", "microsoft-edge"]:
      let found = findExe(exe)
      if found.len > 0:
        return found
    for path in ["/usr/bin/chromium", "/usr/bin/google-chrome",
                 "/snap/bin/chromium"]:
      if fileExists(path):
        return path

  raise newException(
    IOError,
    "No Chrome, Chromium, Brave, or Edge binary found. " &
    "Install Google Chrome or Chromium, pass --browser=<path>, or set APP_MANAGER_BROWSER."
  )

proc waitForActivePort*(process: Process; profileDir: string;
                        timeoutMs = 8000): int =
  ## Polls <profileDir>/DevToolsActivePort written by Chrome when port=0.
  let portFile = profileDir / "DevToolsActivePort"
  let deadline = epochTime() + float(timeoutMs) / 1000.0
  while epochTime() < deadline:
    if fileExists(portFile):
      try:
        let lines = splitLines(readFile(portFile))
        if lines.len > 0 and lines[0].strip().len > 0:
          return parseInt(lines[0].strip())
      except CatchableError:
        discard
    if not process.running():
      raise newException(
        IOError,
        "Headless browser exited unexpectedly before opening DevToolsActivePort. " &
        "If running as root in Linux/Docker, set APP_MANAGER_CHROME_NO_SANDBOX=1."
      )
    sleep(25)
  raise newException(
    IOError,
    fmt"Timed out waiting for Chrome DevToolsActivePort at {portFile}."
  )

proc closeBrowser*(launched: LaunchedBrowser) =
  ## Terminates the browser subprocess and deletes its temporary profile dir.
  try:
    if launched.process != nil:
      if launched.process.waitForExit(timeout = 1200) == -1 and launched.process.running():
        launched.process.terminate()
        if launched.process.waitForExit(timeout = 1500) == -1 and launched.process.running():
          launched.process.kill()
          discard launched.process.waitForExit(timeout = 1000)
      launched.process.close()
  except CatchableError:
    discard
  if launched.profileDir.len > 0:
    for attempt in 0 ..< 40:
      if not dirExists(launched.profileDir):
        break
      try:
        removeDir(launched.profileDir)
      except CatchableError:
        if attempt < 39:
          sleep(50)

proc launchHeadlessBrowser*(cfg: BrowserConfig; htmlPath: string): LaunchedBrowser =
  ## Launches headless Chrome/Chromium pointed at htmlPath using an isolated
  ## temporary profile. Caller MUST call closeBrowser(launched) inside defer:.
  if not fileExists(htmlPath):
    raise newException(IOError, fmt"Input HTML file does not exist: {htmlPath}")

  let normalized = absolutePath(htmlPath).replace("\\", "/")
  let fileUrl =
    if normalized.startsWith("/"): "file://" & normalized
    else: "file:///" & normalized

  let stamp = int64(epochTime() * 1000.0)
  let profileDir = getTempDir() / fmt"app_manager_bake_{getCurrentProcessId()}_{stamp}"
  createDir(profileDir)

  var args = @[
    "--headless=new",
    fmt"--remote-debugging-port={cfg.port}",
    fmt"--user-data-dir={profileDir}",
    "--no-first-run",
    "--no-default-browser-check",
    "--disable-gpu",
    "--disable-extensions",
    "--disable-background-networking",
    "--disk-cache-size=1",
    "--allow-file-access-from-files"
  ]
  if getEnv("APP_MANAGER_CHROME_NO_SANDBOX") == "1":
    args.add("--no-sandbox")
  args.add(fileUrl)

  let process = startProcess(cfg.browserBin, args = args, options = {poUsePath})
  var launched = LaunchedBrowser(process: process, profileDir: profileDir, port: cfg.port)
  try:
    if cfg.port == 0:
      launched.port = waitForActivePort(process, profileDir, cfg.timeoutMs)
  except CatchableError as e:
    closeBrowser(launched)
    raise e
  result = launched
