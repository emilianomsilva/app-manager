## App Manager entry point.
##
##   app-manager            native desktop UI
##   app-manager --cli      human-readable list in the terminal

import std/os
import collectors
import gui_main

when isMainModule:
  if paramCount() >= 1 and paramStr(1) == "--cli":
    cliMain()
  else:
    runGui()
