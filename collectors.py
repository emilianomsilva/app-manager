#!/usr/bin/env python3
"""Collect every installed application on Debian-based Linux systems.

This module is used both by the CLI (python3 collectors.py) and by the
App Manager GUI. Collectors return structured App objects; colored output
is produced only when the module is run as a script.
"""

import os
import shlex
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

# Terminal colors
BOLD = "\033[1m"
CYAN = "\033[96m"
GREEN = "\033[92m"
YELLOW = "\033[93m"
DIM = "\033[2m"
RESET = "\033[0m"

KINDS = ("apt", "snap", "flatpak", "appimage", "manual")


@dataclass
class App:
    """A single installed application, regardless of its package manager."""

    kind: str
    name: str
    detail: str = ""   # version, tag, or other extra information
    source: str = ""   # origin: path, Flatpak ID, apt, etc.
    path: str = ""     # executable / AppImage file / action target
    desktop: str = ""  # integrated .desktop file (AppImages only)
    extra: dict = field(default_factory=dict)


def run_cmd(cmd: list[str]) -> str:
    """Run a command silently and return stdout."""
    if not shutil.which(cmd[0]):
        return ""
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        return res.stdout.strip() if res.returncode == 0 else ""
    except Exception:
        return ""


def get_apt_apps() -> list[App]:
    """List manually installed APT packages (excluding lib* and *-dev)."""
    manual_raw = run_cmd(["apt-mark", "showmanual"])
    if not manual_raw:
        return []
    packages = [
        pkg for pkg in manual_raw.splitlines()
        if not pkg.startswith("lib") and not pkg.endswith("-dev")
    ]
    versions = {}
    if packages:
        out = run_cmd(["dpkg-query", "-W", "-f=${Package}\t${Version}\n", *packages])
        for line in out.splitlines():
            parts = line.split("\t")
            if len(parts) == 2:
                versions[parts[0]] = parts[1]
    return [
        App(kind="apt", name=pkg, detail=versions.get(pkg, ""), source="apt")
        for pkg in sorted(packages)
    ]


def get_snap_apps() -> list[App]:
    """List installed Snap packages."""
    out = run_cmd(["snap", "list"])
    if not out:
        return []
    lines = out.splitlines()[1:]  # Skip the header
    ignore = {"bare", "core", "core18", "core20", "core22", "core24", "snapd"}
    apps = []
    for line in lines:
        parts = line.split()
        if parts and parts[0] not in ignore and not parts[0].startswith("gnome-"):
            apps.append(App(
                kind="snap",
                name=parts[0],
                detail=parts[1] if len(parts) > 1 else "",
                source="snap",
            ))
    return sorted(apps, key=lambda app: app.name.lower())


def get_flatpak_apps() -> list[App]:
    """List installed Flatpak applications (runtimes excluded)."""
    out = run_cmd(["flatpak", "list", "--app", "--columns=name,application,version"])
    if not out:
        return []
    apps = []
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) >= 2:
            apps.append(App(
                kind="flatpak",
                name=parts[0],
                detail=parts[2] if len(parts) > 2 else "",
                source=parts[1],
                path=parts[1],
            ))
        elif parts:
            apps.append(App(kind="flatpak", name=parts[0], source=parts[0], path=parts[0]))
    return sorted(apps, key=lambda app: app.name.lower())


def parse_desktop_file(path: str) -> tuple[str, str]:
    """Extract Name and the Exec target from a .desktop file."""
    name = ""
    exec_line = ""
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if s.startswith("Name=") and not name:
                name = s[5:]
            elif s.startswith("Exec=") and not exec_line:
                exec_line = s[5:]
    appimage_path = ""
    if exec_line:
        try:
            parts = shlex.split(exec_line)
        except ValueError:
            parts = exec_line.split()
        if parts:
            appimage_path = parts[0]
    return name, appimage_path


def get_appimages() -> list[App]:
    """Find .AppImage files in standard directories and merge desktop entries."""
    home = Path.home()
    search_dirs = [
        home / "Applications",
        home / "AppImages",
        home / "Downloads",
        home / ".local" / "bin",
        Path("/opt"),
    ]
    found: dict[str, App] = {}
    for base in search_dirs:
        if not base.exists():
            continue
        try:
            for item in base.rglob("*"):
                if item.is_file() and item.name.lower().endswith(".appimage"):
                    key = str(item.resolve())
                    found[key] = App(
                        kind="appimage",
                        name=item.stem,
                        source=str(item.parent),
                        path=key,
                    )
        except (PermissionError, OSError):
            continue

    apps_dir = home / ".local" / "share" / "applications"
    for desktop in sorted(apps_dir.glob("appimagekit_*.desktop")):
        name, exec_path = parse_desktop_file(str(desktop))
        if not exec_path:
            continue
        key = str(Path(exec_path).resolve())
        app = found.get(key)
        if app is None:
            app = App(
                kind="appimage",
                name=name or Path(exec_path).name,
                source=str(Path(exec_path).parent),
                path=exec_path,
            )
            found[key] = app
        else:
            app.path = key
        app.desktop = str(desktop)
        if name:
            app.name = name

    return sorted(found.values(), key=lambda app: app.name.lower())


def is_owned_by_dpkg(filepath: str) -> bool:
    """Check whether a file belongs to a dpkg/apt-managed package."""
    res = subprocess.run(["dpkg", "-S", filepath], capture_output=True, text=True)
    return res.returncode == 0


def dpkg_owned_paths(paths: list[str]) -> set[str]:
    """Query dpkg for many paths at once (a single call is much cheaper)."""
    owned: set[str] = set()
    for start in range(0, len(paths), 100):
        chunk = paths[start:start + 100]
        try:
            res = subprocess.run(["dpkg", "-S", *chunk], capture_output=True, text=True, timeout=30)
        except Exception:
            continue
        for line in res.stdout.splitlines():
            if ": " in line:
                owned.add(line.split(": ", 1)[1])
    return owned


def get_manual_binaries() -> list[App]:
    """Find executables in local/manual directories that dpkg does not track."""
    home = Path.home()
    bin_dirs = [
        Path("/usr/local/bin"),
        home / ".local" / "bin",
        home / ".cargo" / "bin",
    ]
    candidates: list[tuple[App, set[str]]] = []
    for directory in bin_dirs:
        if not directory.exists():
            continue
        for entry in directory.iterdir():
            if entry.is_file() and os.access(entry, os.X_OK):
                if entry.name.lower().endswith(".appimage"):
                    continue
                tag = "cargo" if ".cargo" in str(directory) else "local/curl"
                candidates.append((
                    App(
                        kind="manual",
                        name=entry.name,
                        detail=tag,
                        source=str(directory),
                        path=str(entry),
                    ),
                    {str(entry.resolve()), str(entry)},
                ))

    opt_dir = Path("/opt")
    if opt_dir.exists():
        for entry in opt_dir.iterdir():
            if entry.is_dir():
                candidates.append((
                    App(
                        kind="manual",
                        name=f"{entry.name}/",
                        detail="manual/curl",
                        source="/opt",
                        path=str(entry),
                    ),
                    {str(entry)},
                ))

    all_paths = sorted({path for _, paths in candidates for path in paths})
    owned = dpkg_owned_paths(all_paths)
    found = [app for app, paths in candidates if not (paths & owned)]
    return sorted(found, key=lambda app: app.name.lower())


def collect_apps() -> list[App]:
    """Collect all categories in parallel and return a single list."""
    collectors = (get_apt_apps, get_snap_apps, get_flatpak_apps, get_appimages, get_manual_binaries)
    with ThreadPoolExecutor(max_workers=5) as executor:
        futures = [executor.submit(fn) for fn in collectors]
        apps: list[App] = []
        for future in futures:
            try:
                apps.extend(future.result())
            except Exception:
                # An unavailable category must not hide the others.
                pass
    return apps


def format_app(app: App) -> str:
    """Format an App for colored terminal output."""
    if app.kind == "snap":
        return f"{app.name} {DIM}({app.detail}){RESET}" if app.detail else app.name
    if app.kind == "flatpak":
        return f"{app.name} {DIM}[{app.source}]{RESET}" if app.source else app.name
    if app.kind == "apt":
        return f"{app.name} {DIM}({app.detail}){RESET}" if app.detail else app.name
    if app.kind == "appimage":
        return f"{app.name} {DIM}({app.source}){RESET}"
    return f"{app.name} {DIM}({app.source} - {app.detail}){RESET}"


def print_section(title: str, items: list[str], color: str = CYAN):
    print(f"\n{BOLD}{color}=== {title} ({len(items)}) ==={RESET}")
    if not items:
        print(f"  {DIM}No applications found.{RESET}")
        return
    for item in items:
        print(f"  • {item}")


def main():
    apps = collect_apps()
    sections = (
        ("APT (Manually Installed)", "apt", GREEN),
        ("SNAP", "snap", YELLOW),
        ("FLATPAK", "flatpak", CYAN),
        ("APPIMAGE", "appimage", GREEN),
        ("LOCAL BINARIES / CURL / CARGO / /OPT", "manual", YELLOW),
    )
    for title, kind, color in sections:
        print_section(title, [format_app(a) for a in apps if a.kind == kind], color)


if __name__ == "__main__":
    main()
