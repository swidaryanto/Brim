#!/bin/zsh
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]] || (( ${$(sw_vers -productVersion)%%.*} < 14 )); then
  print -u2 'Brim requires macOS 14 or newer.'
  exit 1
fi
if ! xcrun --find swift >/dev/null 2>&1; then
  print -u2 'Install Apple Command Line Tools with xcode-select --install, then run this script again.'
  exit 1
fi

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$project_dir/Brim.app"
install_root="/Applications"
if [[ ! -w "$install_root" ]]; then
  install_root="$HOME/Applications"
  mkdir -p "$install_root"
fi
# Keep updates at their existing per-user location when present.
if [[ -d "$HOME/Applications/Brim.app" && ! -d /Applications/Brim.app ]]; then
  install_root="$HOME/Applications"
fi
installed_app="$install_root/Brim.app"

cd "$project_dir"
# Command Line Tools ship a macOS 27 SDK whose SwiftUI @State macro plugin is
# missing. Build against the macOS 26 SDK when it is installed alongside.
clt_sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == /Library/Developer/CommandLineTools && -d "$clt_sdk" ]]; then
  export SDKROOT="$clt_sdk"
fi
swift build -c release
binary_dir="$(swift build -c release --show-bin-path)"
mkdir -p "$app_dir/Contents/MacOS"
cp "$binary_dir/Brim" "$app_dir/Contents/MacOS/Brim"
cp "$project_dir/support/Info.plist" "$app_dir/Contents/Info.plist"
mkdir -p "$app_dir/Contents/Resources"
cp "$project_dir/support/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
if [[ -f "$project_dir/support/Assets.car" ]]; then
  cp "$project_dir/support/Assets.car" "$app_dir/Contents/Resources/Assets.car"
  /usr/libexec/PlistBuddy -c 'Delete :CFBundleIconName' "$app_dir/Contents/Info.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c 'Add :CFBundleIconName string AppIcon' "$app_dir/Contents/Info.plist"
fi
ditto "$binary_dir/Brim_Brim.bundle" "$app_dir/Contents/Resources/Brim_Brim.bundle"
# Now Playing helper: a small library run through /usr/bin/perl, which macOS
# still lets read song details (see support/nowplaying/NowPlayingHelper.m).
clang -dynamiclib -fobjc-arc -O2 -framework Foundation -isysroot "${SDKROOT:-$(xcrun --show-sdk-path)}" \
  "$project_dir/support/nowplaying/NowPlayingHelper.m" -o "$app_dir/Contents/Resources/libBrimNowPlaying.dylib"
cp "$project_dir/support/nowplaying/nowplaying.pl" "$app_dir/Contents/Resources/nowplaying.pl"
# Whisper speech recognition for voice typing (optional; Brim falls back to
# Apple speech without it). See scripts/build-whisper.sh.
zsh "$project_dir/scripts/build-whisper.sh" || print -u2 'whisper: build skipped; voice typing will use Apple speech.'
if [[ -x "$HOME/Library/Caches/Brim/whisper-cli" ]]; then
  cp "$HOME/Library/Caches/Brim/whisper-cli" "$app_dir/Contents/Resources/whisper-cli"
fi
if [[ -x "$HOME/Library/Caches/Brim/whisper-server" ]]; then
  cp "$HOME/Library/Caches/Brim/whisper-server" "$app_dir/Contents/Resources/whisper-server"
fi
source "$project_dir/scripts/signing.sh"
mkdir -p "$app_dir/Contents/Helpers"
helper="$app_dir/Contents/Helpers/BrimRecovery"
swiftc -O -target "$(uname -m)-apple-macosx14.0" support/recovery/main.swift -o "$helper"
codesign --force "${brim_sign_args[@]}" "$helper"
codesign --force "${brim_sign_args[@]}" "$app_dir" \
  || { print -u2 'Local signing failed; signing ad hoc.'; codesign --force --sign - "$app_dir"; }
codesign --verify --deep --strict "$app_dir"
# Replace the app only after the new build is ready.
launchctl bootout "gui/$UID/id.septian.brim.recovery" 2>/dev/null || true
pkill -x Brim 2>/dev/null || true
ditto "$app_dir" "$installed_app"
open "$installed_app"
sleep 3
if ! pgrep -x Brim >/dev/null; then
  print -u2 "Installed, but Brim exited during launch: $installed_app"
  print -u2 'Check Console → Crash Reports for Brim. Do not share your Claude Code login.'
  exit 1
fi
print "Installed and running: $installed_app"
print 'The usage panel opens at launch. Afterwards, click the usage pills in the macOS menu bar (or the Touch Bar).'
print 'Opening Brim from Applications shows the panel again; it has no Dock icon.'
