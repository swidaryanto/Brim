#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-windows-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Window labels are pure Foundation. Drawing the badge needs AppKit.
awk '
  /^struct QuotaWindow / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^func compactWindowTag/ {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
func window(_ seconds: Int, used: Int = 0) -> QuotaWindow {
    QuotaWindow(seconds: seconds, used: used, reset: nil)
}

let five = window(18000, used: 40)
assert(five.label == "5 hours" && five.shortLabel == "5h" && five.remaining == 60)
assert(compactWindowTag(five) == "5h")
let week = window(604800)
assert(week.label == "Weekly" && week.shortLabel == "wk")
assert(compactWindowTag(week) == "Wk", "the badge capitalizes Wk; shortLabel stays wk")
let day = window(86400)
assert(day.label == "Daily" && day.shortLabel == "day" && compactWindowTag(day) == "Daily")
print("Passed: 5-hour and weekly badges are short; a day keeps the full label")

let twoHours = window(7200)
assert(twoHours.label == "2 hours" && twoHours.shortLabel == "2 hours" && compactWindowTag(twoHours) == "2 hours")
let oneHour = window(3600)
assert(oneHour.label == "1 hour" && oneHour.shortLabel == "1 hour" && compactWindowTag(oneHour) == "1 hour")
let fiftyHours = window(180000)
assert(fiftyHours.label == "50 hours" && compactWindowTag(fiftyHours) == "50 hours", "50 hours is not a 5-hour window")
let almostHour = window(3599)
assert(almostHour.label == "59 minutes" && compactWindowTag(almostHour) == "59 minutes")
let twoMinutes = window(120)
assert(twoMinutes.label == "2 minutes" && compactWindowTag(twoMinutes) == "2 minutes")
let oneMinute = window(60)
assert(oneMinute.label == "1 minute" && compactWindowTag(oneMinute) == "1 minute")
let ninety = window(90)
assert(ninety.label == "1 minute" && compactWindowTag(ninety) == "1 minute")
let oneSecond = window(1)
assert(oneSecond.label == "0 minutes" && compactWindowTag(oneSecond) == "0 minutes")
let unknown = window(0)
assert(unknown.label == "Usage limit" && unknown.shortLabel == "Usage limit" && compactWindowTag(unknown) == "Usage limit")
let negative = window(-5)
assert(negative.label == "Usage limit" && compactWindowTag(negative) == "Usage limit")
print("Passed: other windows keep the full label, with singular hour and minute")
SWIFT
swift "$test_file"
