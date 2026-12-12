## End-to-end HTML/CSS -> *.ssir.json orchestrator (pure Nim + headless Chrome CDP).

import std/[json, os, strutils]
import ./[browser_detect, cdp_session, ir_validator]

type
  ExtractOptions* = object
    inputHtml*: string
    outputIr*: string
    themeOut*: string
    browserPath*: string
    w1*: int
    h1*: int
    w2*: int
    h2*: int
    port*: int
    timeoutMs*: int

proc defaultExtractOptions*(inputHtml, outputIr: string): ExtractOptions =
  result = ExtractOptions(
    inputHtml: inputHtml,
    outputIr: outputIr,
    browserPath: "",
    w1: 1000,
    h1: 700,
    w2: 1200,
    h2: 800,
    port: 0,
    timeoutMs: 8000
  )

proc extractHtmlToIr*(opts: ExtractOptions): JsonNode =
  ## Runs headless browser extraction and validates the resulting ScreenIR JSON.
  if opts.w1 <= 0 or opts.h1 <= 0 or opts.w2 <= 0 or opts.h2 <= 0:
    raise newException(ValueError, "Reference viewport dimensions must be positive.")
  if opts.w1 == opts.w2 or opts.h1 == opts.h2:
    raise newException(ValueError, "Reference viewports R1 and R2 must differ in both width and height.")

  let bin = detectBrowser(opts.browserPath)
  let cfg = BrowserConfig(
    browserBin: bin,
    port: opts.port,
    w1: opts.w1,
    h1: opts.h1,
    w2: opts.w2,
    h2: opts.h2,
    timeoutMs: opts.timeoutMs
  )
  let ir = extractScreenIr(cfg, opts.inputHtml)
  let errs = validateIrJson(ir)
  if errs.len > 0:
    raise newException(
      ValueError,
      "Extracted IR failed validation:\n  - " & errs.join("\n  - ")
    )
  result = ir

proc runExtract*(opts: ExtractOptions) =
  ## Extracts opts.inputHtml, validates, and writes formatted JSON to opts.outputIr.
  let ir = extractHtmlToIr(opts)
  let outDir = parentDir(opts.outputIr)
  if outDir.len > 0 and not dirExists(outDir):
    createDir(outDir)
  writeFile(opts.outputIr, pretty(ir, indent = 2) & "\n")
  if opts.themeOut.len > 0 and ir.hasKey("themeTokens"):
    let tDir = parentDir(opts.themeOut)
    if tDir.len > 0 and not dirExists(tDir): createDir(tDir)
    let doc = %*{"schemaVersion": "2.0.0", "themeTokens": ir["themeTokens"]}
    writeFile(opts.themeOut, pretty(doc, indent = 2) & "\n")

when isMainModule:
  import std/[parseopt, strformat]
  var opts = defaultExtractOptions("", "build/main.ssir.json")
  var parser = initOptParser(commandLineParams())
  for kind, key, val in parser.getopt():
    case kind
    of cmdArgument:
      if opts.inputHtml.len == 0:
        opts.inputHtml = key
    of cmdShortOption:
      if key == "o" and val.len > 0:
        opts.outputIr = val
    of cmdLongOption:
      case key
      of "out": opts.outputIr = val
      of "theme-out": opts.themeOut = val
      of "browser": opts.browserPath = val
      of "w1": opts.w1 = parseInt(val)
      of "h1": opts.h1 = parseInt(val)
      of "w2": opts.w2 = parseInt(val)
      of "h2": opts.h2 = parseInt(val)
      of "port": opts.port = parseInt(val)
      of "timeout": opts.timeoutMs = parseInt(val)
      else:
        stderr.writeLine(fmt"Unknown option: --{key}")
        quit(1)
    of cmdEnd:
      discard

  if opts.inputHtml.len == 0:
    stderr.writeLine("Usage: extractor_main <input.html> [-o:<out.ssir.json>] [--browser=<path>]")
    quit(1)
  try:
    runExtract(opts)
    echo fmt"Extracted and validated {opts.outputIr} ({opts.w1}x{opts.h1} & {opts.w2}x{opts.h2})."
  except CatchableError as e:
    stderr.writeLine("EXTRACT ERROR: " & e.msg)
    quit(1)
