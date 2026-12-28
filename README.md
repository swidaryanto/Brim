# Brim

**Your AI limits, music, tasks and voice, living in the notch.** A small native macOS app that started as a usage meter for Claude and Grok Bot and grew into a Dynamic Island for the Mac: a black notch panel that springs open, small live tabs at the top of the screen, and voice typing in Indonesian or English.

<p align="center"><img src="docs/screenshot.png" alt="Brim panel in island style: usage, music and tasks tabs, Claude 67% and Grok Bot 94% left" width="440"></p>

## What it does

**Usage.** Menu-bar pills show how much is left for each service. The notch panel shows Claude, Grok Bot, Gemini Neon, and Codex limits, with reset times and a details view. Alerts fire at 80% and 95% used. When a Claude limit runs out, a small tab counts down until it is back.

**Music.** Now Playing works with any app or browser tab that reports to macOS, including YouTube Music. Hover the tab for a mini player. Synced lyrics come from [LRCLIB](https://lrclib.net).

**Tasks.** Todoist and Reminders sit in one list: today and overdue, tick to complete, and add new ones. When a timed task is due, the notch grows into a card with Done and dismiss.

**Voice typing.** Press 🌐 twice, talk in Indonesian, English, or a mix, then press 🌐 twice again, or end with “kirim” or “send”. Whisper writes the final text on the Mac. A [benchmark](https://lab.widaryanto.com/brim/voice-benchmark/) covers Indonesian accuracy.

**System moments.** Charging, low battery, upcoming Calendar meetings, and Touch Bar brightness and volume show as small tabs instead of the big on-screen box.

**Looks.** Notch hangs from the top edge. Island is a floating pill that grows into a rounded card. The style applies to the panel, music, alerts, voice, and the brightness and volume tabs.

**Automatic recovery.** If Brim crashes or you force quit it, macOS can reopen it up to three times in five minutes. Choose **Quit Brim** to keep it closed. Recovery works independently of Open at Login and logs restart attempts locally in `~/Library/Logs/Brim/recovery.log`.

MIT licensed.

Live: [lab.widaryanto.com/brim](https://lab.widaryanto.com/brim/)
