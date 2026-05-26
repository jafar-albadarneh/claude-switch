#!/usr/bin/env bash
# Build Claude Switch from source and install it system-wide.
#
# What this does:
#   1. Sanity-checks prerequisites (macOS, Swift toolchain).
#   2. Quits a running ClaudeSwitch instance so we can overwrite the bundle.
#   3. Builds a release ClaudeSwitch.app via scripts/build-app.sh.
#      (Signs with Developer ID if present, ad-hoc otherwise.)
#   4. Copies the bundle into /Applications.
#   5. Symlinks the bundled `claude-switch` CLI into ~/.local/bin so it's
#      reachable from the shell. Upgrading the app upgrades the CLI for free
#      because the symlink resolves into the new bundle.
#   6. Launches the app.
#
# Usage: scripts/install.sh
# Env:   PREFIX_BIN (default: ~/.local/bin) - where the CLI symlink lives.
#        APP_DEST   (default: /Applications) - where the bundle lives.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="ClaudeSwitch"
APP_DEST="${APP_DEST:-/Applications}"
PREFIX_BIN="${PREFIX_BIN:-$HOME/.local/bin}"
DEST_APP="$APP_DEST/$APP_NAME.app"

# ---- Prereqs ----------------------------------------------------------------

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Error: Claude Switch is macOS only." >&2
    exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
    echo "Error: 'swift' not found. Install Xcode Command Line Tools:" >&2
    echo "    xcode-select --install" >&2
    exit 1
fi

# ---- Stop any running instance ---------------------------------------------

if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    echo "==> Quitting running $APP_NAME"
    osascript -e 'tell application "ClaudeSwitch" to quit' >/dev/null 2>&1 || true
    # Fall back to a polite SIGTERM if AppleScript isn't authorized yet.
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 1
fi

# ---- Build ------------------------------------------------------------------

bash "$ROOT/scripts/build-app.sh" release

BUILT_APP="$ROOT/build/$APP_NAME.app"
if [[ ! -d "$BUILT_APP" ]]; then
    echo "Error: build did not produce $BUILT_APP" >&2
    exit 1
fi

# ---- Copy into /Applications -----------------------------------------------

echo "==> Installing to $DEST_APP"
if [[ -d "$DEST_APP" ]]; then
    if ! rm -rf "$DEST_APP" 2>/dev/null; then
        echo "    (needs sudo to overwrite existing $DEST_APP)"
        sudo rm -rf "$DEST_APP"
    fi
fi
if ! cp -R "$BUILT_APP" "$DEST_APP" 2>/dev/null; then
    echo "    (needs sudo to write to $APP_DEST)"
    sudo cp -R "$BUILT_APP" "$DEST_APP"
fi

# Strip the quarantine attribute so first launch doesn't pop the Gatekeeper
# dialog. We just built it from source on this machine; the user trusts it.
xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true

# ---- Symlink the CLI -------------------------------------------------------

CLI_TARGET="$DEST_APP/Contents/MacOS/claude-switch"
CLI_LINK="$PREFIX_BIN/claude-switch"

mkdir -p "$PREFIX_BIN"
if [[ -L "$CLI_LINK" || -e "$CLI_LINK" ]]; then
    rm -f "$CLI_LINK"
fi
ln -s "$CLI_TARGET" "$CLI_LINK"
echo "==> CLI installed: $CLI_LINK -> $CLI_TARGET"

case ":$PATH:" in
    *":$PREFIX_BIN:"*) ;;
    *)
        echo
        echo "Note: $PREFIX_BIN is not in your PATH. Add this to your shellrc:"
        echo "    export PATH=\"$PREFIX_BIN:\$PATH\""
        ;;
esac

# ---- Launch -----------------------------------------------------------------

echo "==> Launching $APP_NAME"
open "$DEST_APP"

echo
echo "Done. Claude Switch is in $DEST_APP and the CLI is on PATH as claude-switch."
echo "Click the menu bar icon to add your first account."
