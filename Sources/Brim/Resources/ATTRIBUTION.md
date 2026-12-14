# Asset attribution

The Claude and Grok Bot marks are drawn in code. The Antigravity and Codex marks are not: `antigravity-mono.svg`, `antigravity-color.svg` and `codex-mono.png` in this folder are copied into the app with the other resources (`Package.swift` copies `Resources`; `scripts/install.sh` installs that bundle). If those files are missing, the panel and Touch Bar fall back to marks drawn in code.

- The Claude Code pixel mascot (`ClaudeMascot` in `main.swift`, `claudeMascotImage` in `TouchBar.swift`).
- The Grok Bot marks (`GrokMark` in `main.swift`, `grokMarkImage` and `grokAppIconImage` in `TouchBar.swift`).
- The Antigravity logo (`antigravityImage` in `TouchBar.swift`, shown by `NeonMark` in `main.swift` and on the Touch Bar). The fallback sparkle is `neonMarkImage` in `TouchBar.swift`.
- The Codex / OpenAI logo (`codex-mono.png`, loaded by `codexMarkImage` in `TouchBar.swift` and shown by `CodexMark` in `main.swift`).

Claude, the Claude logo and its mascot are trademarks of Anthropic. Grok, Grok Bot and Cursor are trademarks of their owners. Gemini and Antigravity are trademarks of Google. Codex and ChatGPT are trademarks of OpenAI. Brim is an unofficial tool, not affiliated with Anthropic, xAI, Anysphere, Google or OpenAI.
