#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-whisper-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
print 'enum Whisper {' >> "$test_file"
# Sentence casing is pure Foundation. The recognizer needs AVFoundation.
awk '
  /^    static func clean\(_ raw: String\)/ {p=1}
  /^    static let wavSettings/ {exit}
  p {print}
' "$project_dir/Sources/Brim/Whisper.swift" >> "$test_file"
print '}' >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(Whisper.sentenceCase("HELLO WORLD") == "Hello world")
assert(Whisper.sentenceCase("CHECK THE API") == "Check the API", Whisper.sentenceCase("CHECK THE API"))
assert(Whisper.sentenceCase("OK THANKS") == "OK thanks", Whisper.sentenceCase("OK THANKS"))
assert(Whisper.sentenceCase("THE PR IS READY") == "The PR is ready", Whisper.sentenceCase("THE PR IS READY"))
assert(Whisper.sentenceCase("USE AI") == "Use AI", Whisper.sentenceCase("USE AI"))
assert(Whisper.sentenceCase("OPEN THE HUD") == "Open the HUD")
assert(Whisper.sentenceCase("I AM HERE") == "I am here", Whisper.sentenceCase("I AM HERE"))
assert(Whisper.sentenceCase("A BIG DAY") == "A big day")
assert(Whisper.sentenceCase("TES ke tiga") == "Tes ke tiga")
assert(Whisper.sentenceCase("YES") == "Yes")
assert(Whisper.sentenceCase("OK") == "OK")
assert(Whisper.sentenceCase("API.") == "API.")
assert(Whisper.sentenceCase("check the API") == "check the API")
assert(Whisper.sentenceCase("HELLO, WORLD") == "Hello, world")
assert(Whisper.clean("[BLANK_AUDIO]\nCHECK THE API") == "Check the API")
assert(Whisper.clean("(music)") == nil)
assert(Whisper.looksLatin("kata ketiga"))
assert(Whisper.looksLatin("don't"))
assert(Whisper.looksLatin("OK, API."))
assert(!Whisper.looksLatin("こんにちは"))
print("Passed: shouted Whisper text keeps API, OK, PR and the other acronyms")
SWIFT
swift "$test_file"
