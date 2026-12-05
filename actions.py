"""Management actions for installed applications.

Keep this module free of window/layout logic: every function receives the
selected App and a Qt parent used for dialogs and returns a boolean that
tells the caller whether it should refresh the list.
"""

import os
import re
import shlex
import shutil
import subprocess

from PySide6.QtWidgets import QInputDialog, QMessageBox

from i18n import tr

AIL_UPDATE = "/opt/appimagelauncher.AppDir/usr/bin/update"


def open_app(app, parent) -> bool:
    """Launch the selected application with its native command."""
    if app.kind in ("appimage", "manual"):
        if not app.path or not os.path.isfile(app.path):
            QMessageBox.critical(parent, tr("err_title"), tr("not_found", path=app.path))
            return False
        cmd = [app.path]
    elif app.kind == "snap":
        cmd = ["snap", "run", app.name]
    elif app.kind == "flatpak":
        cmd = ["flatpak", "run", app.source or app.name]
    elif app.kind == "apt":
        exe = shutil.which(app.name)
        if not exe:
            QMessageBox.information(parent, tr("warn_title"), tr("open_unavailable", name=app.name))
            return False
        cmd = [exe]
    else:
        return False

    try:
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    except (OSError, ValueError) as e:
        QMessageBox.critical(parent, tr("err_title"), tr("open_failed", name=app.name, err=e))
        return False
    return True


def remove_command(app) -> list[str] | None:
    """Return the native uninstall command for package-managed applications."""
    if app.kind == "apt":
        return ["pkexec", "apt", "remove", "-y", app.name]
    if app.kind == "snap":
        return ["pkexec", "snap", "remove", app.name]
    if app.kind == "flatpak":
        return ["flatpak", "uninstall", "-y", app.source or app.name]
    return None


def confirm_message(app) -> str:
    """Build the confirmation text appropriate for the application type."""
    cmd = remove_command(app)
    if app.kind == "appimage":
        return tr("confirm_msg", name=app.name)
    if app.kind == "manual" or cmd is None:
        return tr("confirm_manual", name=app.name, path=app.path)
    pretty = " ".join(shlex.quote(part) for part in cmd)
    return tr("confirm_remove", name=app.name, kind=tr(f"type_{app.kind}"), cmd=pretty)


def remove_app(app, parent) -> bool:
    """Ask for confirmation and remove the application. Returns True on success."""
    reply = QMessageBox.question(
        parent, tr("confirm_title"), confirm_message(app), QMessageBox.Yes | QMessageBox.No
    )
    if reply != QMessageBox.Yes:
        return False

    cmd = remove_command(app)
    try:
        if app.kind == "appimage":
            if app.path and os.path.isfile(app.path):
                os.remove(app.path)
            if app.desktop and os.path.exists(app.desktop):
                os.remove(app.desktop)
        elif cmd is not None:
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
            if res.returncode != 0:
                raise RuntimeError(res.stderr.strip() or f"exit {res.returncode}")
        else:
            if app.path and os.path.isfile(app.path):
                os.remove(app.path)
            elif app.path and os.path.isdir(app.path):
                shutil.rmtree(app.path)
    except Exception as e:
        QMessageBox.critical(parent, tr("err_title"), tr("remove_err", err=e))
        return False
    return True


def rename_appimage(app, parent) -> bool:
    """Rename an integrated AppImage by editing its .desktop file."""
    if app.kind != "appimage" or not app.desktop:
        return False
    new_name, ok = QInputDialog.getText(
        parent, tr("rename_title"), tr("rename_prompt"), text=app.name
    )
    if not ok or not new_name.strip():
        return False
    with open(app.desktop, "r", encoding="utf-8", errors="replace") as f:
        content = f.read()
    new_content = re.sub(
        r"^Name=.*$", f"Name={new_name.strip()}", content, count=1, flags=re.MULTILINE
    )
    with open(app.desktop, "w", encoding="utf-8") as f:
        f.write(new_content)
    return True


def update_appimage(app, parent) -> bool:
    """Start the AppImageLauncher update tool for an integrated AppImage."""
    if app.kind != "appimage":
        return False
    if not app.path or not os.path.isfile(app.path):
        QMessageBox.critical(parent, tr("err_title"), tr("not_found", path=app.path))
        return False
    if not os.path.exists(AIL_UPDATE):
        QMessageBox.critical(parent, tr("err_title"), tr("update_unavailable"))
        return False
    subprocess.Popen([AIL_UPDATE, app.path])
    return True
