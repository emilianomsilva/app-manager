#!/usr/bin/env bash
# Install App Manager as a single native binary into ~/.local/bin.
# Works from a cloned checkout or through: curl -fsSL <raw install.sh URL> | bash
set -euo pipefail

REPO_TARBALL="https://github.com/emilianomsilva/app-manager/archive/refs/heads/main.tar.gz"

SCRIPT_PATH="${BASH_SOURCE[0]-}"
if [ -n "$SCRIPT_PATH" ] && [ -f "$SCRIPT_PATH" ]; then
    SRC="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
else
    # Running from stdin (curl | bash): there is no local checkout, so fetch the sources.
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    curl -fsSL "$REPO_TARBALL" | tar -xz -C "$TMP_DIR" --strip-components=1
    SRC="$TMP_DIR"
fi

BIN="$HOME/.local/bin"
DESKTOP_DIR="$HOME/.local/share/applications"
ICON_DIR="$HOME/.local/share/icons"

mkdir -p "$BIN" "$DESKTOP_DIR" "$ICON_DIR"

# Build the single native binary (UI widgets, collectors and actions in one
# file; the shapeshifter engine is compiled in, no runtime files are needed).
if ! command -v nim >/dev/null 2>&1; then
    echo "error: Nim (>= 2.4) is required to build App Manager." >&2
    exit 1
fi
# The UI is built exclusively with shapeshifter widgets from the Nimble
# package; make sure it is installed in the local Nimble directory.
if ! nimble path shapeshifter >/dev/null 2>&1; then
    echo "Installing shapeshifter (Nimble package)..."
    nimble install shapeshifter
fi
nim c -d:release -o:"$BIN/app-manager" "$SRC/native_main.nim"

# Remove leftovers from the previous Python-based install, if present.
rm -rf "$BIN/app-manager.d"
rm -f "$BIN/applications-manager" "$BIN/list_apps.py" \
      "$DESKTOP_DIR/applications-manager.desktop" \
      "$ICON_DIR/applications-manager.svg"

# Icon and desktop entry.
cp "$SRC/assets/app-manager.svg" "$ICON_DIR/app-manager.svg"
sed -e "s|@EXEC@|$BIN/app-manager|g" \
    -e "s|@ICON@|$ICON_DIR/app-manager.svg|g" \
    "$SRC/assets/app-manager.desktop" > "$DESKTOP_DIR/app-manager.desktop"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
fi

echo "App Manager installed. Run: app-manager"
