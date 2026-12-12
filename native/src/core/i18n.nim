## Pure runtime i18n catalog loader, 5-step fallback lookup, single-pass
## {param} interpolation, pluralization, and UTF-8-safe overflow fitting.
## Specification: docs/07_I18N_AND_L10N_SPEC.md.

import std/[json, strutils, tables, unicode]
import contracts/[i18n_types, nodes, style]
import ./text_utf8

type
  I18nStore* = object
    catalogs*: Table[string, LocaleCatalog]
    activeLocale*: string
    fallbackLocale*: string

func parseDirection(s: string): LayoutDirection =
  case s
  of "ltr": ldLtr
  of "rtl": ldRtl
  else: raise newException(ValueError, "Unknown locale direction: " & s)

proc parseLocaleCatalogJson*(root: JsonNode): LocaleCatalog =
  ## Parses a pre-parsed locale catalog JSON object into a LocaleCatalog.
  if root == nil or root.kind != JObject:
    raise newException(ValueError, "Locale catalog root must be a JSON object.")
  let ver = root["schemaVersion"].getStr()
  if ver != I18nSchemaVersion:
    raise newException(ValueError, "Unsupported i18n schemaVersion: " & ver)
  var msgs = initTable[string, Message]()
  let msgObj = root["messages"]
  if msgObj.kind != JObject:
    raise newException(ValueError, "Locale catalog messages must be a JSON object.")
  for key, val in msgObj.pairs:
    if val.kind == JString:
      msgs[key] = Message(kind: mkText, text: val.getStr())
    elif val.kind == JObject:
      let hasZ = val.hasKey("zero")
      let hasO = val.hasKey("one")
      let hasT = val.hasKey("two")
      let hasF = val.hasKey("few")
      let hasM = val.hasKey("many")
      msgs[key] = Message(
        kind: mkPlural,
        zero: if hasZ: val["zero"].getStr() else: "",
        one: if hasO: val["one"].getStr() else: "",
        two: if hasT: val["two"].getStr() else: "",
        few: if hasF: val["few"].getStr() else: "",
        many: if hasM: val["many"].getStr() else: "",
        other: val["other"].getStr(),
        hasZero: hasZ, hasOne: hasO, hasTwo: hasT, hasFew: hasF, hasMany: hasM
      )
    else:
      raise newException(ValueError, "Invalid message entry for key: " & key)
  result = LocaleCatalog(
    schemaVersion: ver,
    locale: root["locale"].getStr(),
    displayName: root["displayName"].getStr(),
    direction: parseDirection(root["direction"].getStr()),
    messages: msgs
  )

proc parseLocaleCatalog*(jsonStr: string): LocaleCatalog =
  ## Parses a locales/<bcp47>.json string into a LocaleCatalog.
  result = parseLocaleCatalogJson(parseJson(jsonStr))

proc initI18nStore*(fallbackLocale = "en-US"; activeLocale = "en-US"): I18nStore =
  result = I18nStore(
    catalogs: initTable[string, LocaleCatalog](),
    activeLocale: activeLocale,
    fallbackLocale: fallbackLocale
  )

proc registerCatalog*(store: var I18nStore; cat: LocaleCatalog) =
  store.catalogs[cat.locale] = cat

func findParam(params: openArray[(string, string)]; key: string): tuple[found: bool, val: string] =
  for pair in params:
    if pair[0] == key:
      return (true, pair[1])
  result = (false, "")

func interpolate*(tmpl: string; params: openArray[(string, string)]): string =
  ## Single-pass {param} substitution with {{ and }} literal brace escaping.
  var outStr = newStringOfCap(tmpl.len)
  var i = 0
  while i < tmpl.len:
    let ch = tmpl[i]
    if ch == '{':
      if i + 1 < tmpl.len and tmpl[i + 1] == '{':
        outStr.add('{')
        i += 2
        continue
      let endIdx = tmpl.find('}', i + 1)
      if endIdx >= 0:
        let key = tmpl[i + 1 ..< endIdx]
        let (ok, val) = findParam(params, key)
        if ok:
          outStr.add(val)
        else:
          outStr.add(tmpl[i .. endIdx])
        i = endIdx + 1
        continue
    elif ch == '}':
      if i + 1 < tmpl.len and tmpl[i + 1] == '}':
        outStr.add('}')
        i += 2
        continue
    outStr.add(ch)
    inc i
  result = outStr

proc lookupMessage*(store: I18nStore; key: string): tuple[found: bool, msg: Message] =
  ## Looks up key along activeLocale -> baseLang -> fallbackLocale.
  if store.activeLocale in store.catalogs:
    let cat = store.catalogs[store.activeLocale]
    if key in cat.messages:
      return (true, cat.messages[key])
  let dash = store.activeLocale.find('-')
  if dash > 0:
    let baseLang = store.activeLocale[0 ..< dash]
    if baseLang != store.activeLocale and baseLang in store.catalogs:
      let cat = store.catalogs[baseLang]
      if key in cat.messages:
        return (true, cat.messages[key])
  if store.fallbackLocale.len > 0 and store.fallbackLocale in store.catalogs:
    let cat = store.catalogs[store.fallbackLocale]
    if key in cat.messages:
      return (true, cat.messages[key])
  result = (false, Message(kind: mkText, text: ""))

proc resolveText*(store: I18nStore; key: string;
                  params: openArray[(string, string)] = [];
                  htmlFallback = ""): string =
  ## Resolves a message key using the 5-step fallback chain and interpolates params.
  let (found, msg) = lookupMessage(store, key)
  var tmpl = ""
  if found:
    case msg.kind
    of mkText: tmpl = msg.text
    of mkPlural: tmpl = msg.other
  elif htmlFallback.len > 0:
    tmpl = htmlFallback
  else:
    tmpl = key
  result = interpolate(tmpl, params)

func cldrPluralCategory*(locale: string; count: int32): string =
  ## Returns CLDR cardinal category ("zero","one","two","few","many","other") for count.
  let n = abs(count)
  let dash = locale.find('-')
  let lang = (if dash > 0: locale[0 ..< dash] else: locale).toLowerAscii()
  if lang == "ar":
    if n == 0'i32: return "zero"
    elif n == 1'i32: return "one"
    elif n == 2'i32: return "two"
    let mod100 = n mod 100'i32
    if mod100 >= 3'i32 and mod100 <= 10'i32: return "few"
    elif mod100 >= 11'i32 and mod100 <= 99'i32: return "many"
    return "other"
  elif lang in ["ru", "uk", "sr", "hr"]:
    let mod10 = n mod 10'i32
    let mod100 = n mod 100'i32
    if mod10 == 1'i32 and mod100 != 11'i32: return "one"
    elif mod10 >= 2'i32 and mod10 <= 4'i32 and (mod100 < 12'i32 or mod100 > 14'i32): return "few"
    return "many"
  elif lang in ["pt", "fr"]:
    return if n <= 1'i32: "one" else: "other"
  result = if n == 1'i32: "one" else: "other"

proc resolvePlural*(store: I18nStore; key: string; count: int32;
                    params: openArray[(string, string)] = [];
                    htmlFallback = ""): string =
  ## Resolves a CLDR pluralized message entry and injects {count}.
  let (found, msg) = lookupMessage(store, key)
  var tmpl = ""
  if found:
    case msg.kind
    of mkText:
      tmpl = msg.text
    of mkPlural:
      let cat = cldrPluralCategory(store.activeLocale, count)
      if count == 0'i32 and msg.hasZero:
        tmpl = msg.zero
      elif cat == "zero" and msg.hasZero:
        tmpl = msg.zero
      elif cat == "one" and msg.hasOne:
        tmpl = msg.one
      elif cat == "two" and msg.hasTwo:
        tmpl = msg.two
      elif cat == "few" and msg.hasFew:
        tmpl = msg.few
      elif cat == "many" and msg.hasMany:
        tmpl = msg.many
      elif abs(count) == 1'i32 and msg.hasOne:
        tmpl = msg.one
      else:
        tmpl = msg.other
  elif htmlFallback.len > 0:
    tmpl = htmlFallback
  else:
    tmpl = key

  var merged = newSeqOfCap[(string, string)](params.len + 1)
  var hasCount = false
  for p in params:
    if p[0] == "count":
      hasCount = true
    merged.add(p)
  if not hasCount:
    merged.add(("count", $count))
  result = interpolate(tmpl, merged)

proc applyLocale*(screen: var ScreenIR; store: I18nStore) =
  ## Updates displayText and displayPlaceholder on every node for activeLocale.
  for i in 0 .. screen.nodes.high:
    if screen.nodes[i].i18nKey.len > 0:
      screen.nodes[i].displayText = resolveText(
        store, screen.nodes[i].i18nKey, [], screen.nodes[i].text
      )
    else:
      screen.nodes[i].displayText = screen.nodes[i].text
    if screen.nodes[i].placeholderI18nKey.len > 0:
      screen.nodes[i].displayPlaceholder = resolveText(
        store, screen.nodes[i].placeholderI18nKey, [], screen.nodes[i].placeholder
      )
    else:
      screen.nodes[i].displayPlaceholder = screen.nodes[i].placeholder

proc fitEllipsis(text: string; maxWidth, fontSize: float32; fontWeight: int32;
                 measure: TextMeasurer): tuple[fittedText: string, fittedFontSize: float32, needsClip: bool] =
  if maxWidth <= 0.0'f32:
    return ("", fontSize, true)
  if measure(text, fontSize, fontWeight) <= maxWidth:
    return (text, fontSize, false)
  const dots = "..."
  if measure(dots, fontSize, fontWeight) > maxWidth:
    return ("", fontSize, true)
  var lo = 0'i32
  var hi = int32(text.runeLen)
  while lo < hi:
    let mid = (lo + hi + 1'i32) div 2'i32
    let candidate = runeSlice(text, 0'i32, mid) & dots
    if measure(candidate, fontSize, fontWeight) <= maxWidth:
      lo = mid
    else:
      hi = mid - 1'i32
  result = (runeSlice(text, 0'i32, lo) & dots, fontSize, false)

proc fitTextToWidth*(text: string; maxWidth, fontSize: float32; fontWeight: int32;
                     policy: OverflowPolicy; minFontSize: float32;
                     measure: TextMeasurer): tuple[fittedText: string, fittedFontSize: float32, needsClip: bool] =
  ## Enforces runtime text overflow policy safely on UTF-8 rune boundaries.
  case policy
  of opClip:
    result = (text, fontSize, true)
  of opEllipsis:
    result = fitEllipsis(text, maxWidth, fontSize, fontWeight, measure)
  of opShrinkToFit:
    var sz = fontSize
    while sz > minFontSize and measure(text, sz, fontWeight) > maxWidth:
      sz = max(minFontSize, sz - 0.5'f32)
    if measure(text, sz, fontWeight) <= maxWidth:
      result = (text, sz, false)
    else:
      result = fitEllipsis(text, maxWidth, minFontSize, fontWeight, measure)
