#!/usr/bin/env bash
# Publish a Claude Switch release to GitHub + the Homebrew tap.
#
# Pipeline (after scripts/release.sh has produced the notarized zip):
#   1. Read version from Info.plist. Verify build/ClaudeSwitch-<v>.zip exists.
#   2. Compute sha256 of the zip.
#   3. Tag v<version> locally, push to origin.
#   4. Create GitHub Release with the zip attached and notes either from
#      --notes-file or auto-generated from git log since the previous tag.
#   5. Clone (or fast-forward) the Homebrew tap repo, patch
#      Casks/claude-switch.rb with the new version + sha256, commit, push.
#
# Pre-flight checks fail loudly: missing zip, unauthenticated gh, tag
# already exists locally or on origin, release already exists. Re-running
# after fixing the cause is safe.
#
# Usage:
#   scripts/publish-release.sh [--notes-file PATH] [--draft]
#
# Env:
#   TAP_REPO       (default: jafar-albadarneh/homebrew-tap)
#   TAP_CHECKOUT   (default: build/homebrew-tap, gitignored under build/)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

TAP_REPO="${TAP_REPO:-jafar-albadarneh/homebrew-tap}"
TAP_CHECKOUT="${TAP_CHECKOUT:-$ROOT/build/homebrew-tap}"
CASK_PATH_IN_TAP="Casks/claude-switch.rb"
NOTES_FILE=""
DRAFT=0

# ---- Args ------------------------------------------------------------------

while [[ $# -gt 0 ]]; do
    case "$1" in
        --notes-file) NOTES_FILE="$2"; shift 2 ;;
        --draft)      DRAFT=1; shift ;;
        -h|--help)
            sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) echo "Unknown argument: $1" >&2; exit 1 ;;
    esac
done

# ---- Version + zip ---------------------------------------------------------

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    Resources/Info.plist)"
TAG="v$VERSION"
ZIP="$ROOT/build/ClaudeSwitch-$VERSION.zip"

if [[ ! -f "$ZIP" ]]; then
    cat >&2 <<EOF
Error: $ZIP does not exist.

Run scripts/release.sh first to build, sign, and notarize the artifact.
Make sure APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD, and APPLE_TEAM_ID are set.
EOF
    exit 1
fi

SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
echo "==> Publishing Claude Switch $VERSION"
echo "    Zip:    $ZIP"
echo "    SHA256: $SHA"

# ---- Pre-flight ------------------------------------------------------------

gh auth status >/dev/null 2>&1 || {
    echo "Error: gh CLI not authenticated. Run: gh auth login" >&2
    exit 1
}

OWNER_REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)"
if [[ -z "$OWNER_REPO" ]]; then
    echo "Error: could not detect owner/repo. Are you inside the main claude-switch repo?" >&2
    exit 1
fi

if git rev-parse "$TAG" >/dev/null 2>&1; then
    echo "Error: git tag $TAG already exists locally." >&2
    echo "       Delete with: git tag -d $TAG" >&2
    echo "       And on origin: git push origin :refs/tags/$TAG" >&2
    exit 1
fi
if git ls-remote --tags origin "$TAG" | grep -q "refs/tags/$TAG$"; then
    echo "Error: tag $TAG already exists on origin." >&2
    exit 1
fi
if gh release view "$TAG" >/dev/null 2>&1; then
    echo "Error: GitHub Release $TAG already exists for $OWNER_REPO." >&2
    exit 1
fi

# ---- Notes -----------------------------------------------------------------

CLEANUP_NOTES=0
if [[ -z "$NOTES_FILE" ]]; then
    # Auto-generate from commits since the previous tag reachable from HEAD.
    PREV_TAG="$(git describe --abbrev=0 --tags 2>/dev/null || true)"
    NOTES_FILE="$(mktemp -t claude-switch-release-notes)"
    CLEANUP_NOTES=1
    if [[ -n "$PREV_TAG" ]]; then
        printf '## Changes since %s\n\n' "$PREV_TAG" >> "$NOTES_FILE"
        git log "$PREV_TAG..HEAD" --pretty='- %s' >> "$NOTES_FILE"
    else
        printf '## Release %s\n\nInitial release.\n' "$VERSION" >> "$NOTES_FILE"
    fi
    cat >> "$NOTES_FILE" <<EOF

## Install

\`\`\`sh
brew tap $(echo "$TAP_REPO" | sed 's|/homebrew-||')
brew install --cask claude-switch
\`\`\`

Notarized by Apple. macOS 14+.

Claude Switch is an independent open-source project. It is not affiliated
with, endorsed by, or sponsored by Anthropic.
EOF
    echo "==> Auto-generated release notes from commits since ${PREV_TAG:-<none>}"
fi

# ---- Tag + push ------------------------------------------------------------

echo "==> Tagging $TAG"
git tag "$TAG"
echo "==> Pushing tag to origin"
git push origin "$TAG"

# ---- GitHub Release --------------------------------------------------------

echo "==> Creating GitHub Release"
DRAFT_ARG=()
[[ "$DRAFT" == "1" ]] && DRAFT_ARG=(--draft)
gh release create "$TAG" "$ZIP" \
    --title "$TAG" \
    --notes-file "$NOTES_FILE" \
    "${DRAFT_ARG[@]}"

[[ "$CLEANUP_NOTES" == "1" ]] && rm -f "$NOTES_FILE"

# Stop here if the release is a draft. Updating the cask would point users
# at a not-yet-public download.
if [[ "$DRAFT" == "1" ]]; then
    echo
    echo "Release created as draft. Skipping Homebrew tap update."
    echo "Publish the draft on GitHub, then re-run with --notes-file to land the cask."
    exit 0
fi

# ---- Update Homebrew tap ---------------------------------------------------

echo "==> Updating Homebrew tap: $TAP_REPO"
if [[ -d "$TAP_CHECKOUT/.git" ]]; then
    echo "    Reusing checkout: $TAP_CHECKOUT"
    git -C "$TAP_CHECKOUT" fetch origin
    git -C "$TAP_CHECKOUT" checkout main
    git -C "$TAP_CHECKOUT" pull --ff-only origin main
else
    echo "    Cloning to: $TAP_CHECKOUT"
    mkdir -p "$(dirname "$TAP_CHECKOUT")"
    rm -rf "$TAP_CHECKOUT"
    gh repo clone "$TAP_REPO" "$TAP_CHECKOUT" -- --quiet
fi

CASK="$TAP_CHECKOUT/$CASK_PATH_IN_TAP"
if [[ ! -f "$CASK" ]]; then
    echo "Error: $CASK not found in tap. Has the tap been initialized?" >&2
    echo "       The first release should be published manually so the cask file exists." >&2
    exit 1
fi

# Bump version + sha256 in place. macOS sed needs the empty -i '' argument.
sed -i '' -E "s|^([[:space:]]*version )\"[^\"]*\"|\1\"$VERSION\"|" "$CASK"
sed -i '' -E "s|^([[:space:]]*sha256 )\"[^\"]*\"|\1\"$SHA\"|" "$CASK"

echo "==> Cask after bump:"
grep -E '^\s+(version|sha256)' "$CASK" | sed 's/^/    /'

if git -C "$TAP_CHECKOUT" diff --quiet; then
    echo "Warning: nothing changed in the cask file. version + sha256 already at target?" >&2
else
    git -C "$TAP_CHECKOUT" add "$CASK_PATH_IN_TAP"
    git -C "$TAP_CHECKOUT" commit -m "Bump claude-switch to $VERSION"
    git -C "$TAP_CHECKOUT" push origin main
fi

# ---- Done ------------------------------------------------------------------

cat <<EOF

================================================================
  Released Claude Switch $VERSION

  GitHub:   https://github.com/$OWNER_REPO/releases/tag/$TAG
  Tap:      https://github.com/$TAP_REPO

  Users can now upgrade with:
    brew upgrade --cask claude-switch
================================================================
EOF
