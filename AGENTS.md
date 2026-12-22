# Brim development knowledge base

Brim is a native macOS app for checking AI usage, controlling music, managing tasks and meetings, and dictating in Indonesian or English. The main surfaces are the notch panel, menu bar, and optional Touch Bar.

## Start here

1. Read this file, then run `git status -sb` and `git log -5 --oneline`. Preserve unrelated work. Check the implementation if a note conflicts with the current branch.
2. Use [README.md](README.md) for product behavior, provider details, permissions and limitations. See [INSTALL.md](INSTALL.md) for setup. Keep development decisions and handoffs in this file.
3. Before finishing a development task, update the affected sections here and add a short entry under **Handoff log**. Include the update in the same change as the implementation. Correct outdated guidance instead of retaining conflicting instructions.

## What Brim can and cannot do

Use this table to answer capability questions and triage missing features. It describes the current implementation. A limitation here can change when the user requests new behavior.

| Area | What Brim does today | Dependencies and limits |
| --- | --- | --- |
| AI usage | Shows remaining quota, reset times and threshold alerts for Claude, Grok Bot, Gemini Neon and Codex. | Uses existing provider logins. Readings are periodic and may be cached. Brim does not run chats, change provider limits or calculate bills. |
| Grok Details | Shows weekly balance and plan from the dashboard or Grok CLI. | Only the dashboard provides a breakdown by source. A missing breakdown alone does not mean sync failed. |
| Display | Offers menu bar pills, a top-of-screen panel and two Touch Bar layouts starting with Claude. Standard can hide its dots while keeping percentages and reset times. | The panel works without a notch. Touch Bar layouts require compatible hardware and working macOS APIs. Hiding the menu bar pills leaves quota refreshes running. |
| Battery | Shows charge, power source, Low Power Mode and an estimate to full when available. Opens Battery Health, Battery Settings and Activity Monitor. | The ring works with the macOS battery icon hidden. Brim provides its own menu. It cannot show Apple's inline list of high-energy apps or control charging. |
| Music and lyrics | Shows Now Playing, controls playback and displays synced lyrics. | Depends on the player reporting metadata and accepting controls. Lyrics require a matching LRCLIB result. With lyrics enabled, Brim sends song details to LRCLIB. |
| Tasks | Lists today’s and overdue Todoist tasks and Apple Reminders, adds items, marks them complete and displays due alerts. | Todoist requires a connected account and network access. Reminders needs macOS permission. Adding or completing changes the source list. Dismissing an alert leaves the item open. |
| Meetings | Shows timed Calendar events, sends reminders and opens recognized meeting links on Join. | Requires Calendar access. Alerts skip all-day, declined and over-limit meetings. Brim does not schedule meetings or automatically join calls. |
| Dictation | Transcribes Indonesian and English into the focused app. Optional on-device AI cleans up text and translates to English. | Requires macOS 26+, microphone, speech and Accessibility permissions. Whisper runs locally when installed. Apple Server mode can send audio to Apple. AI cleanup depends on the system model being available. |
| Screen sharing | Can hide tracked overlays and menu bar items when it detects sharing. | Detection and capture exclusions depend on macOS and the capture tool. Verify with the actual recorder before relying on them for sensitive content. |

### Before diagnosing a failure

1. **Identify the surface.** Check the selected display mode, feature setting and permissions. A hidden control and a stopped background service are different states.
2. **Check freshness and availability.** For quotas, compare the latest successful sync and reset time with the provider's reported window. Preserve the distinction between zero, stale and unavailable. For optional integrations, check the selected account, hardware or model.
3. **Choose a test that avoids unintended changes.** Use fixtures for task writes. For dictation, use a non-sensitive phrase in a scratch field and Escape to dismiss. A recognized trailing `kirim` or `send` can type the result and press Return. Do not use a live conversation as a test target.
4. **Record what changed.** When adding or removing a capability, update its row, the relevant test mapping and the handoff log. Describe proposed or unverified behavior separately from shipped features.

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
| Music and synchronized lyrics | `NowPlaying.swift`, `NowPlayingViews.swift`, `Lyrics.swift`, `support/nowplaying/` at repo root | lyrics, lyric-split, playback |
| Tasks and meetings | `Todoist.swift`, `TodoistViews.swift`, `Reminders.swift`, `CalendarWatch.swift`, `CalendarViews.swift` | todoist, reminders, meetings |
| Settings, alerts, screen sharing | `SettingsView.swift`, `BrimFeatures.swift`, `AlertIsland.swift`, `CaptureStealth.swift` | panel plus manual checks for the changed behavior |

## Decisions to preserve unless the design changes

### Usage and sync

- The UI shows **percent remaining**. Provider data can describe percent used or fraction remaining. Normalize once and keep reset timestamps in the user's local display format. Claude and Codex usually show five-hour limits first. Grok shows a weekly limit. Gemini Neon uses the available quota window.
- The automatic check runs every three minutes and normally skips readings under five minutes old. Expect roughly six minutes between successful readings. Use ⌘R on Usage for a forced refresh. Compare timestamps when debugging because rounded percentages can stay identical.
- Grok's desktop sign-in can leave the legacy Cursor login stale. When that login is missing or the dashboard returns 401 or 403, Brim tries `grok usage --json`. Check `grok whoami` for the CLI account. The CLI supplies weekly usage and reset time. Only the dashboard supplies a source breakdown. Never require that breakdown to show the Grok weekly row in Details.
- On a failed Grok refresh with data older than 30 minutes, the Touch Bar keeps the logo and shows a dash. Preserve missing, stale and zero as separate states. Provider APIs can change. Avoid printing tokens, full defaults dumps, or raw account responses.

### Touch Bar and motion

- `showIn` in the `id.septian.brim` defaults domain selects `menuBar`, `touchBar` or `touchBarSimple`. The physical Touch Bar stays dark in both macOS appearances. Keep light text and icons, including after an appearance change. Private Touch Bar APIs may change with macOS.
- Standard uses 8.5 pt percentage text, 7.5 pt reset text and optional horizontal dots. General → Usage chips → Touch Bar → Show dots saves `touchBarShowDots` (default on). Align percentage and reset text by their vertical centers in both Standard states. With dots off, center the labels without changing chip width or panel dots. Simple keeps the vertical gauges. Grok, Gemini and Codex use 14 pt icons in Standard and 15 pt in Simple. Claude uses its own aspect ratio. Keep the small gaps between agents. Claude is first in both layouts, with no leading spacer or Escape button.
- The panel uses 15 dots. Standard and the panel share `UsageDotMeter`. Consumption fades right to left in 160 ms. A refill after rollover or a return to 100% runs left to right in 250 ms. Reduce Motion uses a 100 ms crossfade. First readings, unchanged refreshes and the five-second Touch Bar tick should never replay the effect.
- The local date sits above the time, right-aligned immediately left of the battery, at 7 pt and 8 pt respectively. The existing five-second timer aligns to minute boundaries. Check midnight, long music titles and spacing on both display modes.
- Battery data comes from IOKit independently of the menu bar icon. The ring is green at 61–100%, amber at 21–60%, red at 0–20%. Active charging overrides the range with cyan. Only the lightning bolt pulses, over 1.4 seconds. Reduce Motion keeps it still. Connecting power and actively charging are distinct.
- Tapping the ring opens Brim's AppKit menu. Keep status labels readable and noninteractive. Activity Monitor provides access to per-app energy details. `zsh scripts/test-battery.sh --interactive` briefly opens and dismisses the menu using a live battery reading.

### Idle performance

- Use [Pock](https://pock.app/) as the Touch Bar interaction benchmark. See the [comparison and measurement procedure](docs/performance-comparison.md). Keep documented feature comparisons separate from measured performance.
- The activity scanner reads at most 1 MiB per chunk and carries partial lines across chunks. Keep incomplete final lines for the next scan. Run `zsh scripts/test-insights.sh` after scanner changes.
- Mount the refresh animation only during a visible sync. Hide the hosting view after collapse and show it before opening. Check reopening after Escape and switching tabs while loading.

- Compare release builds under the same conditions. Record panel visibility, playback, charging and Touch Bar mode. Sample Brim with `top -l 7 -s 2 -pid "$(pgrep -x Brim)" -stats pid,command,cpu,mem,power,idlew` and discard the first CPU sample. A short sample cannot establish battery life or long-term memory stability.
- While the Touch Bar is visible, poll controls every five seconds and check the date and reset labels once a minute. Cache each provider image separately. Invalidate on percentage, reset, formatted label, stale state or layout changes. Minimize stops polling and restore refreshes immediately.
- Pause hidden music and lyric timelines. Verify pause, resume, hover expansion and seeking. Keep screen-sharing detection active when automatic hiding is enabled.
- Reuse one EventKit query for today's meetings and the rolling alert window. Preserve both date ranges at midnight and across daylight saving changes. Keep the 30-second alert checks and event change notifications.
- An automatic refresh can skip activity insights fetched within the last minute. Manual refresh bypasses that check. Preserve provider freshness checks and rate-limit backoff.

### Voice and memory

- Double-press Globe to dictate. Start Whisper on demand while recording. Avoid launch-time model warm-up. Keep it available for two idle minutes after use, then release it. Disabling voice or switching away from Whisper stops it immediately. Startup cleanup checks for a matching orphan left by a forced quit.
- The idle test uses a temporary helper and accelerated timing. For an end-to-end check, use a non-sensitive phrase, dismiss the preview with Escape, and verify the helper exits after two idle minutes. A previous hardware test released roughly 636 MB. Actual memory use varies.
- Voice benchmarking can retain recordings and transcripts locally. Check `voiceBenchmark` and `voiceDebug` before microphone tests. Dry-run flags can log speech. Use synthetic data in tests and handoffs. Restore diagnostic flags after testing. Turning off benchmarking leaves prior files in place.

## Handoff log

Keep the newest entries first. Record durable decisions above and keep this log short. Use Git history for older implementation details. For each completed change, include the date, behavior and reason, verification, and any unresolved issue. Add a commit or PR reference when known. Never invent a hash for an uncommitted change.

| Date | Change and rationale | Verification and follow-up |
| --- | --- | --- |
| 2026-12-22 | Keep the current Touch Bar design. Restored Standard with dots off after the battery comparison. | Two 90-second runs averaged 2.91 W in menu bar mode and 3.15 W in Touch Bar mode across the whole Mac. Brightness reported 32 nits in both. The test could not isolate illumination cost or predict battery life. |
| 2026-12-21 | Removed the Touch Bar Escape button and spacer so Claude comes first in both layouts. Removed the associated Accessibility request. | Touch Bar order, rendering, battery and panel checks passed. Signed release installed with dots off. Physical appearance unverified. |
| 2026-12-21 | Centered reset labels relative to quota percentages to correct a one-pixel offset at 2×. | Touch Bar tests and offscreen checks passed with dots on and off. Signed release installed with dots off. Physical alignment unverified. |
| 2026-12-21 | Added a native Show dots switch for Standard so the labels can stand alone. Kept the existing default on and set this Mac to off. | Release build, touchbar, panel and battery passed. Verified local signature, relaunch and saved settings. Physical appearance unverified. |
| 2026-12-21 | Hid Escape and the track title in both Lab Touch Bar previews to simplify the strip. The native app retains the track title. | Seven widths, keyboard Escape, Now Playing, lint and build passed. New preview verified. Production unchanged. |
| 2026-12-21 | Matched the separate Lab demo’s Standard and Simple strips to AppKit fixtures. Kept 30 px height, compact providers, a flexible gap after Codex and simulated controls. | Seven browser widths, desktop and touch controls, lint and build passed. Verified the new hosted preview. Physical hardware parity is unverified. Production unchanged. |
| 2026-12-21 | Matched the Lab demo’s Usage panel to the supplied native screenshot. It opens at 400 × 246 on desktop with four grouped tabs, colored quota rows and expanded sample Details. | Checked Details and tabs at seven widths, lint and build passed. Verified a separate hosted preview. Production unchanged. |
| 2026-12-21 | Widened the separate Lab landing page from 640 to 960 px to give the demo more space. The player keeps its original dimensions. | Seven widths checked, lint and build passed. Wider preview verified on Lab. Production unchanged. |
| 2026-12-21 | Updated the separate `lotust/lab-astryx` Brim page for four providers, Touch Bar layouts, battery, meetings and voice privacy. The shared web demo now animates tab changes and supports seeking through three simulated tracks. | Local build and lint passed. Chrome checked seven widths and playback at four widths, including automatic advancement. Publication pending. |
| 2026-12-19 | Reduced hidden rendering, chip updates, calendar queries and scanner memory. Added the [Pock comparison](docs/performance-comparison.md). | Signed local release, 19 scripts passed. Closed panel averaged 0.84% CPU and 38–39 MB. CPU goal remains open. Pock was unavailable for runtime measurements. |
| 2026-12-19 | Added this shared guide, including capability limits and troubleshooting steps. Initial implementation baseline is `ba35a55`. | Documentation only. Checked the feature descriptions against source and README. Check the current branch for changes since this baseline. |
| 2026-12-19 | `ba35a55` stacked and right-aligned the clock to balance spacing beside the battery. | Midnight rollover and offscreen layout checked. |
| 2026-12-18 | `7c168fd` added quota transitions and charging motion. `3e5a8f4` and `7ef2ccd` added charge colors and battery menu behavior. | Timing, battery and appearance checks passed. A live quota transition on physical hardware was not independently observed. |
| 2026-12-17–18 | `df01f56`, `e4688d0`, `78aeb90`, `911b3cb` established dark-surface contrast, the battery ring, dotted Standard mode, Simple gauges and smaller text. | Rendering checks passed across Light and Dark Mode. |
| 2026-12-17 | `bea4cb8` made Grok Details independent of the breakdown. `00f9fd5` moved Whisper loading to first use. | Parser tests and real Indonesian dictation with idle shutdown verified. |
| 2026-12-16 | `2d9dfab`, `fb01446`, `c0b88a8` restored weekly Grok readings after a legacy login failed. | Verified automatic refresh by checking successive saved timestamps. |
