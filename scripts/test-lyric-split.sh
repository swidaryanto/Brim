#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-lyric-split-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
print 'enum LyricLine {' >> "$test_file"
# The long-line split is pure Foundation. The pill that draws it needs SwiftUI.
awk '
  /^    static func split\(_ text: String\)/ {p=1}
  p {print}
  p && /^    }$/ {exit}
' "$project_dir/Sources/Brim/NowPlayingViews.swift" >> "$test_file"
print '}' >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(LyricLine.split("") == ("", ""))
assert(LyricLine.split("hello") == ("hello", ""))
// One word, even with extra spaces, is not a split. The original text stays.
assert(LyricLine.split("  spaced  ") == ("  spaced  ", ""))
assert(LyricLine.split("one two") == ("one", "two"))
assert(LyricLine.split("one two three four") == ("one two", "three four"))
assert(LyricLine.split("hello  world") == ("hello", "world"), "repeated spaces are not their own word")
assert(LyricLine.split("aa b ccc") == ("aa b", "ccc"))
assert(LyricLine.split("I want to hold your hand") == ("I want to", "hold your hand"))
assert(LyricLine.split("near the middle of this lyric line tonight") == ("near the middle of", "this lyric line tonight"))
// Equal distance either way keeps the earlier cut.
assert(LyricLine.split("a bb c") == ("a", "bb c"), LyricLine.split("a bb c").0 + " | " + LyricLine.split("a bb c").1)
print("Passed: a long lyric line splits at the space nearest the middle")
SWIFT
swift "$test_file"
