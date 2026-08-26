# Brim development knowledge base

Brim is a native macOS app for checking AI usage, controlling music, managing tasks and meetings, and dictating in Indonesian or English. The main surfaces are the notch panel, menu bar, and optional Touch Bar.

## Start here

1. Read this file, then run `git status -sb` and `git log -5 --oneline`. Preserve unrelated work. Check the implementation if a note conflicts with the current branch.
2. Use [README.md](README.md) for product behavior, provider details, permissions and limitations. See [INSTALL.md](INSTALL.md) for setup. Keep development decisions and handoffs in this file.
3. Before finishing a development task, update the affected sections here and add a short entry under **Handoff log**. Include the update in the same change as the implementation. Correct outdated guidance instead of retaining conflicting instructions.

## Build, test and install

[Package.swift](Package.swift) defines a Swift Package Manager executable targeting macOS 14+ in Swift 5 language mode. Voice typing requires macOS 26+. Run commands from the repository root.

```zsh
# Match the installer workaround for a missing SwiftUI macro plugin in the macOS 27 CLT SDK.
if [[ "$(xcode-select -p)" == /Library/Developer/CommandLineTools && -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk ]]; then
  export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
fi
swift build -c release
zsh scripts/test-touchbar.sh
# Full script suite, stopping at the first failure
for test_script in scripts/test-*.sh; do
  zsh "$test_script" || break
done
```

- Run the relevant scripts below. Many extract Swift declarations by name or source boundaries into temporary files. When moving code, check the extraction and assertions still cover the production implementation.
- A release build alone leaves the installed app unchanged. For a local rollout, `zsh scripts/install.sh` builds, bundles resources and helpers, signs, replaces and reopens Brim. It can download Whisper components. The destination is normally `/Applications/Brim.app`, with a per-user fallback. Preserve the signing identity to avoid losing macOS permissions.
- Report separately what was tested, installed, and published. A simulated click or an offscreen render cannot confirm the physical Touch Bar. Keep generated bundles, recordings, credentials and local preferences out of commits.
- When publishing is requested, check the current remote and branch first. The project remote is `origin` at [swidaryanto/Brim](https://github.com/swidaryanto/Brim). `upstream` points to the original project. Verify the pushed commit against `git ls-remote origin refs/heads/main`. A direct push to main needs no separate merge.

## Code and test map

Source files below live in [Sources/Brim](Sources/Brim). Test names expand to `scripts/test-<name>.sh`.

| Area | Start with | Tests |
| --- | --- | --- |
| App lifecycle, provider fetches, cache, quota panel, menu bar | `main.swift`, `Insights.swift` | parser, reset, windows, codex, gemini, insights, panel |
| Touch Bar, shared dot animation, battery menu | `TouchBar.swift`, `SettingsView.swift`, `main.swift`, `UsageDots.swift`, `Power.swift`, `BatteryMenu.swift` | touchbar, battery, panel |
| Voice shortcut, recording, cleanup, offline transcription | `VoiceIsland.swift`, `Voice.swift`, `Whisper.swift`, `WhisperServer.swift`, `VoiceDebug.swift`, `OfficeNetwork.swift` | voice, send, whisper, whisper-idle |
| Music and synchronized lyrics | `NowPlaying.swift`, `NowPlayingViews.swift`, `Lyrics.swift`, `support/nowplaying/` at repo root | lyrics, lyric-split, time |
| Tasks and meetings | `Todoist.swift`, `TodoistViews.swift`, `Reminders.swift`, `CalendarWatch.swift`, `CalendarViews.swift` | todoist, reminders, meetings |
| Settings, alerts, screen sharing | `SettingsView.swift`, `BrimFeatures.swift`, `AlertIsland.swift`, `CaptureStealth.swift` | panel plus manual checks for the changed behavior |

## Decisions to preserve unless the design changes

### Touch Bar and motion

- `showIn` in the `id.septian.brim` defaults domain selects `menuBar`, `touchBar` or `touchBarSimple`. The physical Touch Bar stays dark in both macOS appearances. Keep light text and icons, including after an appearance change. Private Touch Bar APIs may change with macOS.
- Standard uses 8.5 pt percentage text, 7.5 pt reset text and optional horizontal dots. General → Usage chips → Touch Bar → Show dots saves `touchBarShowDots` (default on). Align percentage and reset text by their vertical centers in both Standard states. With dots off, center the labels without changing chip width or panel dots. Simple keeps the vertical gauges. Grok, Gemini and Codex use 14 pt icons in Standard and 15 pt in Simple. Claude uses its own aspect ratio. Keep the small gaps between agents. Claude is first in both layouts, with no leading spacer or Escape button.
- The panel uses 15 dots. Standard and the panel share `UsageDotMeter`. Consumption fades right to left in 160 ms. A refill after rollover or a return to 100% runs left to right in 250 ms. Reduce Motion uses a 100 ms crossfade. First readings, unchanged refreshes and the five-second Touch Bar tick should never replay the effect.
- The local date sits above the time, right-aligned immediately left of the battery, at 7 pt and 8 pt respectively. The existing five-second timer aligns to minute boundaries. Check midnight, long music titles and spacing on both display modes.
- Battery data comes from IOKit independently of the menu bar icon. The ring is green at 61–100%, amber at 21–60%, red at 0–20%. Active charging overrides the range with cyan. Only the lightning bolt pulses, over 1.4 seconds. Reduce Motion keeps it still. Connecting power and actively charging are distinct.
- Tapping the ring opens Brim's AppKit menu. Keep status labels readable and noninteractive. Activity Monitor provides access to per-app energy details. `zsh scripts/test-battery.sh --interactive` briefly opens and dismisses the menu using a live battery reading.

## Handoff log

Keep the newest entries first. Record durable decisions above and keep this log short. Use Git history for older implementation details. For each completed change, include the date, behavior and reason, verification, and any unresolved issue. Add a commit or PR reference when known. Never invent a hash for an uncommitted change.

| Date | Change and rationale | Verification and follow-up |
| --- | --- | --- |
| 2026-12-23 | Todoist tests now cover JSON task parsing, default priority, recurrence and leap days. `scripts/test-todoist.sh` had only checked due-date strings and sort order. | `scripts/test-todoist.sh` covers missing fields, defaults and 29 February. |
| 2026-12-23 | Reminder tests now cover midnight and reject 24:00. "Call 00.00" already set 00:00, and "Call 24.00" already stayed in the title, but those edges were untested. | `scripts/test-reminders.sh` covers 00.00, 0000, 23.59 and 24:00. |
| 2026-12-23 | Insights tests now cover an empty cwd and cache-token totals. Those lines already counted as Other and summed cache tokens, but `scripts/test-insights.sh` only checked a normal project line. | `scripts/test-insights.sh` covers empty cwd, cache tokens and a missing request id. |
| 2026-12-23 | Whisper idle shutdown now signals the helper pid after Process.terminate() and waits for exit. On Linux, a helper started on the server queue inherited a blocked signal mask, so terminate() and SIGTERM left it running. The idle test also uses `$TMPDIR` or `/tmp` and imports FoundationNetworking. | `scripts/test-whisper-idle.sh` runs on Linux. |
| 2026-12-23 | INSTALL.md now tells an installer to mention Codex when a session is missing, and not to read `~/.codex/auth.json`. Codex usage was already optional in the app. | INSTALL.md sign-in and credential list include Codex. |
| 2026-12-23 | README no longer tells people to use the Touch Bar chevron for Escape. That button was removed; the chevron still hands the bar back to the front app. | README Touch Bar copy matches the current bar. |
| 2026-12-23 | Synced lyrics now read "[01:02:03.00]" hour stamps. Those lines were dropped, so a long track lost its later cues. | `scripts/test-lyrics.sh` covers hour stamps beside the usual mm:ss form. |
| 2026-12-23 | Lyric artist cleanup now drops "– Topic" and "— Topic" the same way as "- Topic". An en dash or em dash previously stayed in the LRCLIB artist name. | `scripts/test-lyrics.sh` covers both Topic dashes. |
| 2026-12-23 | Meeting notes now recognize an uppercase "HTTPS://" join link. The URL pattern was case-sensitive, so those notes had no Join button. | `scripts/test-meetings.sh` covers HTTPS Zoom and Meet links. |
| 2026-12-23 | Meeting Join now prefers a Google Meet link even when the host is written "Meet.Google.com". The host check was case-sensitive, so Zoom won. | `scripts/test-meetings.sh` covers a mixed-case Meet host beside a Zoom link. |
| 2026-12-23 | Voice cleanup now keeps "Wispr Flow" when the recognizer already heard "wispr flow". The first word was capitalized and "flow" stayed lowercase. | `scripts/test-voice.sh` covers "wispr flow" and "open wispr flow". |
| 2026-12-23 | README Development now lists the reset, windows, Todoist, send, lyric-split, time, Whisper idle, Touch Bar and battery test scripts that already existed. | The Development block matches `scripts/test-*.sh`. |
| 2026-12-23 | Voice cleanup tests now cover Todoist, Figma, Claude Code, MacBook and the Indonesian filler "anu". Those replacements already ran, but `scripts/test-voice.sh` only checked OS names. | `scripts/test-voice.sh` covers the product-name fixes. |
| 2026-12-23 | Codex tests now cover a weekly-only window, an unknown plan name, and an extra limit with no name. Those payloads already parsed, but the dedicated Codex tests did not check them. | `scripts/test-codex.sh` covers the fallbacks. |
| 2026-12-23 | Neon quota tests now cover the Gemini 3 fallback buckets. pickBucket already preferred gemini-3.1-pro, then any gemini-3 model, after gemini-4. | `scripts/test-gemini.sh` covers that order. |
| 2026-12-23 | Lyric title cleanup now keeps the original text when the song part is empty. "Artist - " previously became an empty LRCLIB search. | `scripts/test-lyrics.sh` covers a trailing hyphen and en dash. |
| 2026-12-23 | Compact token counts now promote to "T" at a trillion. 1,000,000,000,000 previously showed as "1,000B". | `scripts/test-insights.sh` covers the B-to-T boundary. |
| 2026-12-23 | Reminder quick-add now reads a trailing "jam 8", "pukul 9" or "at 14" as an on-the-hour time. Those phrases previously stayed in the title. | `scripts/test-reminders.sh` covers the hour form and keeps "Look at 9 issues" as a title. |
| 2026-12-23 | Reminder date words now apply without a clock time. "Standup besok" previously stayed on today and kept "besok" in the title. | `scripts/test-reminders.sh` covers tomorrow, besok and lusa with no time. |
| 2026-12-23 | Reminder quick-add now treats "lusa" as the day after tomorrow. "Standup lusa 09.15" previously stayed on today and kept "lusa" in the title. | `scripts/test-reminders.sh` covers lusa with a clock time. |
| 2026-12-23 | Reminder quick-add now drops "pukul" with the clock time. "Call pukul 14.30" previously kept "pukul" in the title. | `scripts/test-reminders.sh` covers pukul, including tomorrow. |
| 2026-12-23 | Music and voice clocks now show "0:00" for a negative duration. A backward clock step previously printed "0:-1". | `scripts/test-time.sh` covers negative fractions, seconds and minutes. |
| 2026-12-23 | Todoist sort now uses the same calendar as the overdue check. All-day "today" was treated as overdue when the process time zone was behind the due date's zone, which also broke `scripts/test-todoist.sh` on Linux. | `scripts/test-todoist.sh` sorts with the Jakarta calendar. Foundation scripts that run on Linux passed. |
| 2026-12-23 | Lyric title cleanup now splits "Artist – Song" and "Artist — Song" the same way as "Artist - Song". An en dash or em dash previously left the artist in the LRCLIB search title. | `scripts/test-lyrics.sh` covers both dashes and an empty artist fallback. |
| 2026-12-23 | Reminder quick-add now treats "9:30 pm", "9:30pm" and "2pm" as 12-hour times. Those phrases previously kept am/pm in the title and stored 9:30 pm as 09:30. | `scripts/test-reminders.sh` covers pm, am, noon, midnight and a bare hour. |
| 2026-12-23 | Compact token counts now promote to the next suffix when rounding reaches 1,000 of the current unit. 999,950 previously showed as "1,000K" instead of "1M". | `scripts/test-insights.sh` covers the K, M and B boundaries. |
| 2026-12-22 | Quota window labels now use the singular "1 hour" and "1 minute". A 3600-second or 60-second window previously read "1 hours" or "1 minutes" in tooltips, details and alerts. | `scripts/test-windows.sh` covers the singular labels. Foundation scripts that run on Linux passed. |
