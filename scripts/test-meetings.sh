#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-meetings-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
print 'enum CalendarWatch {' >> "$test_file"
# Join links and clock labels are pure Foundation. EventKit stays in CalendarWatch.swift.
awk '
  /^    static func urlInText/ {p=1}
  p {print}
  /^    static func minutesUntil/ {m=1}
  m && /^    }$/ {exit}
' "$project_dir/Sources/Brim/CalendarWatch.swift" >> "$test_file"
print '}' >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let notes = "Zoom https://zoom.us/j/123 then https://meet.google.com/abc-defg-hij"
assert(CalendarWatch.urlInText(notes, preferMeet: true)?.absoluteString == "https://meet.google.com/abc-defg-hij")
assert(CalendarWatch.urlInText(notes, preferMeet: false)?.absoluteString == "https://zoom.us/j/123")
assert(CalendarWatch.urlInText("See you there", preferMeet: true) == nil)
assert(CalendarWatch.urlInText("Dial in only", preferMeet: false) == nil)
let zoomOnly = "Join <https://zoom.us/j/999>"
assert(CalendarWatch.urlInText(zoomOnly, preferMeet: true)?.absoluteString == "https://zoom.us/j/999")
let quoted = "Link: \"https://teams.microsoft.com/l/meetup-join/1\""
assert(CalendarWatch.urlInText(quoted, preferMeet: true)?.host == "teams.microsoft.com")
// Notes often end a sentence or wrap the link. The Join button needs the bare URL.
assert(CalendarWatch.urlInText("Join https://zoom.us/j/123.", preferMeet: false)?.absoluteString == "https://zoom.us/j/123")
assert(CalendarWatch.urlInText("Join (https://meet.google.com/abc-defg-hij)", preferMeet: true)?.absoluteString == "https://meet.google.com/abc-defg-hij")
assert(CalendarWatch.urlInText("Link: https://zoom.us/j/999, then wait", preferMeet: false)?.absoluteString == "https://zoom.us/j/999")
assert(CalendarWatch.urlInText("See https://teams.microsoft.com/l/meetup-join/1!", preferMeet: true)?.absoluteString == "https://teams.microsoft.com/l/meetup-join/1")
assert(CalendarWatch.urlInText("Markdown [Join](https://meet.google.com/abc-defg-hij)", preferMeet: true)?.absoluteString == "https://meet.google.com/abc-defg-hij")
assert(CalendarWatch.urlInText("https://zoom.us/j/123?pwd=ab.cd", preferMeet: false)?.absoluteString == "https://zoom.us/j/123?pwd=ab.cd", "a period inside the query stays")
let wrappedMeet = "Zoom https://zoom.us/j/123. Meet (https://meet.google.com/abc-defg-hij)."
assert(CalendarWatch.urlInText(wrappedMeet, preferMeet: true)?.absoluteString == "https://meet.google.com/abc-defg-hij")
assert(CalendarWatch.urlInText(wrappedMeet, preferMeet: false)?.absoluteString == "https://zoom.us/j/123")
// Host names keep the casing from the note. Meet still wins over Zoom.
let mixedMeet = "Zoom https://zoom.us/j/123 then https://Meet.Google.com/abc-defg-hij"
assert(CalendarWatch.urlInText(mixedMeet, preferMeet: true)?.absoluteString == "https://Meet.Google.com/abc-defg-hij", CalendarWatch.urlInText(mixedMeet, preferMeet: true)?.absoluteString ?? "nil")
// Notes sometimes shout the scheme. The Join button still needs the URL.
assert(CalendarWatch.urlInText("Join HTTPS://zoom.us/j/123", preferMeet: false)?.absoluteString == "HTTPS://zoom.us/j/123")
assert(CalendarWatch.urlInText("HTTPS://MEET.GOOGLE.COM/abc-defg-hij", preferMeet: true)?.host?.localizedCaseInsensitiveContains("meet.google") == true)

assert(CalendarWatch.shortHost(URL(string: "https://www.zoom.us/j/1")) == "zoom.us")
assert(CalendarWatch.shortHost(URL(string: "https://meet.google.com/abc")) == "meet.google.com")
assert(CalendarWatch.shortHost(nil) == "Join link")

let utc = ISO8601DateFormatter().date(from: "2026-11-18T17:45:00Z")!
assert(CalendarWatch.wibTime(utc) == "00:45 WIB", CalendarWatch.wibTime(utc))
let morning = ISO8601DateFormatter().date(from: "2026-11-18T01:30:00Z")!
assert(CalendarWatch.wibTime(morning) == "08:30 WIB", CalendarWatch.wibTime(morning))

assert(CalendarWatch.minutesUntil(morning.addingTimeInterval(90), from: morning) == 2)
assert(CalendarWatch.minutesUntil(morning.addingTimeInterval(60), from: morning) == 1)
assert(CalendarWatch.minutesUntil(morning.addingTimeInterval(61), from: morning) == 2)
assert(CalendarWatch.minutesUntil(morning.addingTimeInterval(1), from: morning) == 1)
assert(CalendarWatch.minutesUntil(morning.addingTimeInterval(-180), from: morning) == 1)
print("Passed: join links prefer Meet, hosts drop www, times are WIB, and the countdown stays at least 1 minute")
SWIFT
swift "$test_file"
