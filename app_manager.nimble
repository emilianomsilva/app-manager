# Package
version       = "0.1.0"
author        = "Emiliano M. Silva"
description   = "App Manager: list and manage every installed application on Debian-based Linux (APT, Snap, Flatpak, AppImage and manual binaries) in one native binary"
license       = "AGPL-3.0"

# Dependencies
requires "nim >= 2.4.0"
requires "shapeshifter >= 0.5.0"

task test, "Run the headless GUI state tests":
  mkDir("build")
  exec "nim c -r -o:build/test_gui_state tests/test_gui_state.nim"

task release, "Build the release binary as ./app-manager":
  exec "nim c -d:release -o:app-manager native_main.nim"
