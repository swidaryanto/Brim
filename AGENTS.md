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
| Recovery | The installed app starts a session-only launchd helper to reopen Brim after a signal or nonzero exit. | Normal Quit stays closed. Force Quit can restart Brim. Up to three attempts per five minutes. Requires an active monitor. |
| AI usage | Shows remaining quota, reset times and threshold alerts for Claude, Grok Bot, Gemini Neon and Codex. | Uses existing provider logins. Readings are periodic and may be cached. Brim does not run chats, change provider limits or calculate bills. |
| Grok Details | Shows weekly balance and plan from the dashboard or Grok CLI. | Only the dashboard provides a breakdown by source. A missing breakdown alone does not mean sync failed. |
| Display | Offers menu bar pills, a top-of-screen panel and two Touch Bar layouts starting with Claude. Standard can hide its dots while keeping percentages and reset times. | The panel works without a notch. Touch Bar layouts require compatible hardware and working macOS APIs. Hiding the menu bar pills leaves quota refreshes running. |
| Battery | Shows charge, power source, Low Power Mode and an estimate to full when available. Opens Battery Health, Battery Settings and Activity Monitor. | The ring works with the macOS battery icon hidden. Brim provides its own menu. It cannot show Apple's inline list of high-energy apps or control charging. |
| Music and lyrics | Shows Now Playing, controls playback and displays synced lyrics. | Depends on the player reporting metadata and accepting controls. Lyrics require a matching LRCLIB result. With lyrics enabled, Brim sends song details to LRCLIB. |
| Tasks | Lists today’s and overdue Todoist tasks and Apple Reminders, adds items, marks them complete and displays due alerts. | Todoist requires a connected account and network access. Reminders needs macOS permission. Adding or completing changes the source list. Dismissing an alert leaves the item open. |
| Meetings | Shows timed Calendar events, sends reminders and opens recognized meeting links on Join. | Requires Calendar access. Alerts skip all-day, declined and events longer than the 2, 4 or 8 hour limit. An event that lasts exactly that long is kept. Brim does not schedule meetings or automatically join calls. |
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
| App lifecycle, provider fetches, cache, quota panel, menu bar | `main.swift`, `Insights.swift` | parser, quota, reset, windows, codex, gemini, insights, panel, pipe |
| Crash recovery | `Recovery.swift`, `support/recovery/main.swift` and `scripts/install.sh` at repo root | recovery, manual unexpected exit and Quit |
| Touch Bar, shared dot animation, battery menu | `TouchBar.swift`, `SettingsView.swift`, `main.swift`, `UsageDots.swift`, `Power.swift`, `BatteryMenu.swift` | touchbar, battery, panel |
| Voice shortcut, recording, cleanup, offline transcription | `VoiceIsland.swift`, `Voice.swift`, `Whisper.swift`, `WhisperServer.swift`, `VoiceDebug.swift`, `OfficeNetwork.swift` | voice, send, whisper, whisper-idle |
| Music and synchronized lyrics | `NowPlaying.swift`, `NowPlayingViews.swift`, `Lyrics.swift`, `support/nowplaying/` at repo root | lyrics, lyric-split, playback |
| Tasks and meetings | `Todoist.swift`, `TodoistViews.swift`, `Reminders.swift`, `CalendarWatch.swift`, `CalendarViews.swift` | todoist, reminders, meetings |
| Settings, alerts, screen sharing | `SettingsView.swift`, `BrimFeatures.swift`, `AlertIsland.swift`, `CaptureStealth.swift` | panel plus manual checks for the changed behavior |
| App icon | `support/AppIcon.png`, `support/AppIcon-Dark.png`, `support/AppIcon-Light.png`, `support/AppIcon.icns`, `support/Assets.xcassets/AppIcon.appiconset/` | visual check of the full-bleed masters and generated sizes |

## Decisions to preserve unless the design changes

### Usage and sync

- The UI shows **percent remaining**. Provider data can describe percent used or fraction remaining. Normalize once and keep reset timestamps in the user's local display format. Claude and Codex usually show five-hour limits first. Grok shows a weekly limit. Gemini Neon uses the available quota window.
- The automatic check runs every three minutes and normally skips readings under five minutes old. Expect roughly six minutes between successful readings. Use ⌘R on Usage for a forced refresh. Compare timestamps when debugging because rounded percentages can stay identical.
- Grok's desktop sign-in can leave the legacy Cursor login stale. When that login is missing or the dashboard returns 401 or 403, Brim tries `grok usage --json`. Check `grok whoami` for the CLI account. The CLI supplies weekly usage and reset time. Only the dashboard supplies a source breakdown. Never require that breakdown to show the Grok weekly row in Details.
- On a failed Grok refresh with data older than 30 minutes, the Touch Bar keeps the logo and shows a dash. Preserve missing, stale and zero as separate states. Provider APIs can change. Avoid printing tokens, full defaults dumps, or raw account responses.

### Touch Bar and motion

- `showIn` in the `id.septian.brim` defaults domain selects `menuBar`, `touchBar` or `touchBarSimple`. The physical Touch Bar stays dark in both macOS appearances. Keep light text and icons, including after an appearance change. Private Touch Bar APIs may change with macOS.
- Standard uses 8.5 pt percentage text, 7.5 pt reset text and optional horizontal dots. General → Usage chips → Touch Bar → Show dots saves `touchBarShowDots` (default on). Align percentage and reset text by their vertical centers in both Standard states. With dots off, center the labels without changing chip width or panel dots. Simple keeps the vertical gauges. Fresh `100%` (non-stale) agents collapse to a muted logo-only chip (`CALayer` at `opacity: 0.78`, min 20 pt wide) in both Standard and Simple modes using cached `@2x` frame-by-frame sprite animations (`IdleSprite` + discrete `CAKeyframeAnimation` on `contents`, staggered per provider): Claude looks/blinks/waves/scuttles (8 frames, `2.0 s`), Grok turns its sphere/eyes and blinks (8 frames, `2.2 s`), Gemini Neon performs a pre-launch ignition rumble with exhaust plume and lift-off (12 frames, `2.2 s`), and Codex ramps up like a spinning wheel using real multi-sample rotational motion blur (slow → petals fuse into concentric blurred rings → coast down, 36 frames, `1.6 s`, exact 900° symmetry). Idle chips skip reset label updates on minute ticks and expand back without replaying dot animations when usage drops. Sprite playback stops when hidden, minimized, or when Reduce Motion is enabled. Grok, Gemini and Codex use 14 pt icons in Standard and 15 pt in Simple. Claude uses its own aspect ratio. Keep the small gaps between agents. Claude is first in both layouts, with no leading spacer or Escape button.
- The panel shows a 6 pt animated ordered-dither (Bayer 4×4) bar (`UsageDitherLine`) with no `5h`/`Wk` pill next to the provider name. The shimmer pauses when the panel is closed or Reduce Motion is enabled. Touch Bar Standard keeps `UsageDotMeter` dots: consumption fades right to left in 160 ms, a refill after rollover or a return to 100% runs left to right in 250 ms, and Reduce Motion uses a 100 ms crossfade. First readings, unchanged refreshes and the five-second Touch Bar tick should never replay the effect.
- The local date sits above the time, right-aligned immediately left of the battery, at 7 pt and 8 pt respectively. The existing five-second timer aligns to minute boundaries. Check midnight, long music titles and spacing on both display modes.
- Battery data comes from IOKit independently of the menu bar icon. The ring is green at 61–100%, amber at 21–60%, red at 0–20%. Active charging overrides the range with cyan. Only the lightning bolt pulses, over 1.4 seconds. Reduce Motion keeps it still. Connecting power and actively charging are distinct.
- Tapping the ring opens Brim's AppKit menu. Keep status labels readable and noninteractive. Activity Monitor provides access to per-app energy details. `zsh scripts/test-battery.sh --interactive` briefly opens and dismisses the menu using a live battery reading.

### Crash recovery

- Keep recovery independent of Open at login. The installer unloads `gui/$UID/id.septian.brim.recovery` before replacing Brim. The signed helper blocks on a single kernel exit notification for the current PID. Check `~/Library/Logs/Brim/recovery.log` for UTC events and `recovery-attempts.json` for the rolling limit. Launch failures before registration and hangs are outside its scope.

### Idle performance

- Use [Pock](https://pock.app/) as the Touch Bar interaction benchmark. See the [comparison and measurement procedure](docs/performance-comparison.md). Keep documented feature comparisons separate from measured performance.
- The activity scanner reads at most 1 MiB per chunk and carries partial lines across chunks. Keep incomplete final lines for the next scan. Darwin wraps each chunk in an autorelease pool; Linux Foundation has no pool, so the same read runs without one. Run `zsh scripts/test-insights.sh` after scanner changes.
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
### Copywriting and layout

- Let prose and lede copy use the container's natural measure (`text-wrap: pretty` rather than narrow `max-width` + `text-wrap: balance`) so sentences don't break into cramped, scattered lines with empty trailing space.

### App icon

- Keep the macOS app icon full-bleed. `support/AppIcon-Dark.png` is the default 1024×1024 master, `support/AppIcon.png` stays identical to it, and `support/AppIcon-Light.png` is the light variant. Do not bake a squircle mask or transparent outer padding; macOS 26 already applies the outer icon shape.
- `support/Assets.xcassets/AppIcon.appiconset/Contents.json` maps both the default and dark slots to the `*_dark.png` files. Keep the unused `*_light.png` filenames in that folder. Downscale from the 1024 masters with Lanczos. `support/AppIcon.icns` is built from the dark master and must contain opaque PNG chunks for 16, 32, 64, 128, 256, 512 and 1024 px. `scripts/install.sh` copies that `.icns` into the app bundle. `scripts/build-icon-assets.sh` can compile `Assets.car` on macOS with Xcode.

## Handoff log

Keep the newest entries first. Record durable decisions above and keep this log short. Use Git history for older implementation details. For each completed change, include the date, behavior and reason, verification, and any unresolved issue. Add a commit or PR reference when known. Never invent a hash for an uncommitted change.

| Date | Change and rationale | Verification and follow-up |
| --- | --- | --- |
| 2027-01-02 | Replaced the idle `100%` Touch Bar 3D Y-axis transform (which looked flat on the Touch Bar compositor) with cached `@2x` frame-by-frame sprite animations (`IdleSprite` + discrete `CAKeyframeAnimation` on `contents`, `opacity: 0.78`, min 20 pt wide): Claude mascot idle loop (8 frames, `2.0 s`), Grok sphere/eye turn + blink (8 frames, `2.2 s`), Gemini Neon pre-launch ignition rumble/plume/lift-off (12 frames, `2.2 s`), and Codex NFS-style wheel spin-up with true multi-sample rotational motion blur (36 frames, `1.6 s`, exact 900° symmetry). | Verified with `test-touchbar.sh`, `codex-strip.png` visual check, animated GIF HTML preview, and release install via `scripts/install.sh`. Physical Touch Bar check and commit/push pending. |
| 2027-01-01 | `b246829` sized Now Playing elapsed/remaining timer labels with `timeLabelWidth(for:signed:)` plus `.lineLimit(1)` / `.fixedSize` so 3–4 digit minute values like `103:12` never wrap onto two lines. Added `BrimFeatures.showCompactMusic` (`compactMusicIsland`, default on) and a **Show music & video island** toggle in Settings → General → Appearance so users can hide the compact dynamic island while keeping the Music tab. | Verified with `test-time.sh`, `test-playback.sh`, `test-panel.sh`, `swift build -c release`, signed local install via `scripts/install.sh`, and push to `origin/main`. |
| 2026-12-31 | `b246829` added `UsageTouchBar.ensurePresented()` and called it on wake, session become active, screen unlock, and `.brimFocusRequest` (when `showInTouchBar && !minimized`) so `TouchBarServer` session resets no longer leave the Touch Bar hidden. | Verified with `test-touchbar.sh`, `test-panel.sh`, signed local install via `scripts/install.sh`, and push to `origin/main`. Physical wake/unlock recovery still unverified on hardware. |
| 2026-12-30 | `6f7d149` collapsed the expanded compact Now Playing hover player after 5 seconds when playback is paused (`!player.playing`), even if the cursor stays over the island or stops sending `.mouseMoved` events. Prevents a paused Chrome tab from staying stuck open. | Verified with `test-playback.sh`, `test-panel.sh`, `swift build -c release`, signed local install via `scripts/install.sh`, and push to `origin/main`. |
| 2026-12-28 | Added session-only launchd recovery, local diagnostics and a three-attempt limit to prevent restart loops. | Parser and recovery fixtures passed. Signed install recovered from SIGTERM in under one second, stayed closed for 11 seconds after Quit and reopened with its monitor. |
| 2026-12-28 | Brim exited on SIGPIPE at 00:26:20 WIB. Ignore SIGPIPE at startup and handle failed music and Keychain helper writes. | Original music write reproduced exit 141 with a closed pipe. Release build and pipe, playback, time and todoist tests passed. Verified signed local install and relaunch. The actual writer remains unknown. |
| 2026-12-27 | Meetings ignored events that lasted exactly the 2, 4 or 8 hour limit. Settings say to ignore events longer than that, so an exact match is now kept. | `scripts/test-meetings.sh` covers the exact limit, one second over, and a zero or negative duration. AppKit scripts and a macOS release build still need a Mac. |
| 2026-12-25 | The Claude log scanner used Darwin-only `autoreleasepool`, so `scripts/test-insights.sh` failed to compile on Linux. Each 1 MiB chunk still uses a pool on macOS; Linux runs the same read without one. | `scripts/test-insights.sh` plus the other Linux Foundation scripts. AppKit scripts and a macOS release build still need a Mac. |
| 2026-12-25 | Updated `lotust/lab-astryx` for `lab.widaryanto.com/brim/`: slim 6 px animated Bayer 4×4 dither line (`DitherLine`, no `5h`/`Wk` pills), 640 px page width, stacked two-row Touch Bar preview (dots off, centered labels, transparent over wallpaper, frosted `Standard`/`Simple` toggle), and copy/wrapping fixes (`MIT license`, curly apostrophes, consistent CTA casing, `text-wrap: pretty`, natural lede measure). | `oxlint` 0 warnings/errors, `vite build` passed, deployed via `npm run push` and verified live (`brim-CkA2jFE4.js`, `BrimDemo-DsquVYPA.js`). Local `lotust` git commit still pending. |
| 2026-12-24 | `f254ca7` replaced the Usage panel's 15 dots with a slim 6 pt animated Bayer 4×4 ordered-dither line (`UsageDitherLine`) and removed the `5h`/`Wk` pills next to provider names to give the meter more width. Pauses animation when collapsed or Reduce Motion is on. Kept `UsageDotMeter` intact for Touch Bar Standard. | Verified with `test-touchbar.sh`, `test-panel.sh`, `test-windows.sh`, release build, signed local install and push to `origin/main`. |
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
| 2026-12-24 | Replaced the padded squircle app icon with approved full-bleed dark and light artwork so macOS 26 does not wrap a second outer mask around the old icon. | Masters, asset-catalog sizes and `.icns` PNG chunks are opaque and match the expected dimensions. Sixteen Foundation test scripts passed on Linux. AppKit/IOKit scripts, `Assets.car` compilation and the Finder/Dock icon still need macOS. |
| 2026-12-23 | Added `scripts/test-quota.sh` for Claude dates, Grok CLI usage and 429 backoff. Those checks lived only in `scripts/test-parser.sh`, which needs AppKit and cannot run on Linux. | `scripts/test-quota.sh` covers fractional dates, CLI fallbacks and backoff. |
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
