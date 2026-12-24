#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-lyrics-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
print 'enum Lyrics {' >> "$test_file"
# Title cleanup, LRC timestamps and the line index are pure Foundation.
# Fetching stays in Lyrics.swift.
awk '
  /^    static func clean\(_ title: String\)/ {p=1}
  /^    static func parse\(/ {exit}
  p {print}
' "$project_dir/Sources/Brim/Lyrics.swift" >> "$test_file"
print '}' >> "$test_file"
print 'struct LyricBook {' >> "$test_file"
print '    struct Line: Equatable { let time: Double; let text: String }' >> "$test_file"
print '    var lines: [Line] = []' >> "$test_file"
awk '
  /^    func index\(at elapsed: Double\)/ {p=1}
  p {print}
  p && /^    }$/ {exit}
' "$project_dir/Sources/Brim/Lyrics.swift" >> "$test_file"
awk '
  /^    static func parse\(/ {p=1}
  p {print}
  /^    static func plainLines/ {r=1}
  r && /^    }$/ {exit}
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
assert(Lyrics.cleanArtist("Hindia – Topic", title: "ignored") == "Hindia", Lyrics.cleanArtist("Hindia – Topic", title: "ignored"))
assert(Lyrics.cleanArtist("Hindia — Topic", title: "ignored") == "Hindia", Lyrics.cleanArtist("Hindia — Topic", title: "ignored"))
assert(Lyrics.cleanArtist("ColdplayVEVO", title: "ignored") == "Coldplay")
assert(Lyrics.cleanArtist("", title: "Hindia - Evaluasi (Official Video)") == "Hindia")
// An en dash or em dash is the same artist/title split as " - ".
assert(Lyrics.clean("Hindia – Evaluasi (Official Video)") == "Evaluasi", Lyrics.clean("Hindia – Evaluasi (Official Video)"))
assert(Lyrics.clean("Hindia — Evaluasi") == "Evaluasi", Lyrics.clean("Hindia — Evaluasi"))
assert(Lyrics.clean("Song-Live") == "Song-Live", "a hyphen inside the song name stays")
assert(Lyrics.cleanArtist("", title: "Hindia – Evaluasi (Official Video)") == "Hindia")
assert(Lyrics.cleanArtist("", title: "Hindia — Evaluasi") == "Hindia")
assert(Lyrics.clean("Artist - ") == "Artist -", Lyrics.clean("Artist - "))
assert(Lyrics.clean("Artist – ") == "Artist –", Lyrics.clean("Artist – "))
print("Passed: lyric titles drop video markers without eating the song name")

let line = LyricBook.parse("[01:23.45] line")
assert(line.count == 1 && abs(line[0].time - 83.45) < 0.001 && line[0].text == "line", "\(line)")
let shared = LyricBook.parse("[00:12.50][00:01.00] chorus")
assert(shared.count == 2 && abs(shared[0].time - 1) < 0.001 && abs(shared[1].time - 12.5) < 0.001)
assert(shared[0].text == "chorus" && shared[1].text == "chorus")
let pauses = LyricBook.parse("[00:03.00]   \n[00:10.00][00:11.00]")
assert(pauses.count == 3 && pauses.allSatisfy { $0.text.isEmpty }, "\(pauses)")
let mixed = LyricBook.parse("not a lyric\n[00:20.00] later\n[00:05.00] earlier\n")
assert(mixed.count == 2 && mixed[0].text == "earlier" && abs(mixed[0].time - 5) < 0.001)
assert(mixed[1].text == "later" && abs(mixed[1].time - 20) < 0.001)
assert(LyricBook.parse("no stamps here").isEmpty)
assert(LyricBook.parse("[1:02.5] half").count == 1 && abs(LyricBook.parse("[1:02.5] half")[0].time - 62.5) < 0.001)
// Some LRC files stamp hours as well. Those lines used to be dropped.
let hour = LyricBook.parse("[01:02:03.00] late")
assert(hour.count == 1 && abs(hour[0].time - 3723) < 0.001 && hour[0].text == "late", "\(hour)")
let hourBare = LyricBook.parse("[1:02:03] later")
assert(hourBare.count == 1 && abs(hourBare[0].time - 3723) < 0.001, "\(hourBare)")
assert(LyricBook.plainLines("  a \n\n b  \n") == ["a", "b"])
assert(LyricBook.plainLines("\n  \n").isEmpty)
print("Passed: LRC stamps sort, share a line, and keep empty lines as pauses")

var book = LyricBook()
assert(book.index(at: 5) == nil)
book.lines = LyricBook.parse("[00:00.00] open\n[00:05.00] mid\n[00:10.00] end")
assert(book.index(at: 0) == 0)
assert(book.index(at: 4.8) == 0, "\(book.index(at: 4.8) as Any)")
assert(book.index(at: 4.9) == 1)
assert(book.index(at: 10) == 2)
assert(book.index(at: 30) == 2)
var early = LyricBook()
early.lines = [LyricBook.Line(time: 1, text: "later")]
assert(early.index(at: 0) == nil)
early.lines = [LyricBook.Line(time: 0.1, text: "soon")]
assert(early.index(at: 0) == 0)
print("Passed: the sung line is the latest one at most 0.15s ahead")
SWIFT
swift "$test_file"
