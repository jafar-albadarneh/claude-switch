#!/usr/bin/env bash
# Produce a signed, notarized, stapled release zip of ClaudeSwitch.app.
#
# Output: build/ClaudeSwitch-<version>.zip  +  printed sha256 for the cask.
#
# Prereqs (one-time, see RELEASING.md for the click-by-click):
#   - "Developer ID Application" cert in your default keychain
#   - App-specific password generated at appleid.apple.com
#   - Three env vars exported (typically from a .envrc you do NOT commit):
#       APPLE_ID                       e.g. jafar.albadarneh@gmail.com
#       APPLE_APP_SPECIFIC_PASSWORD    the 16-char xxxx-xxxx-xxxx-xxxx token
#       APPLE_TEAM_ID                  10-char alphanumeric from the dev portal
#
# Optional env:
#   CODESIGN_IDENTITY  Force a specific signing identity (otherwise we pick the
#                      first "Developer ID Application" cert).
#   SKIP_NOTARIZE=1    Build + sign + zip, but skip notarytool. Useful for
#                      smoke-testing the pipeline.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# ---- Pull version from Info.plist (single source of truth) -----------------

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    Resources/Info.plist)"
if [[ -z "$VERSION" ]]; then
    echo "Error: could not read CFBundleShortVersionString from Resources/Info.plist" >&2
    exit 1
fi
echo "==> Releasing Claude Switch $VERSION"

# ---- Verify Developer ID cert is present -----------------------------------

if [[ -z "${CODESIGN_IDENTITY:-}" ]]; then
    CODESIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Developer ID Application/ { print $2; exit }')"
fi
if [[ -z "$CODESIGN_IDENTITY" ]]; then
    cat >&2 <<EOF
Error: No "Developer ID Application" certificate found in your keychain.

This script is for producing notarized release artifacts. You need a
Developer ID Application cert from your Apple Developer Program account.
See RELEASING.md for setup steps.

For local installs (no notarization), use scripts/install.sh instead.
EOF
    exit 1
fi
export CODESIGN_IDENTITY
echo "==> Signing identity: $CODESIGN_IDENTITY"

# ---- Build + sign ----------------------------------------------------------

bash "$ROOT/scripts/build-app.sh" release
APP="$ROOT/build/ClaudeSwitch.app"

# ---- Zip for notarization --------------------------------------------------

UPLOAD_ZIP="$ROOT/build/_notarize.zip"
echo "==> Zipping for notarization upload"
rm -f "$UPLOAD_ZIP"
ditto -c -k --keepParent "$APP" "$UPLOAD_ZIP"

# ---- Notarize --------------------------------------------------------------

if [[ "${SKIP_NOTARIZE:-0}" != "1" ]]; then
    : "${APPLE_ID:?Set APPLE_ID env var. See RELEASING.md.}"
    : "${APPLE_APP_SPECIFIC_PASSWORD:?Set APPLE_APP_SPECIFIC_PASSWORD env var. See RELEASING.md.}"
    : "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID env var. See RELEASING.md.}"

    echo "==> Submitting to Apple notary service (this can take a few minutes)"
    xcrun notarytool submit "$UPLOAD_ZIP" \
        --apple-id "$APPLE_ID" \
        --team-id "$APPLE_TEAM_ID" \
        --password "$APPLE_APP_SPECIFIC_PASSWORD" \
        --wait

    echo "==> Stapling notary ticket onto the bundle"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
else
    echo "==> SKIP_NOTARIZE=1 set; skipping notarytool. Result will NOT pass Gatekeeper."
fi

# ---- Final release zip -----------------------------------------------------

RELEASE_ZIP="$ROOT/build/ClaudeSwitch-$VERSION.zip"
echo "==> Producing release zip: $RELEASE_ZIP"
rm -f "$RELEASE_ZIP"
ditto -c -k --keepParent "$APP" "$RELEASE_ZIP"
rm -f "$UPLOAD_ZIP"

# ---- Report ---------------------------------------------------------------

SHA="$(shasum -a 256 "$RELEASE_ZIP" | awk '{print $1}')"
SIZE="$(du -h "$RELEASE_ZIP" | awk '{print $1}')"

cat <<EOF

================================================================
  Release artifact ready

  File:     $RELEASE_ZIP
  Version:  $VERSION
  Size:     $SIZE
  SHA256:   $SHA

  Next:
    1. Create a GitHub Release tagged v$VERSION
    2. Upload ClaudeSwitch-$VERSION.zip as a release asset
    3. In your homebrew tap, update Casks/claude-switch.rb:
         version "$VERSION"
         sha256 "$SHA"
    4. Commit + push the tap. Users can now:
         brew upgrade --cask claude-switch
================================================================
EOF
