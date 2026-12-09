<p align="center">
  <img src="assets/app-manager.svg" width="128" alt="App Manager icon">
</p>

<h1 align="center">App Manager</h1>

<p align="center">
  List, open, and remove every application installed on a Debian-based Linux machine.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Nim-2.0%2B-FFE953?logo=nim&logoColor=black" alt="Nim">
  <img src="https://img.shields.io/badge/Python-3.10%2B-3776AB?logo=python&logoColor=white" alt="Python">
  <img src="https://img.shields.io/badge/PySide6-Qt%206-41CD52?logo=qt&logoColor=white" alt="PySide6">
  <img src="https://img.shields.io/badge/uv-PEP%20723-2E7C32" alt="uv">
  <img src="https://img.shields.io/badge/Platform-Linux-FCC624?logo=linux&logoColor=black" alt="Linux">
  <img src="https://img.shields.io/badge/APT-Snap-Flatpak-AppImage-blue" alt="Package sources">
</p>

## Overview

App Manager scans the system and shows every installed application in a single
sortable table: manually installed APT packages, Snap, Flatpak, `.AppImage`
files, and untracked local binaries (curl, cargo, `/opt`). From there you can
filter by source, search by name/version/path, launch applications, and remove
them with the native command of each package manager.

The desktop UI is written in Python with PySide6 (Qt 6). The system scanning and
the management actions run in a small Nim core, connected to the UI through a
line-delimited JSON bridge over stdio:

```
┌───────────────────────────┐      JSON over stdio      ┌──────────────────────────┐
│  PySide6 UI (Python)      │ ◄──────────────────────► │  Nim core                │
│  table, filters, dialogs  │   {"id", "method", ...}  │  collectors + actions    │
└───────────────────────────┘                          └──────────────────────────┘
```

## Features

- **Five sources in one list:** manually installed APT packages, Snap, Flatpak,
  `.AppImage` files, and manual binaries (local/curl/cargo/`/opt`).
- **Filter and search:** combo filter by type plus a case-insensitive search field.
- **Open:** launches each app with its native command (`snap run`,
  `flatpak run`, the executable itself, etc.).
- **Remove:** `pkexec apt remove`, `snap remove`, `flatpak uninstall`, or direct
  deletion for AppImages and manual binaries, always behind a confirmation dialog.
- **AppImage integration:** rename integrated AppImages by editing their
  `.desktop` file and update them through AppImageLauncher.
- **Bilingual UI:** Portuguese and English selected from the system locale.
- **Fast startup:** the Nim core collects everything in parallel; the dpkg
  ownership check is batched into a single query.

## Install

One-line install (downloads `install.sh` and installs into `~/.local/bin/`):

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
├── app_manager.py          # entry point: QApplication identity and icon
├── main_window.py          # table, filters, search, buttons
├── backend.py              # JSON client for the Nim core + App model
├── actions.py              # dialogs + open/remove/rename/update calls
├── i18n.py                 # translation strings and helpers
├── core/                   # Nim backend core
│   ├── app_manager_core.nim  # entry: JSON bridge over stdio, or --cli
│   ├── collectors.nim        # App type and system collectors
│   ├── actions.nim           # open, remove, rename, update
│   ├── protocol.nim          # line-delimited JSON request/response
│   └── config.nims           # build switches (threads)
├── assets/                 # desktop entry and SVG icon
├── install.sh              # builds the core, installs launcher and modules
├── pyproject.toml
├── LICENSE
└── .gitignore
```

Build the Nim core and run the UI from the repository (UI dependencies are
declared with PEP 723):

```bash
nim c -d:release -o:app-manager-core core/app_manager_core.nim
uv run --script app_manager.py
```

Run the collectors as a CLI, or talk to the JSON bridge directly:

```bash
./app-manager-core --cli
printf '{"id":1,"method":"list_apps"}\n' | ./app-manager-core
```

After editing the source, run `./install.sh` again to refresh the installed copy
in `~/.local/bin/app-manager.d/`.

## Requirements

- A Debian-based Linux distribution (Debian, Ubuntu, and derivatives).
- To run the UI: Python 3.10+ and [uv](https://github.com/astral-sh/uv).
- To build the backend core: Nim 2.0+.
- `apt-mark`, `dpkg-query`, `dpkg`, and optionally `snap`, `flatpak`, and
  AppImageLauncher. Missing tools are skipped automatically.

## License

MIT — see [LICENSE](LICENSE).
