# Brim

**Your AI limits, music, tasks and voice, living in the notch.** A small native macOS app that started as a usage meter for Claude and Grok Bot and grew into a Dynamic Island for the Mac: a black notch panel that springs open, small live tabs at the top of the screen, and voice typing in Indonesian or English.

<p align="center"><img src="docs/screenshot.png" alt="Brim panel in island style: usage, music and tasks tabs, Claude 67% and Grok Bot 94% left" width="440"></p>

## What it does

**Usage**

<p align="center"><img src="docs/menubar.png" alt="Menu bar pills with the Claude mascot and Grok Bot mark" width="460"></p>

- **Menu bar pills:** one per service, shaped like the macOS microphone indicator, filling with the % left. They fade when the numbers are old.
- **Notch panel:** click a pill and a black panel springs out of the notch (or the top of the screen on Macs without one). It shows Claude's 5-hour % left, Grok Bot's weekly % left, Gemini Neon (Antigravity / T3) % left, and Codex's 5-hour % left with reset times. **Details** adds Claude's other limits, your Claude Code activity, Grok Bot's weekly balance and plan (plus a breakdown when available), and Codex's weekly / extra limits.
- **Usage dots** in the panel and standard Touch Bar fade from right to left as quota is spent. When a limit resets, the dots refill from left to right. Unchanged readings stay still. Reduce Motion uses a brief crossfade.
- **Alerts:** a notification at 80% and 95% used, once per reset period.
- **Claude countdown:** when a Claude limit is used up, a small tab counts down to the reset ("Claude back in 12m"), then pops "Claude is back".

**Music**

<p align="center"><img src="docs/lyrics.png" alt="Music pill with synced lyrics" width="264"></p>

- **Now Playing:** works with any app or browser tab that reports to macOS, including YouTube Music in Chrome. A small tab at the top shows the album art and a moving sound wave.
- **Hover to expand:** rest the pointer on the tab and it grows into a mini player with play/pause, skip and a progress bar you can drag.
- **Synced lyrics:** the tab shows the line being sung, sliding up as the song goes. It stretches to fit long lines and splits very long ones in two. Lyrics come from [LRCLIB](https://lrclib.net).

**Tasks**

<p align="center"><img src="docs/alert.png" alt="Reminder due: the island shows the task with Done and dismiss" width="386"></p>

- **Todoist and Reminders** in one list: today and overdue, tick to complete, and add new ones ("Call bank 14.30", "Standup besok 09.15", "Meeting jam 8"). Todoist's own date syntax works when adding to Todoist.
- **Due alerts:** when a task or reminder with a time is due, the notch grows into a card with **Done** and dismiss, then shrinks back.

**Voice typing**

<p align="center"><img src="docs/voice.png" alt="Voice typing island: Listening 0:07 with the words appearing live" width="440"></p>

- **Press 🌐 twice,** talk in Indonesian, English or a mix, then press 🌐 twice again, or end with **"kirim"** or **"send"** to type it and press Enter.
- Your words show live in the notch. Whisper loads when you start dictating and unloads after two idle minutes. Turning off voice typing or switching away from Whisper releases it immediately. [Whisper](https://github.com/ggml-org/whisper.cpp) writes the final text on your Mac. It gets Indonesian words right where Apple's engines don't ("ketiga", not "tiga"). See the [benchmark](https://lab.widaryanto.com/brim/voice-benchmark/).
- Fillers and repeated words are removed instantly. Optional on-device AI cleans up self-corrections and translates to English. Music pauses while you talk.
- It types into whatever text box has the cursor: T3, Slack, Google Chat, Notes, anything.

**System moments**

<p align="center"><img src="docs/charging.png" alt="Charging island showing 88%" width="380"></p>

- **Charging:** plug in and the island shows "Charging · 82% · full in 56m".
- **Low battery:** a warning at 20% and 10%.
- **Meetings:** shortly before a timed Calendar event (10 minutes by default; 5, 10 or 15 in Settings), the island shows the title, the start time in WIB, and a **Join** button when there is a video link. It can show again when the meeting starts. All-day, declined, and events that last the limit or longer (4 hours by default) are skipped.
- **Brightness and volume:** Touch Bar changes show as a small tab at the top of the screen instead of the big on-screen box.

**Touch Bar (optional)**
- Takes over the whole Touch Bar like [Pock](https://pock.app). From left to right you’ll see usage chips starting with Claude, a track title when available, local date above the time, the Mac’s battery percentage, play/pause, and volume and brightness meters you can slide. In Standard, turn off **Show dots** to center percentages and reset times beside the logos. The Usage panel keeps its dots. Simple mode pairs each logo with a vertical battery-style gauge. In both styles the ring left of Play is green above 60%, amber from 21% to 60%, and red at 20% or below. While charging, it turns cyan and shows a gently pulsing lightning bolt. The bolt stays still when Reduce Motion is enabled. Tap the ring to see charge, power source, estimated time to full when available, and Low Power Mode. The menu also opens Battery Settings, Battery Health, and Activity Monitor.

The rightmost chevron hands the Touch Bar back to the front app. A Brim button in the Control Strip brings Brim’s Touch Bar back.

**Looks**
- **Two styles:** **Notch** hangs from the top edge like the notch itself. **Island** is a floating pill that grows into a rounded card, like the iPhone's Dynamic Island. The style applies to everything: the panel, music, alerts, voice, and the brightness and volume tabs.

## Requirements

- macOS 14 or newer, and Apple Command Line Tools or Xcode. Tested on Apple Silicon.
- **Claude:** Claude Code signed in with a Claude subscription (Pro, Max, Team or Enterprise).
- **Grok Bot:** the Grok Bot app signed in. Either service works on its own.
- **Neon (Gemini):** Antigravity or T3 signed in with Google (Keychain item `gemini` / `antigravity`). Optional; hides when missing.
- **Codex:** OpenAI Codex CLI signed in with ChatGPT (`~/.codex/auth.json`). Optional; hides when missing.
- **Voice typing:** macOS 26 or newer. For Whisper, `cmake` (`brew install cmake`); the installer builds whisper.cpp and downloads its small model (about 470 MB) once. Without it, Brim uses Apple's speech recognition.
- **Touch Bar mode:** a MacBook Pro with a Touch Bar.

## Install

```sh
git clone https://github.com/swidaryanto/Brim.git
cd Brim
./scripts/install.sh
```

Builds locally, installs to `/Applications` (or `~/Applications`), and launches. No administrator password needed. Run the same script again to update. To have an AI agent do it, point it at [INSTALL.md](INSTALL.md).

The installer signs Brim with a local signing identity it creates in its own keychain (`brim-signing.keychain-db`), so macOS remembers the permissions you give Brim across updates.

## Settings

The gear button opens settings inside the panel, in tabs: **General**, **Island**, **Share**, **Voice** (on macOS 26 or newer), and **More**.

**General**

- **Open at login** (on after the first launch).
- **Usage alerts at 80% and 95%.**
- **Appearance:** Notch or Island.
- **Lyrics in music strip** (on).
- **Usage chips** on a compatible Mac offers Menu bar, Touch Bar and Simple. Select **Touch Bar** to change **Show dots** (on by default). Brim remembers this choice when you switch layouts.

**Island**

Each area can be turned off. All start on: **Usage pills in menu bar**, **Music**, **Tasks & due alerts**, **Battery, charging & Claude back**, **Calendar meeting alerts**, and **Volume & brightness tab**.

With calendar alerts on: **Remind before start** (5 min, 10 min or 15 min), **Show again when meeting starts** (on), **Ignore events longer than** (2 h, 4 h or 8 h), **Play sound** (on), and **Calendars**.

**Share** (all on)

- **Hide islands from screen capture** keeps Brim's windows out of screenshots and recordings.
- **Close islands while screen is shared** also hides the panel and the music strip while the display is shared or recorded.
- **Hide menu bar pills while shared.**

**Voice**

- **Voice typing (press 🌐 twice)**, with:
  - **Clean up & translate with AI** (off; slower than the instant cleanup).
  - **Office mode (Apple voice isolation)** (off): Off, On, or At office.
  - **Speech:** Whisper (most accurate, offline; shown once the model is installed), On Mac, or Server (online).

**More**

- **Open Claude usage**, **Open Grok Bot billing**, **Open Gemini / Antigravity**, **Open Codex usage**, **Disconnect Todoist** (when connected), **Quit Brim**.

To connect **Todoist**, open the **Tasks** tab, click **Open Todoist settings**, copy your API token there, and click **Paste token**. To show **Reminders**, click **Show Reminders** in the same tab.

### Permissions macOS asks for

| Permission | Asked when | Used for |
|---|---|---|
| Reminders | You click Show Reminders | Reading, completing and adding reminders |
| Calendar | Launch, while calendar meeting alerts are on | Timed meetings before they start, with a Join button for video links |
| Accessibility | You turn on voice typing | Seeing the 🌐 key and typing the text for you |
| Microphone | First voice recording | Hearing you |
| Speech Recognition | First voice recording | Apple's live words |
| Location | You save the office Wi-Fi | The office Wi-Fi name only, for Office mode. Never your position |
| Notifications | First launch | Usage alerts |

For voice typing, turn off Apple's own Dictation shortcut (System Settings → Keyboard → Dictation → Shortcut → Off) so 🌐🌐 isn't caught twice.

## What leaves your Mac

| What | Sent to | When |
|---|---|---|
| Your Claude Code login | `api.anthropic.com` (usage only) | When Claude Code's own saved numbers are over 5 minutes old |
| Your Cursor login | `api2.cursor.sh` (usage only) | Grok Bot weekly usage and breakdown |
| Grok CLI plan usage | Local `grok usage --json` command using the CLI’s signed-in account | Weekly usage when the Cursor login is missing or rejected |
| Your Antigravity Google login | `daily-cloudcode-pa.googleapis.com` (usage only) | Neon / Gemini quota, at most every 5 minutes |
| Your Codex CLI login | `chatgpt.com/backend-api/wham/usage` (usage only) | Codex usage, at most every 5 minutes |
| Your Todoist token | `api.todoist.com` | Only if you connect Todoist |
| Song title, artist and length | `lrclib.net` | Once per song, if lyrics are on |
| Your voice | Apple's servers | Only with **Speech: Apple server** |

Voice is processed on your Mac by default: Apple's on-device recognizer for live words and Whisper for the final text. Reminders stay on your Mac (and your own iCloud). Brim never stores, logs or sends the Claude or Cursor logins anywhere else. For Neon, Google access tokens expire about every hour; Brim refreshes them with Antigravity's OAuth client and updates only the access token in the existing Keychain item (the refresh token stays put). The Todoist token is kept in your login Keychain. No analytics.

## How it gets your usage

**Claude**

1. **Claude Code's local copy.** Claude Code saves its latest usage response in `~/.claude.json` (`cachedUsageUtilization`). Reading it needs no network request.
2. **Claude directly.** When that copy is over 5 minutes old, Brim calls `https://api.anthropic.com/api/oauth/usage` with your existing Claude Code login. The login is read from the Keychain item `Claude Code-credentials` through `/usr/bin/security`, or from `~/.claude/.credentials.json` when that item is missing. Only the `claudeAiOauth` part is used.

**Grok Bot**

Brim first checks the Cursor dashboard at `api2.cursor.sh` using the legacy `cursor-access-token` Keychain item. If the item is missing or the dashboard returns HTTP 401 or 403, Brim runs `grok usage --json`. The CLI reports the weekly percentage and reset time for its active account. Use `grok whoami` to check which account it uses. The breakdown by source is available only through the dashboard.

Brim checks every three minutes and skips automatic requests for readings less than five minutes old. Press ⌘R on the Usage tab to refresh immediately. If a refresh fails and the saved reading is over 30 minutes old, the Touch Bar shows a dash.

**Neon (Gemini)**

Neon uses the Antigravity Google login in Keychain service `gemini`, account `antigravity`. Brim reads it through `/usr/bin/security` and calls `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota` (with `User-Agent: antigravity`). When the access token is expired, Brim refreshes it at `oauth2.googleapis.com/token` and writes the new access token back to that Keychain item. T3's model slug is `gemini-4-neon`; the quota API currently reports it as `gemini-4-hydrogen-sonar`.

If the refresh token itself is revoked, Brim shows the last numbers faded and asks you to open Antigravity or T3 with Gemini again. Only the usage numbers are cached.

**Codex**

Codex uses the ChatGPT login saved by the Codex CLI in `~/.codex/auth.json` (or `$CODEX_HOME/auth.json`). Brim reads it directly and calls `https://chatgpt.com/backend-api/wham/usage` (with `ChatGPT-Account-Id` when present). The token is read-only — never refreshed, logged or stored — and only the plan name and rate-limit windows are cached.

## Limitations

Brim is an unofficial tool, not affiliated with Anthropic, xAI, Anysphere, Google, OpenAI, Todoist or LRCLIB. The usage endpoints are undocumented and may change or rate-limit. Brim shows plan usage percentages, not costs.

Some features use private macOS frameworks (DFRFoundation and DisplayServices for the Touch Bar; MediaRemote, through a small helper run by `/usr/bin/perl`, for Now Playing), as Pock and MTMR do. They work on current macOS but may break after an update.

Lyrics depend on LRCLIB having the song; without synced lyrics the music tab shows the art and title as before. Voice accuracy depends on the speech engine; the [benchmark](https://lab.widaryanto.com/brim/voice-benchmark/) shows what was measured.

## Development

```sh
swift build -c release   # with Command Line Tools on macOS 27, prefix SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
zsh scripts/test-parser.sh
zsh scripts/test-quota.sh      # Claude dates, Grok CLI usage, and 429 backoff
zsh scripts/test-gemini.sh     # Neon bucket choice and the 5-hour vs weekly window
zsh scripts/test-codex.sh      # Codex plan names, windows, clamping and extra limits
zsh scripts/test-windows.sh    # quota window labels, including "1 hour" and "1 minute"
zsh scripts/test-reset.sh      # reset phrases for today, this week, and a missing time
zsh scripts/test-panel.sh
zsh scripts/test-insights.sh
zsh scripts/test-reminders.sh  # quick-add times, pukul, jam, tomorrow, besok and lusa
zsh scripts/test-todoist.sh    # due dates, overdue, and sort order
zsh scripts/test-meetings.sh   # join links, host labels, and WIB start times
zsh scripts/test-voice.sh      # voice cleanup: fillers, repeats, product and OS names
zsh scripts/test-send.sh       # kirim / send ends dictation without typing the command
zsh scripts/test-whisper.sh    # Whisper sentence case keeps acronyms
zsh scripts/test-whisper-idle.sh
zsh scripts/test-lyrics.sh     # lyric titles drop YouTube markers
zsh scripts/test-lyric-split.sh
zsh scripts/test-time.sh       # music and voice clock labels
zsh scripts/test-touchbar.sh
zsh scripts/test-battery.sh
zsh scripts/build-whisper.sh   # whisper.cpp + model, also run by install.sh
```

Logs for tasks, alerts and voice (counts and times, never what you say or type) are in `~/Library/Logs/Brim/tasks.log`.

To uninstall: in the gear menu, turn off **Open at login**, then choose **Quit Brim**, and move `Brim.app` to the Trash. Optional leftovers: `~/Library/Application Support/Brim` (Whisper model), `~/Library/Caches/Brim`, and the `brim-signing.keychain-db` keychain.

## Credits

Forked from [Mini Token Bar](https://github.com/sanekovs/minitokenbar) by Alex (a Codex quota menu-bar app), [MIT License](LICENSE). Touch Bar approach inspired by [Pock](https://github.com/pock/pock). Speech by [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT). Lyrics from [LRCLIB](https://lrclib.net). Claude and Grok Bot marks are drawn in code; the Antigravity mark is the SVG in Resources. See [asset attribution](Sources/Brim/Resources/ATTRIBUTION.md).
