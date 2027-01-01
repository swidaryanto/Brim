#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-time-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Clock labels are pure Foundation. The player and voice island that show them need SwiftUI.
awk '
  /^func timeText/ {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/NowPlaying.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(timeText(0) == "0:00")
assert(timeText(0.9) == "0:00", "fractions of a second stay on the current second")
assert(timeText(5) == "0:05")
assert(timeText(5.9) == "0:05")
assert(timeText(59) == "0:59")
assert(timeText(59.99) == "0:59")
print("Passed: under a minute the label is 0:ss, and a partial second floors")

assert(timeText(60) == "1:00")
assert(timeText(65) == "1:05")
assert(timeText(125.4) == "2:05")
assert(timeText(599) == "9:59")
assert(timeText(600) == "10:00")
print("Passed: minutes and seconds keep a two-digit seconds field")

// The formatter never rolls minutes into hours. A 90-minute track stays 90:00.
assert(timeText(3599) == "59:59")
assert(timeText(3600) == "60:00")
assert(timeText(5400) == "90:00")
assert(timeText(103 * 60 + 12) == "103:12")
assert(timeText(1000 * 60) == "1000:00")
print("Passed: an hour or more keeps counting minutes")

let duration = 185.0
let elapsed = 12.2
assert(timeText(elapsed) == "0:12")
assert("-" + timeText(max(duration - elapsed, 0)) == "-2:52")
assert("-" + timeText(max(duration - duration, 0)) == "-0:00")
assert("-" + timeText(max(duration - 200, 0)) == "-0:00", "remaining time never goes negative")
print("Passed: remaining time is a minus label and clamps at zero")

assert(timeText(-0.1) == "0:00", timeText(-0.1))
assert(timeText(-1) == "0:00", timeText(-1))
assert(timeText(-61) == "0:00", timeText(-61))
print("Passed: a negative clock label stays 0:00")
SWIFT
swift "$test_file"
