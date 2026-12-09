## JSON bridge over stdio: line-delimited requests and responses.
##
##   {"id": 1, "method": "list_apps", "params": {}}
##   {"id": 1, "ok": true, "result": [...]}
##   {"id": 1, "ok": false, "error": {"code": "not_found", "path": "..."}}

import std/[json, strutils]
import collectors, actions

proc getStr(node: JsonNode, key: string, default = ""): string =
  if node != nil and node.kind == JObject and node.hasKey(key) and
      node[key].kind == JString:
    node[key].getStr()
  else:
    default

proc appToJson(app: App): JsonNode =
  result = newJObject()
  result["kind"] = %app.kind
  result["name"] = %app.name
  result["detail"] = %app.detail
  result["source"] = %app.source
  result["path"] = %app.path
  result["desktop"] = %app.desktop

proc appFromJson(node: JsonNode): App =
  App(kind: getStr(node, "kind"),
      name: getStr(node, "name"),
      detail: getStr(node, "detail"),
      source: getStr(node, "source"),
      path: getStr(node, "path"),
      desktop: getStr(node, "desktop"))

proc handle(request: JsonNode, shouldQuit: var bool): JsonNode =
  result = newJObject()
  let requestId = request{"id"}
  result["id"] = if requestId.isNil: newJNull() else: requestId
  result["ok"] = %false
  try:
    let methodName = getStr(request, "method")
    let params = request{"params"}
    case methodName
    of "ping":
      result["ok"] = %true
      result["result"] = %"pong"
    of "list_apps":
      var apps = newJArray()
      for app in collectApps():
        apps.add appToJson(app)
      result["ok"] = %true
      result["result"] = apps
    of "open_app":
      openApp(appFromJson(params{"app"}))
      result["ok"] = %true
      result["result"] = %true
    of "remove_app":
      removeApp(appFromJson(params{"app"}))
      result["ok"] = %true
      result["result"] = %true
    of "rename_appimage":
      let renamed = renameAppImage(appFromJson(params{"app"}),
                                   getStr(params, "new_name"))
      result["ok"] = %true
      result["result"] = %renamed
    of "update_appimage":
      updateAppImage(appFromJson(params{"app"}))
      result["ok"] = %true
      result["result"] = %true
    of "shutdown":
      result["ok"] = %true
      result["result"] = %true
      shouldQuit = true
    else:
      result["error"] = %*{"code": "unknown_method", "method": methodName}
  except ActionError as e:
    var error = newJObject()
    error["code"] = %e.code
    for (key, value) in e.fields:
      error[key] = %value
    result["error"] = error
  except CatchableError as e:
    result["error"] = %*{"code": "internal", "err": e.msg}

proc serve*() =
  ## Read requests from stdin and write responses to stdout until EOF.
  var line: string
  var shouldQuit = false
  while not shouldQuit and stdin.readLine(line):
    if line.strip().len == 0:
      continue
    var request: JsonNode
    try:
      request = parseJson(line)
    except ValueError:
      var response = newJObject()
      response["id"] = newJNull()
      response["ok"] = %false
      response["error"] = %*{"code": "bad_json"}
      stdout.writeLine($response)
      stdout.flushFile()
      continue
    let response = handle(request, shouldQuit)
    stdout.writeLine($response)
    stdout.flushFile()
