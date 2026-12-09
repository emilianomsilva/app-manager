"""Management actions for installed applications.

Keep this module free of window/layout logic: every function receives the
selected App and a Qt parent used for dialogs and returns a boolean that
tells the caller whether it should refresh the list.

The actual operations run in the Nim backend; this module only owns the
dialogs and the user feedback.
"""

import shlex

from PySide6.QtWidgets import QInputDialog, QMessageBox

import backend
from i18n import tr


def open_app(app, parent) -> bool:
    """Launch the selected application with its native command."""
    try:
        backend.open_app(app)
    except backend.BackendError as e:
        if e.code == "not_found":
            QMessageBox.critical(
                parent, tr("err_title"), tr("not_found", path=e.data.get("path", app.path))
            )
        elif e.code == "open_unavailable":
            QMessageBox.information(
                parent, tr("warn_title"), tr("open_unavailable", name=e.data.get("name", app.name))
            )
        else:
            QMessageBox.critical(
                parent, tr("err_title"),
                tr("open_failed", name=e.data.get("name", app.name), err=e),
            )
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
    try:
        backend.remove_app(app)
    except backend.BackendError as e:
        QMessageBox.critical(parent, tr("err_title"), tr("remove_err", err=e.data.get("err", e)))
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
    try:
        return backend.rename_appimage(app, new_name.strip())
    except backend.BackendError as e:
        QMessageBox.critical(parent, tr("err_title"), tr("rename_err", err=e.data.get("err", e)))
        return False


def update_appimage(app, parent) -> bool:
    """Start the AppImageLauncher update tool for an integrated AppImage."""
    if app.kind != "appimage":
        return False
    try:
        backend.update_appimage(app)
    except backend.BackendError as e:
        if e.code == "not_found":
            QMessageBox.critical(
                parent, tr("err_title"), tr("not_found", path=e.data.get("path", app.path))
            )
        elif e.code == "update_unavailable":
            QMessageBox.critical(parent, tr("err_title"), tr("update_unavailable"))
        else:
            QMessageBox.critical(
                parent, tr("err_title"), tr("update_err", err=e.data.get("err", e))
            )
        return False
    return True
