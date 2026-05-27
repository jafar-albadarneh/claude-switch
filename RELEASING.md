# Releasing Claude Switch

How to cut a new release and ship it via the Homebrew tap. Three one-time
setup steps, then the per-release loop is `release.sh` plus a tap update.

---

## One-time setup

### 1. Create a Developer ID Application certificate

This is the cert that lets you sign apps for distribution outside the Mac App
Store. It's a separate cert from the "Apple Development" one Xcode hands out
for local debugging.

1. Sign in to https://developer.apple.com/account with `jafar.albadarneh@gmail.com`.
2. Go to **Certificates, Identifiers & Profiles → Certificates**.
3. Click the **+** button. Pick **Developer ID Application** under "Software".
4. Open **Keychain Access** on your Mac, **Certificate Assistant →
   Request a Certificate from a Certificate Authority**. Save the CSR to disk.
5. Upload the CSR in the dev portal, download the resulting `.cer` file.
6. Double-click the `.cer` to add it to your login keychain.
7. Verify it's there:

   ```sh
   security find-identity -v -p codesigning | grep "Developer ID Application"
   ```

   You should see one line. That string is what `release.sh` auto-detects.

### 2. Create an app-specific password for notarization

`notarytool` will not accept your real Apple ID password; it requires an
app-specific one.

1. Sign in to https://appleid.apple.com with the same Apple ID.
2. **Sign-In and Security → App-Specific Passwords → +**.
3. Label it `claude-switch notarytool`. Copy the 16-character token
   (`xxxx-xxxx-xxxx-xxxx`) somewhere safe; Apple will only show it once.

### 3. Find your Team ID

Apple Developer Portal → **Membership Details → Team ID**. Ten alphanumeric
characters. Copy it.

### 4. Stash the credentials

Don't commit them. Put them in a file outside the repo (or in `direnv`):

```sh
# ~/.envs/claude-switch-release.env
export APPLE_ID="jafar.albadarneh@gmail.com"
export APPLE_APP_SPECIFIC_PASSWORD="xxxx-xxxx-xxxx-xxxx"
export APPLE_TEAM_ID="ABCDE12345"
```

Then `source ~/.envs/claude-switch-release.env` before each release.

### 5. Create the Homebrew tap repo

1. Create an empty public GitHub repo: `jafar-albadarneh/homebrew-tap`.
2. Clone it locally.
3. Copy `brew-tap/Casks/claude-switch.rb` from this repo into the tap repo
   at `Casks/claude-switch.rb`.
4. Commit, push. The first user who runs `brew tap jafar-albadarneh/tap`
   will now see the cask.

---

## Per-release flow (CI, recommended)

Once the seven GitHub secrets in `.github/workflows/release.yml` are set
(see the comment block at the top of that file), releases are one push:

```sh
# Bump version in Info.plist + Version.swift, commit
git tag v0.2.1
git push origin v0.2.1
```

The `Release` workflow on `macos-14` will then build, sign, notarize,
staple, create the GitHub Release, and bump the Homebrew tap. PRs and
pushes to `main` run the `Test` workflow (`swift build && swift test`).

For the manual flow (no CI, or before the secrets are added), see below.

## Per-release flow (manual fallback)

### 1. Bump the version

Two files hold the version, keep them in sync:

```sh
# Resources/Info.plist (CFBundleShortVersionString)
# Sources/ClaudeSwitchCore/Version.swift (CoreInfo.version)
```

For 0.1.0 → 0.1.1, update both. Commit the bump.

### 2. Build the release artifact

```sh
source ~/.envs/claude-switch-release.env
scripts/release.sh
```

What this does:

1. Reads the version from `Info.plist`.
2. Builds release `ClaudeSwitch.app` with the Developer ID Application cert
   (hardened runtime + secure timestamp).
3. Zips the bundle and uploads it to Apple's notary service via `notarytool`.
   Apple replies with an accept/reject after about 1–5 minutes.
4. Staples the resulting notary ticket onto the local bundle so the system
   doesn't need to phone home on first launch.
5. Re-zips the stapled bundle as `build/ClaudeSwitch-<version>.zip`.
6. Prints the file's `sha256`.

Smoke-test the artifact before publishing:

```sh
# Pretend you're a fresh user
cd /tmp && unzip -q ~/Desktop/projects/claude-switch/build/ClaudeSwitch-0.1.0.zip
spctl --assess --type execute -vv ClaudeSwitch.app
# expect: ClaudeSwitch.app: accepted
#         source=Notarized Developer ID
```

### 3. Publish to GitHub and the Homebrew tap

One command:

```sh
scripts/publish-release.sh
```

That tags `vX.Y.Z` locally, pushes the tag, creates the GitHub Release
with the zip attached (notes auto-generated from `git log` since the
previous tag), then clones the Homebrew tap into `build/homebrew-tap`,
bumps `version` + `sha256` in `Casks/claude-switch.rb`, commits, and
pushes.

To write your own release notes, pass a file:

```sh
scripts/publish-release.sh --notes-file CHANGELOG-0.1.1.md
```

To create the GitHub Release as a draft (and skip the tap update so users
don't see the cask point at a hidden download):

```sh
scripts/publish-release.sh --draft
```

The script bails loudly on conflict (tag exists, release exists, zip
missing, gh not authenticated) without modifying anything, so re-running
after fixing the cause is safe.

### 4. Verify from a clean install

```sh
brew uninstall --cask --zap claude-switch 2>/dev/null || true
brew install --cask claude-switch
open -a "Claude Switch"
```

---

## Troubleshooting

**`notarytool` rejects the submission.** Run
`xcrun notarytool log <submission-id> --apple-id ...` to fetch the JSON log.
Common causes: missing `--options runtime` in codesign, missing
`--timestamp`, unsigned helper binaries inside the bundle. `build-app.sh`
sets both flags for the top-level signature; if you add helper executables
later they each need their own sign step.

**`spctl --assess` says "rejected".** The bundle wasn't notarized or the
staple step failed. Re-run `xcrun stapler validate ClaudeSwitch.app`.

**Homebrew users see "cask not installed correctly".** Almost always a
sha256 mismatch between the zip you uploaded and the cask's `sha256` line.
Re-print the sha256 with `shasum -a 256 build/ClaudeSwitch-<version>.zip`
and fix the cask.

**Apple revokes the Developer ID cert.** Rare, but happens if it leaks. You
re-issue it in the dev portal, then re-release. Already-installed users are
unaffected (stapled tickets keep working).
