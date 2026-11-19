# Brim

**How close you are to the brim of your AI limits, at a glance.** A tiny native macOS app that shows how much of your Claude plan (5-hour and weekly) and your Grok Bot plan (weekly) you have left, in the menu bar or on the Touch Bar.

<p align="center"><img src="docs/screenshot.png" alt="Brim panel in dark mode with Claude and Grok Bot usage" width="340"> <img src="docs/screenshot-light.png" alt="Brim panel in light mode" width="340"></p>
<p align="center"><img src="docs/menubar.png" alt="Menu bar pills with the Claude mascot and Grok Bot mark, in light and dark menu bars" width="460"></p>
<p align="center"><sub>Panel and menu bar rendered with example data.</sub></p>

- **Menu bar:** one pill per service, shaped like the macOS microphone indicator. The outline fills clockwise with the % left, with the logo and number inside. One colour, like Apple's own icons. It fades when the numbers are old.
- **Touch Bar (optional):** takes over the whole Touch Bar like [Pock](https://pock.app): esc, a usage chip per service, an animated play/pause button, and brightness and volume meters you can slide. A simple style shows just the logos with a battery-style gauge.
- **Panel:** Claude 5-hour and weekly % left with reset times and plan. Grok Bot weekly % left, its share of the limit, and a split by source (You, Routines, Bot-to-Bot) per day. Plus your Claude Code stats: tokens per day, streak, top models and projects.
- **Alerts:** a notification at 80% and 95% used, once per reset period, for each limit.
- **Light on requests:** Claude numbers come from the copy Claude Code already keeps on your Mac first; each service is asked at most every 5 minutes, with back-off when rate-limited.
- **Small and private:** SwiftUI + AppKit, no dependencies, no analytics.

<p align="center"><img src="docs/touchbar.png" alt="Brim on the Touch Bar: esc, Claude 72% resets 14.10, Grok Bot 100% resets 26 Nov, play button, brightness and volume meters" width="900"></p>
<p align="center"><img src="docs/touchbar-simple.png" alt="Brim on the Touch Bar, simple style with logos and vertical gauges" width="900"></p>

**Requires:** macOS 14+, Apple Command Line Tools or Xcode. For Claude: Claude Code signed in with a Claude subscription (Pro, Max, Team or Enterprise). For Grok Bot: the Grok Bot app signed in. Either service on its own works. The Touch Bar mode needs a MacBook Pro with a Touch Bar. Tested on Apple Silicon.

## Install

```sh
git clone https://github.com/swidaryanto/Brim.git
cd Brim
./scripts/install.sh
```

Builds locally, installs to `/Applications` (or `~/Applications` if needed), and launches. No administrator password required. Run the same script again to update. If the older ClaudeQuota app is installed, the script removes it and Brim keeps its saved settings. To have an AI agent do it, point it at [INSTALL.md](INSTALL.md).

## Settings

The gear button in the panel:

- **Open at login** (on after the first launch).
- **Usage alerts at 80% and 95%.**
- **Show usage in:** Menu bar, Touch Bar, or Touch Bar simple.

In the Touch Bar modes the menu bar pills are hidden. Tap a usage chip to open the panel, or open Brim from Spotlight or Applications. The `›` button at the right hands the Touch Bar back to the app in front; the small mascot in the Control Strip brings Brim back. The esc key needs Accessibility access the first time (System Settings → Privacy & Security → Accessibility).

## How it gets your usage

**Claude**

1. **Claude Code's local copy.** Claude Code saves its latest usage response in `~/.claude.json` (`cachedUsageUtilization`). Reading it needs no network request.
2. **Claude directly.** When that copy is over 5 minutes old, Brim calls `https://api.anthropic.com/api/oauth/usage` with your existing Claude Code login. It reads the login from the Keychain item `Claude Code-credentials` through `/usr/bin/security`, the same tool Claude Code uses. Only the Claude part of that item is read.

**Grok Bot**

Grok Bot shares the Cursor login saved in the Keychain item `cursor-access-token`. Brim reads it through `/usr/bin/security` and calls Cursor's dashboard service at `api2.cursor.sh` (`GetSandUsageStatus` for the weekly %, `GetGrokBotUsageBreakdown` for the split by source), the same calls the Grok Bot app makes for its Usage page.

Brim never refreshes, stores, logs or sends either login anywhere else. If a session expires, it shows the last numbers faded and asks you to open Claude Code or Grok Bot. Only the usage numbers are cached in the app's preferences.

## Privacy & limitations

Brim is an unofficial tool, not affiliated with Anthropic, xAI or Anysphere. Both usage endpoints are undocumented and may change or rate-limit. Brim shows plan usage percentages, not costs.

The Touch Bar mode uses private macOS frameworks (DFRFoundation, DisplayServices, MediaRemote), as Pock and MTMR do. They work on current macOS but may break after an update; the setting is hidden when they are missing. Recent macOS often doesn't share what is playing, so the play/pause icon then follows your taps.

## Development

```sh
swift build -c release   # with Command Line Tools on macOS 27, prefix SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
zsh scripts/test-parser.sh
zsh scripts/test-panel.sh
zsh scripts/test-insights.sh
```

To uninstall, quit Brim (power button in the panel), turn off "Open at login" first, and move `Brim.app` to the Trash.

## Credits

Forked from [Mini Token Bar](https://github.com/sanekovs/minitokenbar) by Alex (a Codex quota menu-bar app), [MIT License](LICENSE). Touch Bar approach inspired by [Pock](https://github.com/pock/pock). Logos are drawn in code; see [asset attribution](Sources/Brim/Resources/ATTRIBUTION.md).
