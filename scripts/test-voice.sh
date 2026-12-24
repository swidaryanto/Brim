#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-voice-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Instant cleanup is pure Foundation. Listening needs Speech and AppKit.
awk '
  /^enum QuickCleaner/ {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/Voice.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(QuickCleaner.clean("hello world") == "Hello world")
assert(QuickCleaner.clean("um hello um") == "Hello")
assert(QuickCleaner.clean("hello hello world") == "Hello world")
assert(QuickCleaner.clean("the the the file") == "The file")
assert(QuickCleaner.clean("whisper flow") == "Wispr Flow")
assert(QuickCleaner.clean("open mac os") == "Open macOS", QuickCleaner.clean("open mac os"))
assert(QuickCleaner.clean("mac os settings") == "macOS settings", QuickCleaner.clean("mac os settings"))
assert(QuickCleaner.clean("MAC OS") == "macOS", QuickCleaner.clean("MAC OS"))
assert(QuickCleaner.clean("ios 18 ships") == "iOS 18 ships", QuickCleaner.clean("ios 18 ships"))
assert(QuickCleaner.clean("IOS") == "iOS", QuickCleaner.clean("IOS"))
assert(QuickCleaner.clean("iphone battery") == "iPhone battery", QuickCleaner.clean("iphone battery"))
assert(QuickCleaner.clean("ipad notes") == "iPad notes", QuickCleaner.clean("ipad notes"))
assert(QuickCleaner.clean("my dream") == "My dream")
assert(QuickCleaner.clean("open dream") == "Open Brim", QuickCleaner.clean("open dream"))
assert(QuickCleaner.clean("eh") == "")
assert(QuickCleaner.clean("hello , world") == "Hello, world")
assert(QuickCleaner.clean("check the bios") == "Check the bios", QuickCleaner.clean("check the bios"))
print("Passed: dictated macOS, iOS and iPhone keep their spelling")

assert(QuickCleaner.clean("anu open todoist") == "Open Todoist", QuickCleaner.clean("anu open todoist"))
assert(QuickCleaner.clean("hmm to do ist") == "Todoist", QuickCleaner.clean("hmm to do ist"))
assert(QuickCleaner.clean("open fig ma") == "Open Figma", QuickCleaner.clean("open fig ma"))
assert(QuickCleaner.clean("cloud code") == "Claude Code", QuickCleaner.clean("cloud code"))
assert(QuickCleaner.clean("mac book") == "MacBook", QuickCleaner.clean("mac book"))
assert(QuickCleaner.clean("dari mac") == "Dari Mac", QuickCleaner.clean("dari mac"))
assert(QuickCleaner.clean("whisper flow") == "Wispr Flow")
// The recognizer can already hear the product name. Capitalizing only the
// first word used to leave "Wispr flow".
assert(QuickCleaner.clean("wispr flow") == "Wispr Flow", QuickCleaner.clean("wispr flow"))
assert(QuickCleaner.clean("open wispr flow") == "Open Wispr Flow", QuickCleaner.clean("open wispr flow"))
print("Passed: dictated product names and Indonesian fillers are cleaned")
SWIFT
swift "$test_file"
