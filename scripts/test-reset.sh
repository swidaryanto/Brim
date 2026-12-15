#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-reset-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Reset phrases are pure Foundation. The usage rows that show them need SwiftUI.
awk '
  /^struct QuotaWindow / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^func resetPhrase/ {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^func compactReset/ {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let calendar = Calendar.current
let now = calendar.date(byAdding: .hour, value: 15, to: calendar.startOfDay(for: Date()))!
func window(used: Int = 40, reset: Date?) -> QuotaWindow {
    QuotaWindow(seconds: 18000, used: used, reset: reset)
}
func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
func weekday(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated)) }
func monthDay(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }

assert(compactReset(window(used: 0, reset: nil), now: now) == "Full")
assert(compactReset(window(used: 1, reset: nil), now: now) == "—")
assert(resetPhrase(window(reset: nil), now: now) == "Reset not reported")
print("Passed: a missing reset is Full only at 100% left")

let earlier = calendar.date(byAdding: .hour, value: 1, to: calendar.startOfDay(for: now))!
assert(calendar.isDate(earlier, inSameDayAs: now))
assert(compactReset(window(used: 0, reset: earlier), now: now) == clock(earlier), "a full window with a reset still shows the time")
assert(resetPhrase(window(reset: earlier), now: now) == "Resets \(clock(earlier))")
print("Passed: a reset today is only the time, even when the quota is full")

let soon = now.addingTimeInterval(5 * 86400)
assert(compactReset(window(reset: soon), now: now) == "\(weekday(soon)) \(clock(soon))")
assert(resetPhrase(window(reset: soon), now: now) == "Resets \(weekday(soon)) \(clock(soon))")
let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
assert(compactReset(window(reset: yesterday), now: now) == "\(weekday(yesterday)) \(clock(yesterday))")
assert(resetPhrase(window(reset: yesterday), now: now) == "Resets \(weekday(yesterday)) \(clock(yesterday))")
let almost = now.addingTimeInterval(6 * 86400 - 1)
assert(compactReset(window(reset: almost), now: now) == "\(weekday(almost)) \(clock(almost))")
print("Passed: inside six days, including a past reset, the label keeps the weekday and time")

let six = now.addingTimeInterval(6 * 86400)
assert(compactReset(window(reset: six), now: now) == monthDay(six), compactReset(window(reset: six), now: now))
assert(resetPhrase(window(reset: six), now: now) == "Resets \(monthDay(six)) \(clock(six))")
let far = now.addingTimeInterval(20 * 86400)
assert(compactReset(window(reset: far), now: now) == monthDay(far))
assert(resetPhrase(window(reset: far), now: now) == "Resets \(monthDay(far)) \(clock(far))")
print("Passed: at six days the row drops the time, and the longer phrase keeps the date and time")
SWIFT
swift "$test_file"
