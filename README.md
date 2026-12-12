<p align="center">
  <img src="assets/app-manager.svg" width="128" alt="App Manager icon">
</p>

<h1 align="center">App Manager</h1>

<p align="center">
  List, open, and remove every application installed on a Debian-based Linux machine.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Nim-2.0%2B-FFE953?logo=nim&logoColor=black" alt="Nim">
  <img src="https://img.shields.io/badge/Platform-Linux-FCC624?logo=linux&logoColor=black" alt="Linux">
  <img src="https://img.shields.io/badge/Runtime-Single%20binary-blue" alt="Single binary">
  <img src="https://img.shields.io/badge/APT-Snap-Flatpak-AppImage-blue" alt="Package sources">
</p>

## Overview

App Manager scans the system and shows every installed application in a single
sortable table: manually installed APT packages, Snap, Flatpak, `.AppImage`
files, and untracked local binaries (curl, cargo, `/opt`). From there you can
filter by source, search by name/version/path, launch applications, and remove
them with the native command of each package manager.

The whole application — interface, system scanning and management actions — is
one native Nim binary. There is no Python, no web view and no browser at
runtime: the window layout is baked into the binary at build time.

## Features

- **Five sources in one list:** manually installed APT packages, Snap, Flatpak,
  `.AppImage` files, and manual binaries (local/curl/cargo/`/opt`).
- **Filter and search:** a source dropdown that only lists kinds actually
  present on this machine (plus "All"), plus a case-insensitive search field.
- **Sortable table:** click a column header to sort; double-click a row (or
  press Enter) to open the application.
- **Open:** launches each app with its native command (`snap run`,
  `flatpak run`, the executable itself, etc.).
- **Remove:** `pkexec apt remove`, `snap remove`, `flatpak uninstall`, or direct
  deletion for AppImages and manual binaries, always behind a confirmation dialog.
- **AppImage integration:** rename integrated AppImages by editing their
  `.desktop` file and update them through AppImageLauncher.
- **English UI via i18n catalogs:** all strings resolve through the locale
  catalogs in `locales/` (en-US active; pt-BR retained in the tree).
- **Fast startup:** the collectors run in parallel; the dpkg ownership check is
  batched into a single query.

## Install

One-line install (downloads `install.sh`, builds the binary with Nim, and
installs it into `~/.local/bin/`):

```bash
curl -fsSL https://github.com/emilianomsilva/app-manager/raw/refs/heads/main/install.sh | bash
```

Then open **App Manager** from the applications menu, or run:

```bash
app-manager
```

### Manual install

```bash
git clone https://github.com/emilianomsilva/app-manager.git
cd app-manager
./install.sh
```

## Development

The source tree is the default development directory:

```
app-manager/
├── native_main.nim      # entry point: GUI, or --cli for the terminal list
├── gui_main.nim         # native window/platform loop, worker threads
├── gui_state.nim        # headless UI state machine (filter, dialogs, effects)
├── core/                # system collectors and actions
│   ├── collectors.nim   # App type and parallel system collectors
│   └── actions.nim      # open, remove, rename, update
├── ui/
│   ├── app_manager.html       # window layout source (design)
│   └── app_manager.ssir.json  # baked layout embedded in the binary
├── locales/             # en-US and pt-BR UI strings
├── native/              # embedded native UI engine (windowing, rendering, text)
├── assets/              # desktop entry and SVG icon
├── tests/               # headless tests for the UI state machine
├── install.sh           # builds and installs the single binary
├── app_manager.nimble   # build / test / bake tasks
├── nim.cfg              # strict compiler settings
├── LICENSE
└── .gitignore
```

Build and run (Nim 2.0+):

```bash
nimble release      # produces ./app-manager
./app-manager
./app-manager --cli # same list, human-readable, in the terminal
```

Run the tests:

```bash
nimble test
```

After editing the source, run `./install.sh` again to refresh the installed
binary.

### Changing the window layout

The layout in `ui/app_manager.html` is baked into `ui/app_manager.ssir.json`
and embedded in the binary. After editing the HTML, regenerate the baked
layout (this step needs Chrome or Chromium installed; it is not needed to
build or run the app):

```bash
nimble bake
```

The runtime needs no browser: the baked layout is plain data consumed by the
native engine in `native/`.

## Requirements

- A Debian-based Linux distribution (Debian, Ubuntu, and derivatives).
- To build: Nim 2.0+.
- Optional, only for rebaking the layout after HTML edits: Chrome/Chromium.
- `apt-mark`, `dpkg-query`, `dpkg`, and optionally `snap`, `flatpak`, and
  AppImageLauncher. Missing tools are skipped automatically.

## License

AGPL-3.0 — see [LICENSE](LICENSE). The embedded engine copy in
`native/` retains its upstream MIT license (`native/LICENSE`).
