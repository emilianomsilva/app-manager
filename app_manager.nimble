# Package
version       = "0.1.0"
author        = "Emiliano M. Silva"
description   = "App Manager: list and manage every installed application on Debian-based Linux (APT, Snap, Flatpak, AppImage and manual binaries) in one native binary"
license       = "AGPL-3.0"

# Dependencies
requires "nim >= 2.0.0"

task bake, "Regenerate the embedded UI layout from ui/app_manager.html (requires Chrome/Chromium)":
  mkDir("build")
  exec "nim c -d:release -o:build/bake_ui native/tools/extractor/extractor_main.nim"
  exec "build/bake_ui ui/app_manager.html -o:ui/app_manager.ssir.json --w1=980 --h1=560 --w2=1200 --h2=800"

task test, "Run the headless GUI state tests":
  mkDir("build")
  exec "nim c -r -o:build/test_gui_state tests/test_gui_state.nim"

task release, "Build the release binary as ./app-manager":
  exec "nim c -d:release -o:app-manager native_main.nim"
