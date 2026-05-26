#!/usr/bin/env bash
# Build a release binary and assemble a runnable ClaudeSwitch.app bundle.
#
# Usage: scripts/build-app.sh [debug|release]   (default: release)
#
# Signing: if a "Developer ID Application" certificate is present in the
# default keychain, the bundle is signed with it (the production-distribution
# identity). Otherwise we fall back to ad-hoc signing, which is fine for
# local installs but not for redistribution. Override with the CODESIGN_IDENTITY
# env var to force a specific identity.
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

EXEC_NAME="ClaudeSwitch"
APP_DIR="$ROOT/build/ClaudeSwitch.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

echo "==> swift build -c $CONFIG --product $EXEC_NAME"
swift build -c "$CONFIG" --product "$EXEC_NAME"
echo "==> swift build -c $CONFIG --product claude-switch"
swift build -c "$CONFIG" --product "claude-switch"

BIN_DIR="$(swift build -c "$CONFIG" --product "$EXEC_NAME" --show-bin-path)"
BIN_PATH="$BIN_DIR/$EXEC_NAME"
CLI_PATH="$BIN_DIR/claude-switch"

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$EXEC_NAME"
cp "$CLI_PATH" "$MACOS_DIR/claude-switch"
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

# Pick signing identity: explicit env var > Developer ID Application > ad-hoc.
IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Developer ID Application/ { print $2; exit }')"
fi
if [[ -n "$IDENTITY" ]]; then
    echo "==> Codesigning with: $IDENTITY"
    # Sign nested Mach-O binaries first. The outer codesign on the .app
    # only covers Contents/MacOS/<exec>; sibling binaries like the CLI
    # are NOT recursed into. Apple's notary service rejects bundles with
    # any unsigned-or-non-hardened binary inside, so we sign each one
    # with hardened runtime + secure timestamp, then seal the bundle.
    codesign --force --options runtime --timestamp \
        --sign "$IDENTITY" "$MACOS_DIR/claude-switch"
    codesign --force --options runtime --timestamp \
        --sign "$IDENTITY" "$APP_DIR"
    codesign --verify --deep --strict --verbose=2 "$APP_DIR" >/dev/null 2>&1 \
        || { echo "Error: codesign verify --deep failed" >&2; exit 1; }
else
    echo "==> Codesigning (ad-hoc, run-locally)"
    codesign --force --sign - "$MACOS_DIR/claude-switch"
    codesign --force --sign - "$APP_DIR"
fi

echo "==> Done: $APP_DIR"
echo "    Run with: open \"$APP_DIR\""
