# Claude Switch

A macOS menu bar app for switching between multiple Claude (Anthropic) subscription
accounts without logging out and back in.

Each account is a fully isolated world: its own projects, conversation history, MCP
servers, settings, plugins, skills, and login. Click an account in the menu bar to make
the whole machine use it.

> Claude Switch is an independent open-source project. It is not affiliated with,
> endorsed by, or sponsored by Anthropic.

## How it works

Claude Code stores its login tokens in the macOS Keychain (item `Claude Code-credentials`)
and its identity plus state in `~/.claude.json`, with the rest of its data under
`~/.claude/`. Claude Switch keeps one isolated copy of all of that per account under
`~/.claude-switch/profiles/<id>/`, points `~/.claude` at the active account's dot-claude
directory via a symlink, and swaps the Keychain token on switch.

A switch is mostly a symlink repoint plus a Keychain byte swap. Only `~/.claude.json` is
copied in and out (Claude rewrites it constantly, so a symlink would get clobbered).
Backups are taken before every mutation, and a failed switch rolls back to the
captured pre-call state.

## Install

Requires macOS 14+.

```sh
brew tap jafar-albadarneh/tap
brew install --cask claude-switch
```

That drops a notarized `ClaudeSwitch.app` into `/Applications` and puts the bundled
`claude-switch` CLI on your `PATH`. Launch from Spotlight, then click the menu bar
icon to add your first account.

The first time the app reads the Keychain it will pop one macOS permission prompt.
Click **Always Allow** so future switches are silent.

### Build from source

If you want to hack on it or install without Homebrew, you'll need Xcode Command
Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/jafar-albadarneh/claude-switch.git
cd claude-switch
scripts/install.sh                # build, install to /Applications, launch
# or
scripts/build-app.sh              # build only, output to build/ClaudeSwitch.app
swift test                        # engine unit tests
```

`scripts/install.sh` signs with a Developer ID cert if present, ad-hoc otherwise.

## Menu bar features

- **Account rows** — avatar (colored initials), display name, email/plan, the
  active account's live 5-hour and 7-day quota utilization (fetched from
  `https://api.anthropic.com/api/oauth/usage`), per-profile message/session
  counts from `stats-cache.json`, and a checkmark on the active account.
  Click to switch. Switching while a `claude` process is running shows a
  "Switch Anyway / Cancel" confirmation.
- **Adopt current Claude account…** — first-run capture of your existing `~/.claude`
  setup as Profile 1. Moves the directory into the profiles store and replaces
  `~/.claude` with a symlink. Your Keychain item is left untouched.
- **Add account…** — opens an `NSAlert` with optional email pre-fill, then runs
  `claude auth login --claudeai` under `/usr/bin/script -q /dev/null …` (so claude
  sees a real PTY) on a background task with a non-blocking progress panel. After
  login completes the new profile inherits the onboarding-completion flags from any
  existing profile, so the next interactive `claude` doesn't re-prompt for sign-in.
- **Remove account…** — pops a picker and a destructive-style confirm. If you remove
  the active account, the live `~/.claude` symlink and active Keychain item are also
  cleared (effective sign-out).
- **Stop managing this account…** — safe recovery: moves the active profile's
  `dot-claude` back to `~/.claude` as a regular directory and stops tracking it.
  Your account stays signed in.
- **Show Diagnostic Log** — opens `~/.claude-switch/diagnostic.log` in the default
  editor. The log captures subprocess invocations (command, exit, stderr) and a
  post-login snapshot of `~/.claude.json` keys, Keychain item size,
  `claude auth status --json` output, and the contents of `~/.claude/sessions/`.
  Never includes raw tokens.
- **Launch at Login** — checkable; backed by `SMAppService.mainApp`. Toggle to
  enable; the system surfaces the entry under System Settings → General →
  Login Items.
- **Reveal Profiles in Finder** — opens `~/.claude-switch/`.

## Layout on disk

```
~/.claude.json                                          (real file; per-account state)
~/.claude/                                              (symlink → active profile)
~/.claude-switch/
  state.json                                            ({ activeProfileID })
  profiles/<id>/
    profile.json                                        (UI metadata)
    claude.json                                         (saved snapshot)
    dot-claude/                                         (the account's ~/.claude data)
  backups/<ts>/                                         (per-switch safety snapshots)
  diagnostic.log
```

Keychain items:

- `Claude Code-credentials` / `$USER` — what `claude` reads. Swapped per switch.
- `claude-switch:<profileID>` / `$USER` — the profile's saved token blob.

## If you want out

```sh
# stop the app
pkill -x ClaudeSwitch

# move your current active profile back, undo the symlink
rm ~/.claude
mv ~/.claude-switch/profiles/*/dot-claude ~/.claude

# (optional) remove the leftover backup Keychain items
for s in $(security dump-keychain login.keychain-db 2>/dev/null | \
           grep '"svce"' | awk -F'"' '/claude-switch:/{print $4}' | sort -u); do
  security delete-generic-password -s "$s" -a "$USER"
done

rm -rf ~/.claude-switch
```

Or use the in-app **Stop managing this account…** menu item, which does the safe part
of the above for the active profile and leaves the Keychain item intact.

## Project layout

- `Sources/ClaudeSwitchCore/` — UI-free, dependency-injected switching engine
  (Paths, Profile, ProfileStore, KeychainStore, ClaudeCLI, SwitchEngine,
  SetupMigrator, AddAccountFlow, DiagnosticLog, …).
- `Sources/ClaudeSwitch/` — AppKit menu bar shell (StatusBarController,
  AppEnvironment, AvatarImage, AppIcon, LaunchAtLogin).
- `Tests/ClaudeSwitchCoreTests/` — engine unit tests against a temp `HOME`,
  in-memory Keychain, and a `FakeProcessRunner`.
- `Resources/Info.plist` — `LSUIElement=true`, bundle id, version.
- `scripts/build-app.sh` — assembles `ClaudeSwitch.app`. Signs with the first
  available Developer ID Application cert (override via `CODESIGN_IDENTITY`),
  ad-hoc otherwise.
- `scripts/install.sh` — full install: build, stop running instance, copy to
  `/Applications`, symlink CLI into `~/.local/bin`, launch.
- `scripts/generate-icon.sh` — regenerates `Resources/AppIcon.icns` from the
  brand design (gradient + white switch glyph) using a one-off Swift renderer
  + `sips` + `iconutil`. The committed `.icns` is what Finder/Dock pick up.

## Known limitations

- Real `claude` runs under cmux's `/Applications/cmux.app/Contents/Resources/bin/claude`
  wrapper. The wrapper passes through to the real binary at `~/.local/bin/claude` when
  `CMUX_SURFACE_ID` is not set (our subprocess case), so we end up at the same place.
- The first `Keychain Code-credentials` read after install pops one access prompt.
  Click "Always Allow" once.
- Switching while a `claude` session is running is leaky — that session adopts the new
  account on its next API call. The app warns before doing it.
