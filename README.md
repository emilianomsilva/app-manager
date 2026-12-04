# App Manager

![Python](https://img.shields.io/badge/Python-3.10%2B-3776AB?logo=python&logoColor=white)
![PySide6](https://img.shields.io/badge/PySide6-Qt%206-41CD52?logo=qt&logoColor=white)
![uv](https://img.shields.io/badge/uv-PEP%20723-2E7C32)
![Platform](https://img.shields.io/badge/Platform-Linux-FCC624?logo=linux&logoColor=black)

**Description:** List and manage every application installed on a Debian-based Linux machine — APT, Snap, Flatpak, AppImage files, and untracked local binaries (curl, cargo, `/opt`). Built with Python and PySide6.

**Tags:** `python` `pyside6` `qt6` `uv` `pep-723` `linux` `debian` `ubuntu` `apt` `snap` `flatpak` `appimage` `desktop-app` `package-manager`

App Manager scans the system in parallel and shows all results in a single sortable table. You can filter by source, search by name/version/path, launch applications, and remove them with the native command of each package manager.

## Features

- **Five sources in one list:** manually installed APT packages, Snap, Flatpak, `.AppImage` files, and manual binaries (local/curl/cargo/`/opt`).
- **Filter and search:** combo filter by type plus a case-insensitive search field.
- **Open:** launches each app with its native command (`snap run`, `flatpak run`, the executable itself, etc.).
- **Remove:** `pkexec apt remove`, `snap remove`, `flatpak uninstall`, or direct deletion for AppImages and manual binaries, always behind a confirmation dialog.
- **AppImage integration:** rename integrated AppImages by editing their `.desktop` file and update them through AppImageLauncher.
- **Bilingual UI:** Portuguese and English selected from the system locale.
- **Fast startup:** collectors run in parallel; the dpkg ownership check is batched into a single query.

## Install

One-line install (downloads `install.sh` and installs into `~/.local/bin/`):

```bash
curl -fsSL https://raw.githubusercontent.com/emilianomsilva/app-manager/main/install.sh | bash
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
├── app_manager.py     # entry point: QApplication identity and icon
├── main_window.py     # table, filters, search, buttons
├── collectors.py      # App dataclass and system collectors (also a CLI)
├── i18n.py            # translation strings and helpers
├── actions.py         # open, remove, rename, update
├── assets/            # desktop entry and SVG icon
├── install.sh         # installs the launcher and modules into ~/.local/bin/app-manager.d
├── pyproject.toml
├── LICENSE
└── .gitignore
```

Run directly from the repository (dependencies are declared with PEP 723):

```bash
uv run --script app_manager.py
```

Run the collectors as a CLI:

```bash
python3 collectors.py
```

After editing the source, run `./install.sh` again to refresh the installed copy in `~/.local/bin/app-manager.d/`.

## Requirements

- A Debian-based Linux distribution (Debian, Ubuntu, and derivatives) with Python 3.10+ and [uv](https://github.com/astral-sh/uv).
- `apt-mark`, `dpkg-query`, `dpkg`, and optionally `snap`, `flatpak`, and AppImageLauncher. Missing tools are skipped automatically.

## License

MIT — see [LICENSE](LICENSE).
