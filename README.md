# Claude Switch

A macOS menu bar app for managing multiple Claude (Anthropic) subscription
accounts on one Mac. Pick the **default** account from the menu bar, then
**bind specific folders** to specific accounts so each terminal runs the
right one. Two terminals in two bound folders run two accounts at the same
time, fully isolated.

Each account is its own world: its own projects, conversation history, MCP
servers, settings, plugins, skills, and login.

> Claude Switch is an independent open-source project. It is not affiliated
> with, endorsed by, or sponsored by Anthropic.

## How it works

Claude Code stores its login tokens in the macOS Keychain (item
`Claude Code-credentials`) and its identity plus state in `~/.claude.json`,
with the rest of its data under `~/.claude/`. Claude Switch keeps an
isolated copy of all of that per account under
`~/.claude-switch/profiles/<id>/config/`.

There are two ways to pick which account is used:

**1. Menu bar (the global default).** Click an account in the menu bar
dropdown to swap it into the active slot. The app repoints `~/.claude` to
that profile's `config/.claude/`, copies the snapshot to `~/.claude.json`,
and writes the saved token blob into the active Keychain item. Any terminal
that isn't inside a bound folder uses this default.

**2. Per-repo bindings (per-shell, parallel).** Bind a folder to a profile.
A small shell hook fires on `cd`: when you enter the bound folder, it
exports `CLAUDE_CONFIG_DIR=<profile-config-dir>` for that shell and stages
the profile's credentials at `<config>/.credentials.json`. The next `claude`
in that shell reads from there, treats it as a normal claude.ai session
(refreshes + rotates tokens autonomously), and runs in full isolation. No
global state changes. Another terminal in a different bound folder gets
its own config dir and its own credentials, completely independent.

Bindings stop mutating global state, so the running-`claude` guard doesn't
apply, two parallel sessions can run at the same time, and closing a
terminal cleans itself up (the env vars die with the shell).

## Install

Requires macOS 14+.

```sh
brew tap jafar-albadarneh/tap
brew install --cask claude-switch
```

That drops a notarized `ClaudeSwitch.app` into `/Applications` and puts the
bundled `claude-switch` CLI on your `PATH`. Launch from Spotlight, click
the menu bar icon to capture your first account.

The first time the app reads the Keychain it pops one macOS permission
prompt. Click **Always Allow** so future switches are silent.

### Set up shell integration

Bindings need a shell hook. From the menu bar app, open **Settings →
General → Shell Integration**. Or via CLI:

```sh
claude-switch install        # zsh or bash auto-detected
```

That writes a small marker block to your `~/.zshrc` or `~/.bashrc`. Reopen
your terminals (or `source ~/.zshrc`) and the hook is live.

### Build from source

```sh
git clone https://github.com/jafar-albadarneh/claude-switch.git
cd claude-switch
scripts/install.sh                # build, install to /Applications, launch
# or
scripts/build-app.sh              # build only, output to build/ClaudeSwitch.app
swift test                        # engine unit tests
```

`scripts/install.sh` signs with a Developer ID cert if present, ad-hoc
otherwise.

## Two accounts at the same time

The headline feature. After capturing two accounts:

1. Open **Settings → Repo Bindings**, click **+**, pick a folder, choose the
   account it belongs to. Repeat for the second account with a different
   folder.
2. Open two terminals.
3. `cd` into folder A in terminal 1, `cd` into folder B in terminal 2.
4. Run `claude` in both. They are now talking to two different accounts,
   simultaneously.

To confirm what's bound where:

```sh
claude-switch which          # which account is THIS shell on
claude-switch list           # all current bindings
```

For an at-a-glance account indicator in your shell prompt:

```sh
# In ~/.zshrc, anywhere after the shell-hook marker block
PROMPT='$(claude-switch prompt-fragment) %~ %# '
# Empty when no binding is active; "[email]" or "[custom-name]" otherwise.
```

## Settings window

Tabbed Settings window (sidebar on the left, macOS System Settings style):

- **Accounts**: manage the default account. Rows show avatar, email, plan,
  live 5-hour and 7-day quota utilization (fetched from
  `https://api.anthropic.com/api/oauth/usage`), with `DEFAULT` badged on
  whichever account is currently the menu bar's default. Click a row to
  switch the default. Per-row menu has **Rename**, **Stop managing this
  account** (safe recovery), and **Remove account** (destructive). Footer
  has **Adopt current Claude account** and **Add account**.
- **Repo Bindings**: list of `path → account` pairs. Drag-and-drop a
  folder to add, or click **+**. Click a row's account chip to switch
  which account it points at. Hover to reveal a trash icon for removal.
- **General**: Launch at Login, Shell Integration on/off, and Reveal
  buttons for the CLI binary, profiles folder, and diagnostic log.
- **About**: version + the not-affiliated disclaimer.

## Adding an account

**Add account** opens an `NSAlert` with optional email pre-fill, then runs
`claude auth login --claudeai` under `/usr/bin/script -q /dev/null` (so
claude sees a real PTY) on a background task with a non-blocking progress
panel. After login the new profile inherits onboarding-completion flags
from any existing profile, so the next interactive `claude` doesn't
re-prompt.

**Adopt current Claude account** captures whatever account is currently
signed in via Claude Code into Profile 1, without disrupting your setup.
Moves `~/.claude` into the profile store and replaces it with a symlink.
Your Keychain item is left untouched.

## Safety net

A switch is several steps stacked together: flush the active account's
state, swap a Keychain item, atomically repoint the `~/.claude` symlink,
copy `~/.claude.json` in. Before any mutation, the engine writes a
timestamped backup of the live `~/.claude.json` and the current symlink
target under `~/.claude-switch/backups/`. If any step throws, it rolls
back to that snapshot.

Bindings have no rollback story because they have no global mutation: no
symlinks repointed, no Keychain item swapped, no cleanup needed.

The **Stop managing this account** action in the per-row Accounts menu is
the safe exit door: it moves the active profile's `.claude/` back to
`~/.claude` as a regular directory and stops tracking it. The Keychain
token stays put, so you stay signed in.

## Layout on disk

```
~/.claude.json                                          (real file, per-account state)
~/.claude/                                              (symlink → active profile's config/.claude)
~/.claude-switch/
  state.json                                            ({ activeProfileID, schemaVersion })
  profiles/<id>/
    profile.json                                        (UI metadata)
    config/                                             (CLAUDE_CONFIG_DIR points here in parallel mode)
      .claude.json                                      (saved snapshot)
      .claude/                                          (the account's ~/.claude data)
      .credentials.json                                 (staged at bind time so claude can refresh)
  bindings.json                                         (per-repo bindings)
  backups/<ts>/                                         (per-switch safety snapshots)
  diagnostic.log
```

Keychain items:

- `Claude Code-credentials` / `$USER`: what `claude` reads in the default
  (no-CLAUDE_CONFIG_DIR) path. Swapped per menu-bar switch.
- `claude-switch:<profileID>` / `$USER`: each profile's saved token blob.
  Source of truth. The applier slurps any rotated tokens back into this
  item from the per-profile `.credentials.json` after claude has refreshed
  them, so it stays current.

## If you want out

```sh
# stop the app
pkill -x ClaudeSwitch

# uninstall the shell integration
claude-switch uninstall

# move your current active profile back, undo the symlink
rm ~/.claude
mv ~/.claude-switch/profiles/*/config/.claude ~/.claude

# (optional) remove the leftover backup Keychain items
for s in $(security dump-keychain login.keychain-db 2>/dev/null | \
           grep '"svce"' | awk -F'"' '/claude-switch:/{print $4}' | sort -u); do
  security delete-generic-password -s "$s" -a "$USER"
done

rm -rf ~/.claude-switch
```

Or use the in-app **Stop managing this account** menu item for the safe
part of the above. It leaves the Keychain item intact, so you stay signed
in.

## Upgrading from 0.1.x

On first 0.2.0 launch the app runs a one-time data migration:

- `profiles/<id>/claude.json` → `profiles/<id>/config/.claude.json`
- `profiles/<id>/dot-claude/` → `profiles/<id>/config/.claude/`
- `~/.claude` symlink repointed to the new path if it pointed at the old
  `dot-claude/`
- Shell hook re-installed so the eval-wrapped snippet takes effect

`state.json` gets `schemaVersion: 2` and subsequent launches skip the
migration. The move is atomic per profile with rollback on failure.

## Project layout

- `Sources/ClaudeSwitchCore/`: UI-free, dependency-injected engine
  (Paths, Profile, ProfileStore, KeychainStore, ClaudeCLI, SwitchEngine,
  SetupMigrator, LayoutMigrator, AddAccountFlow, BindingsApplier,
  ParallelActivator, ShellHookInstaller, DiagnosticLog).
- `Sources/ClaudeSwitch/`: AppKit menu bar shell + SwiftUI Settings
  window (StatusBarController, AppEnvironment, AppDelegate,
  Settings/SettingsView etc., AvatarImage, AppIcon, LaunchAtLogin).
- `Sources/claude-switch/`: the CLI used by the shell hook (subcommands:
  `ensure-for`, `bind`, `unbind`, `list`, `install`, `uninstall`, `which`,
  `prompt-fragment`).
- `Tests/ClaudeSwitchCoreTests/`: engine unit tests against a temp `HOME`,
  in-memory Keychain, and a `FakeProcessRunner` (157+ tests).
- `Resources/Info.plist`: `LSUIElement=true`, bundle id, version.
- `scripts/build-app.sh`: assembles `ClaudeSwitch.app`. Signs with the
  first available Developer ID Application cert (override via
  `CODESIGN_IDENTITY`), ad-hoc otherwise.
- `scripts/install.sh`: full install: build, stop running instance, copy
  to `/Applications`, symlink CLI into `~/.local/bin`, launch.
- `scripts/release.sh`, `scripts/publish-release.sh`: notarize + ship to
  GitHub Releases + bump the Homebrew tap. Or use the `Release` workflow
  in `.github/workflows/`.
- `scripts/generate-icon.sh`: regenerates `Resources/AppIcon.icns` from
  the brand design (gradient + white switch glyph).

## Terminal compatibility

The shell hook is a marker block in `~/.zshrc` (or `~/.bashrc`). It works
in any terminal that launches an interactive shell sourcing the standard
rc file: Terminal.app, Warp, iTerm2, Ghostty, Alacritty, kitty, WezTerm,
Hyper. tmux works too, every pane runs its own interactive shell and the
hook fires per-pane.

Notes:

- zsh installs the hook via `chpwd` (fires on every `cd`). bash installs
  it via `PROMPT_COMMAND` with a `_CLAUDE_SWITCH_LAST_PWD` guard (fires
  before the next prompt when `$PWD` has changed).
- `claude-switch install` auto-detects your `$SHELL` and installs into
  the matching rc only. If you use both shells, run it again with the
  other: `claude-switch install --shell bash`.
- Subshells started already inside a bound folder are handled by an
  initial call at the bottom of the snippet, so the env vars are set
  before the first prompt renders.
- Anything that bypasses the rc files (non-interactive shells,
  `bash -c '...'`, IDE-integrated terminals that disable shell
  integration) will not fire the hook. In those cases the shell uses the
  menu bar's default account.

## Known limitations

- The first `Claude Code-credentials` keychain read after install pops
  one access prompt. Click "Always Allow" once.
- Switching the default while a `claude` session is running is leaky.
  That session adopts the new account on its next API call. The menu bar
  warns before doing it. Bindings do not have this problem (they only
  scope per-shell, never the running session).
- The first `claude` launch in a freshly-bound folder, when the staged
  credentials are old, briefly opens a browser to `/reconnect`.
  claude.ai auto-completes the validation (you are already signed in)
  and the session resumes. After that, the session caches the validity
  and subsequent launches go straight to work.
