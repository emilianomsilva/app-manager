#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["PySide6"]
# ///
"""App Manager — entry point for the desktop application."""

import os
import sys
from pathlib import Path

# Works both from the source tree and from the installed directory.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PySide6.QtGui import QIcon
from PySide6.QtWidgets import QApplication, QMessageBox

import backend
from i18n import tr
from main_window import MainWindow

APP_NAME = "app-manager"
ICON_PATH = str(Path.home() / ".local" / "share" / "icons" / "app-manager.svg")


def app_icon() -> QIcon:
    """Load the installed SVG icon, with a theme fallback."""
    icon = QIcon(ICON_PATH)
    if icon.isNull():
        icon = QIcon.fromTheme("applications-system")
    return icon


def main() -> int:
    app = QApplication(sys.argv)
    # Without this identity GNOME shows "python3" in the dock instead of App Manager.
    QApplication.setApplicationName(APP_NAME)
    QApplication.setApplicationDisplayName(tr("title"))
    QApplication.setDesktopFileName(APP_NAME)
    app.setWindowIcon(app_icon())

    if backend.core_path() is None:
        QMessageBox.critical(None, tr("err_title"), tr("backend_missing"))
        return 1

    win = MainWindow()
    win.setWindowIcon(app_icon())
    win.show()
    try:
        return app.exec()
    finally:
        backend.shutdown()


if __name__ == "__main__":
    sys.exit(main())
