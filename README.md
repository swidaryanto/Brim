# ClaudeQuota

**Your Claude limits, one glance away.** A tiny native macOS menu-bar app that shows how much of your Claude plan's 5-hour and weekly usage you have left, and when each one resets.

<p align="center"><img src="docs/screenshot.png" alt="ClaudeQuota panel in dark mode with 5-hour and weekly remaining usage" width="340"> <img src="docs/screenshot-light.png" alt="ClaudeQuota panel in light mode" width="340"></p>
<p align="center"><img src="docs/menubar.png" alt="Menu bar ring showing 100, 78, 45 and 12 percent left, in dark and light menu bars" width="440"></p>
<p align="center"><sub>Rendered with example data.</sub></p>

- **Always visible:** a ring in the menu bar with the 5-hour % left inside it. The ring empties clockwise as you use your plan; it fades when the numbers are old.
- **One click:** 5-hour and weekly % left, reset times, and your plan.
- **Light on requests:** reads the usage copy Claude Code already keeps on your Mac first, and only asks Claude directly when that copy is over 5 minutes old. Backs off when Claude rate-limits the check.
- **Remembers:** the last numbers survive restarts, so the panel never starts empty.
- **Alerts:** a macOS notification when the 5-hour or weekly limit reaches 80% and 95% used, once per reset period.
- **Your stats:** tokens today and per day, streak, and top models and projects from Claude Code's logs on this Mac.
- **Settings:** "Open at login" and "Usage alerts" behind the gear button.
- **Small and private:** SwiftUI + AppKit, no dependencies, no analytics.

**Requires:** macOS 14+, Apple Command Line Tools or Xcode, and Claude Code signed in with a Claude subscription (Pro, Max, Team or Enterprise). Tested on Apple Silicon. API-key-only setups have no plan quota to show.

## Install

```sh
git clone https://github.com/swidaryanto/ClaudeQuota.git
cd ClaudeQuota
./scripts/install.sh
```

Builds locally, installs to `/Applications` (or `~/Applications` if needed), and launches. No administrator password required. Run the same script again to update. To have an AI agent do it, point it at [INSTALL.md](INSTALL.md).

## How it gets your usage

1. **Claude Code's local copy.** Claude Code saves its latest usage response in `~/.claude.json` (`cachedUsageUtilization`). Reading it needs no network request.
2. **Claude directly.** When that copy is over 5 minutes old, the app calls `https://api.anthropic.com/api/oauth/usage` with your existing Claude Code login. It reads that login from the macOS Keychain item `Claude Code-credentials` through `/usr/bin/security`, the same tool Claude Code uses, so no extra Keychain prompt appears. Only the Claude part of that item is read; other logins stored there are ignored.

The app never refreshes, stores, logs or sends your login anywhere else. If the session expires, it shows the last numbers faded and asks you to open Claude Code. Only the usage numbers are cached in the app's preferences.

## Privacy & limitations

This is an unofficial tool, not affiliated with Anthropic. It uses an undocumented usage endpoint that may change or rate-limit. It shows plan usage percentages, not token counts or costs.

## Development

```sh
swift build -c release   # with Command Line Tools on macOS 27, prefix SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
zsh scripts/test-parser.sh
zsh scripts/test-panel.sh
zsh scripts/test-insights.sh
```

To uninstall, quit ClaudeQuota (power button in the panel), turn off "Open at login" first if you enabled it, and move `ClaudeQuota.app` to the Trash.

## Credits

Forked from [Mini Token Bar](https://github.com/sanekovs/minitokenbar) by Alex (a Codex quota menu-bar app), [MIT License](LICENSE). Claude, the Claude logo and the Claude Code mascot are trademarks of Anthropic; see [asset attribution](Sources/ClaudeQuota/Resources/ATTRIBUTION.md).
