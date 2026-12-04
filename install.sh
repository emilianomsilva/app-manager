#!/usr/bin/env bash
# Install App Manager into ~/.local/bin/app-manager and register its desktop entry.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$HOME/.local/bin"
APP_DIR="$BIN/app-manager.d"
DESKTOP_DIR="$HOME/.local/share/applications"
ICON_DIR="$HOME/.local/share/icons"

# Clean up the directory created by an earlier install attempt, if present.
if [ -d "$BIN/app-manager" ]; then
    rm -rf "$BIN/app-manager"
fi

mkdir -p "$APP_DIR" "$DESKTOP_DIR" "$ICON_DIR"

# Copy the Python modules into the app directory.
cp "$SRC"/*.py "$APP_DIR"/

# Thin launcher; dependencies are declared inline via PEP 723 and installed by uv.
cat > "$BIN/app-manager" <<'EOF'
#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["PySide6"]
# ///
"""Launcher for App Manager."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "app-manager.d"))

from app_manager import main

sys.exit(main())
EOF
chmod +x "$BIN/app-manager"

# Icon and desktop entry.
cp "$SRC/assets/app-manager.svg" "$ICON_DIR/app-manager.svg"
sed -e "s|@EXEC@|$BIN/app-manager|g" \
    -e "s|@ICON@|$ICON_DIR/app-manager.svg|g" \
    "$SRC/assets/app-manager.desktop" > "$DESKTOP_DIR/app-manager.desktop"

# Remove leftovers from the previous name.
rm -f "$BIN/applications-manager" "$BIN/list_apps.py" \
      "$DESKTOP_DIR/applications-manager.desktop" \
      "$ICON_DIR/applications-manager.svg"
rm -rf "$BIN/__pycache__" "$APP_DIR/__pycache__"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
fi

echo "App Manager installed. Run: app-manager"
