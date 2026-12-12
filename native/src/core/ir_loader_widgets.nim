## Pure JSON Parsers for Formatted Tables (TableSpec) and Form Controls (FormControlSpec).
## Layer 2 (core): imports contracts/*, ir_loader_v2, and std/json ONLY.

import std/json
import contracts/[geometry, style, widget_types]
import ./ir_loader_v2

func parseColAlign(s: string): TextAlign =
  case s
  of "left": taLeft
  of "center": taCenter
  of "right": taRight
  else: raise newException(ValueError, "Unknown table column align: " & s)

proc parseTableSpec*(n: JsonNode): tuple[spec: TableSpec; initState: TableState] =
  if n == nil or n.kind != JObject:
    raise newException(ValueError, "Expected TableSpec JSON object.")
  var cols: seq[TableColSpec] = @[]
  for c in n["columns"]:
    cols.add(TableColSpec(
      title: c["title"].getStr(),
      width: max(1.0'f32, numF32(c["width"])),
      align: parseColAlign(c["align"].getStr()),
      sortable: c.getOrDefault("sortable").getBool(true)
    ))
  var rows: seq[seq[string]] = @[]
  if n.hasKey("initialRows") and n["initialRows"].kind == JArray:
    for r in n["initialRows"]:
      var row: seq[string] = @[]
      for cell in r: row.add(cell.getStr())
      rows.add(row)
  let spec = TableSpec(
    columns: cols, initialRows: rows,
    headerHeight: max(16.0'f32, numF32(n["headerHeight"])),
    rowHeight: max(14.0'f32, numF32(n["rowHeight"])),
    cellPaddingX: max(0.0'f32, numF32(n["cellPaddingX"])),
    headerBgColor: parseColor(n["headerBgColor"]),
    headerTextColor: parseColor(n["headerTextColor"]),
    rowEvenBgColor: parseColor(n["rowEvenBgColor"]),
    rowOddBgColor: parseColor(n["rowOddBgColor"]),
    rowHoverColor: parseColor(n["rowHoverColor"]),
    rowSelectedColor: parseColor(n["rowSelectedColor"]),
    gridLineColor: parseColor(n["gridLineColor"]),
    scrollbarThumbColor: parseColor(n["scrollbarThumbColor"]),
    scrollbarTrackColor: (if n.hasKey("scrollbarTrackColor"): parseColor(n["scrollbarTrackColor"]) else: Color()),
    scrollbarWidth: (if n.hasKey("scrollbarWidth"): max(1.0'f32, numF32(n["scrollbarWidth"])) else: 10.0'f32),
    scrollbarRadius: (if n.hasKey("scrollbarRadius"): max(0.0'f32, numF32(n["scrollbarRadius"])) else: 4.0'f32)
  )
  let st = TableState(rows: rows, scrollY: 0.0'f32, selectedRow: -1'i32, hoveredRow: -1'i32, sortCol: -1'i32)
  result = (spec, st)

proc parseFormControlSpec*(n: JsonNode): FormControlSpec =
  if n == nil or n.kind != JObject:
    raise newException(ValueError, "Expected FormControlSpec JSON object.")
  var opts: seq[string] = @[]
  if n.hasKey("options") and n["options"].kind == JArray:
    for o in n["options"]: opts.add(o.getStr())
  let sMin = if n.hasKey("sliderMin"): numF32(n["sliderMin"]) else: 0.0'f32
  let sMax = if n.hasKey("sliderMax"): max(sMin + 0.0001'f32, numF32(n["sliderMax"])) else: 100.0'f32
  let sVal = if n.hasKey("sliderValue"): clamp(numF32(n["sliderValue"]), sMin, sMax) else: sMin
  result = FormControlSpec(
    checked: n.getOrDefault("checked").getBool(false),
    radioGroup: (if n.hasKey("radioGroup"): n["radioGroup"].getStr() else: ""),
    sliderMin: sMin, sliderMax: sMax,
    sliderStep: (if n.hasKey("sliderStep"): max(0.0'f32, numF32(n["sliderStep"])) else: 1.0'f32),
    sliderValue: sVal,
    options: opts,
    selectedIndex: (if n.hasKey("selectedIndex"): int32(n["selectedIndex"].getInt()) else: (if opts.len > 0: 0'i32 else: -1'i32)),
    accentColor: (if n.hasKey("accentColor"): parseColor(n["accentColor"]) else: Color(r: 16'u8, g: 185'u8, b: 129'u8, a: 255'u8))
  )
