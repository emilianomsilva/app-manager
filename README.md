<p align="center">
  <img src="assets/app-manager.svg" width="128" alt="App Manager icon">
</p>

<h1 align="center">App Manager</h1>

<p align="center">
  List, open, and remove every application installed on a Debian-based Linux machine.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Nim-2.4%2B-FFE953?logo=nim&logoColor=black" alt="Nim">
  <img src="https://img.shields.io/badge/Platform-Linux-FCC624?logo=linux&logoColor=black" alt="Linux">
</p>

## Overview

App Manager scans the system and shows every installed application in a single
sortable table: manually installed APT packages, Snap, Flatpak, `.AppImage`
files, and untracked local binaries (curl, cargo, `/opt`). From there you can
filter by source, search by name/version/path, launch applications, and remove
them with the native command of each package manager.

The whole application — interface, system scanning and management actions — is
one native Nim binary. There is no Python, no web view and no browser at
runtime — and none at build time either: the entire UI is a declarative
widget tree built with the [shapeshifter](https://github.com/emilianomsilva/shapeshifter)
widget layer (`buildTree` in `gui_state.nim`), compiled straight into the
binary.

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
  `.desktop` file, and update one by picking a newer downloaded file in the
  native file picker — the installed file is replaced in place (name and
  menu entry kept), after a confirmation dialog.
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
├── gui_state.nim        # headless state machine + buildTree() widget tree
├── woff_font.nim        # WOFF -> sfnt decoder for the embedded fonts
├── core/                # system collectors and actions
│   ├── collectors.nim   # App type and parallel system collectors
│   └── actions.nim      # open, remove, rename, update
├── locales/             # en-US and pt-BR UI strings
├── assets/              # desktop entry, SVG icon, embedded Ubuntu fonts
│   └── fonts/           # .ttf sources + .woff as embedded in the binary
├── tests/               # headless tests for the UI state machine
├── install.sh           # builds and installs the single binary
├── app_manager.nimble   # build / test tasks (depends on shapeshifter)
├── nim.cfg              # strict compiler settings
├── LICENSE
└── .gitignore
```

The UI engine (windowing, OpenGL rendering, fonts, widgets) comes from the
**shapeshifter** Nimble package — it is not vendored in this repo. Install it
once into your local Nimble directory:

```bash
nimble install shapeshifter   # or: cd <shapeshifter clone> && nimble install
```

Build and run (Nim 2.4+, with `shapeshifter` installed via Nimble):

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

### Release footprint

The release profile (`nim.cfg`) is tuned for a small, single-file binary:

- LTO + `--gc-sections` + link-time `-s` drop dead code and symbol tables;
  `-fno-unwind-tables`/`-fno-asynchronous-unwind-tables` drop `.eh_frame`
  (Nim exceptions are `setjmp`-based, so nothing needs C++ unwind tables).
- Imports are the narrow shapeshifter modules the screen actually uses
  (`contracts/…`, `core/…`, `widgets/[catalog, reconciler, …]`) instead of
  the umbrella barrel.
- The Ubuntu faces are embedded as **WOFF** (`assets/fonts/*.woff`, 328 KB
  instead of 672 KB of raw TTF) and expanded once at startup by
  `woff_font.decodeWoff`; decompression uses the system zlib dynamically, so
  the executable gains no link-time dependency.
- The profile also defines `useMalloc`: ORC's own page pool keeps freed pages,
  which left the process at ~104 MB RSS; routing allocations through glibc
  malloc returns them after rebuilds (~87 MB idle).

Measured on the same machine against the previous baked-layout build:

| Metric | Before | Now |
|---|---:|---:|
| Binary size | 1.603.224 B | 1.466.528 B |
| Idle RSS | 87.8 MB | 86.7 MB |
| Idle CPU | ~0.1–1.8% | ~0.2% |
| CLI startup | ~530 ms | ~530 ms |

The `.woff` files are generated from the `.ttf` sources with fontTools
(`f = TTFont(src); f.flavor = "woff"; f.save(dst)`).

### Changing the window layout

The whole window is a declarative shapeshifter widget tree: edit
`buildTree` (and the dialog builders) in `gui_state.nim` — header, filter
bar, table, action bar, status bar and the two modal dialogs are ordinary
`container`/`row`/`column`/`button`/`select`/`textInput`/`table`/`dialog`
widgets themed by `appTheme()`. State changes rebuild the tree; the widget
reconciler preserves caret, scroll, sort and selection across rebuilds.
No HTML, no baking step, no browser at any point.

## Requirements

- A Debian-based Linux distribution (Debian, Ubuntu, and derivatives).
- To build: Nim 2.4+ and the `shapeshifter` Nimble package installed
  (`nimble install shapeshifter`); `install.sh` does this for you.
- `apt-mark`, `dpkg-query`, `dpkg`, and optionally `snap`, `flatpak`, and
  AppImageLauncher. Missing tools are skipped automatically.
- `zenity` or `kdialog` (optional) for the native file picker used when
  updating an AppImage; without one, Update reports that no picker is
  available.

## License

AGPL-3.0 — see [LICENSE](LICENSE). The shapeshifter engine/widgets are an
external MIT-licensed Nimble dependency (see its own LICENSE).
