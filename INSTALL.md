# Install Brim

These instructions apply when the user asks an agent to install this app on their Mac.

1. Check that the host is macOS 14 or newer (`sw_vers -productVersion`). Check `xcode-select -p` and `xcrun --find swift`. If Apple Command Line Tools are missing, start `xcode-select --install` and ask the user to complete Apple's installer, then continue. Never accept a license on their behalf.
2. Clone `https://github.com/swidaryanto/Brim.git` into an unused local directory. If a checkout already exists, verify its origin and preserve uncommitted changes. Do not reset or overwrite existing work; use a fresh directory if needed.
3. Read `scripts/install.sh`, then run `zsh scripts/test-parser.sh` and `./scripts/install.sh` from the checkout. The installer picks a working macOS SDK, builds before stopping the existing app, signs the local build, chooses a writable Applications folder, and launches it. If the older ClaudeQuota app is installed, it quits and removes it; Brim carries over its saved settings. It does not require sudo or change security settings.
4. Verify `pgrep -x Brim` returns a running process and the installed bundle passes `codesign --verify --deep --strict <installed-app-path>`. If UI access is available, open the menu-bar panel and check that it shows usage. Otherwise report process verification separately from visual verification.
5. Tell the user where the app was installed. If it reports a missing or expired session, ask them to open Claude Code or Grok Bot and sign in. Do not read, print, copy, modify, or upload the `Claude Code-credentials` or `cursor-access-token` Keychain items or `~/.claude/.credentials.json` as part of installation. The running app reads the logins itself.

Do not change the user's subscriptions, buy usage, or disable Gatekeeper. The app turns on "Open at login" on its first launch; the user can turn it off from the gear button in the panel. Do not grant Accessibility access on the user's behalf; Brim asks for it only when the Touch Bar esc key is first used.

## Update

In a clean checkout with the correct origin, run `git pull --ff-only`, then rerun `./scripts/install.sh`. Preserve local changes or use a new checkout instead. The installer replaces only Brim's application bundle (and removes an older ClaudeQuota bundle).

## If it appears not to launch

Brim lives in the macOS menu bar (or the Touch Bar, if chosen in Settings) and has no Dock icon. The panel opens on launch; opening the app again from Applications brings it back. Look for pills with a logo and a number at the top of the screen.

If the panel never appears, check `pgrep -x Brim`. A missing process means launch failed; inspect the Brim crash report in Console before diagnosing the cause. Report the macOS version, Mac architecture, and relevant crash error, without credentials or session files.

If the panel says Claude limits how often usage can be checked, wait for the time it shows. Using Claude Code also refreshes the numbers, because Brim reads Claude Code's own saved copy.
