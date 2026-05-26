# Claude Switch

A macOS menu bar app for switching between multiple Claude (Anthropic) subscription
accounts without logging out and back in. Inspired by the Tailscale account switcher.

Each account is a fully isolated world: its own projects, conversation history, MCP
servers, settings, plugins, skills, and login. Click an account in the menu bar to make
the whole machine use it.

## How it works

Claude Code stores its login tokens in the macOS Keychain (item `Claude Code-credentials`)
and its identity plus state in `~/.claude.json`, with the rest of its data under
`~/.claude/`. Claude Switch keeps one isolated copy of all of that per account under
`~/.claude-switch/profiles/<id>/`, points `~/.claude` at the active account, and swaps
the Keychain token on switch. See `docs` / the plan for the full mechanism.

## Build and run

Requires Xcode 16+ (Swift 6) on macOS 14+.

```sh
# Run the test suite (core engine)
swift test

# Build and assemble the app bundle, then launch it
scripts/build-app.sh
open "build/ClaudeSwitch.app"
```

The first time the app reads the Keychain it will ask for permission. Click
**Always Allow** so future switches are silent.

## Project layout

- `Sources/ClaudeSwitchCore/` — UI-free switching engine (testable).
- `Sources/ClaudeSwitch/` — AppKit + SwiftUI menu bar shell.
- `Tests/ClaudeSwitchCoreTests/` — engine unit tests.
- `scripts/build-app.sh` — assembles and ad-hoc signs `ClaudeSwitch.app`.
