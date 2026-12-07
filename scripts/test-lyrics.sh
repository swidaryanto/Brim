#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-lyrics-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
print 'enum Lyrics {' >> "$test_file"
# Title cleanup is pure Foundation. Parsing and fetching stay in Lyrics.swift.
awk '
  /^    static func clean\(_ title: String\)/ {p=1}
  /^    static func parse\(/ {exit}
  p {print}
' "$project_dir/Sources/Brim/Lyrics.swift" >> "$test_file"
print '}' >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(Lyrics.clean("Hindia - Evaluasi (Official Music Video)") == "Evaluasi")
assert(Lyrics.clean("Hindia - Evaluasi (Live)") == "Evaluasi")
assert(Lyrics.clean("Hindia - Evaluasi [HD]") == "Evaluasi")
assert(Lyrics.clean("Hindia - Evaluasi (4K Remaster)") == "Evaluasi")
assert(Lyrics.clean("Hindia - Evaluasi (Official Audio)") == "Evaluasi")
assert(Lyrics.clean("Hindia - Evaluasi (Lyrics)") == "Evaluasi")
assert(Lyrics.clean("Hindia - Evaluasi (Unofficial)") == "Evaluasi")
assert(Lyrics.clean("Hindia - Evaluasi (Live) [Official Video]") == "Evaluasi")
assert(Lyrics.clean("Evaluasi | Topic") == "Evaluasi")
// "live" and "4k" are substrings of real title words. Those parentheticals stay.
assert(Lyrics.clean("Artist - Oliver (Liverpool Session)") == "Oliver (Liverpool Session)", Lyrics.clean("Artist - Oliver (Liverpool Session)"))
assert(Lyrics.clean("Artist - Gold (24k)") == "Gold (24k)", Lyrics.clean("Artist - Gold (24k)"))
assert(Lyrics.clean("Track (384kbps)") == "Track (384kbps)", Lyrics.clean("Track (384kbps)"))
assert(Lyrics.clean("Song (Oliver Remix)") == "Song (Oliver Remix)", Lyrics.clean("Song (Oliver Remix)"))
assert(Lyrics.cleanArtist("Hindia - Topic", title: "ignored") == "Hindia")
assert(Lyrics.cleanArtist("ColdplayVEVO", title: "ignored") == "Coldplay")
assert(Lyrics.cleanArtist("", title: "Hindia - Evaluasi (Official Video)") == "Hindia")
print("Passed: lyric titles drop video markers without eating the song name")
SWIFT
swift "$test_file"
