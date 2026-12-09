## App Manager backend core.
##
## Two modes:
##   app-manager-core          JSON bridge over stdio (used by the GUI)
##   app-manager-core --cli    human-readable list in the terminal

import std/os
import collectors, protocol

when isMainModule:
  if paramCount() >= 1 and paramStr(1) == "--cli":
    cliMain()
  else:
    serve()
