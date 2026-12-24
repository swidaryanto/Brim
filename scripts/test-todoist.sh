#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-todoist-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Due-date parsing and ordering are pure Foundation. The Todoist client needs the network.
sed -n '/^struct TodoTask/,/^}/p' "$project_dir/Sources/Brim/Todoist.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(TodoTask.parseDue(nil) == nil && TodoTask.parseDue("") == nil)
assert(TodoTask.parseDue("not-a-date") == nil && TodoTask.parseDue("2026-13-40") == nil)

let allDay = TodoTask.parseDue("2026-11-20")!
assert(allDay.1 == false, "a date with no clock is all day")
var local = Calendar(identifier: .gregorian)
local.timeZone = .current
let allDayParts = local.dateComponents([.year, .month, .day, .hour, .minute], from: allDay.0)
assert(allDayParts.year == 2026 && allDayParts.month == 11 && allDayParts.day == 20 && allDayParts.hour == 0 && allDayParts.minute == 0, "\(allDayParts)")

let clock = TodoTask.parseDue("2026-11-20T10:00:00")!
assert(clock.1 == true)
let clockParts = local.dateComponents([.hour, .minute], from: clock.0)
assert(clockParts.hour == 10 && clockParts.minute == 0, "local clock time: \(clockParts)")

let utcExpected = ISO8601DateFormatter().date(from: "2026-11-20T03:00:00Z")!
let utc = TodoTask.parseDue("2026-11-20T03:00:00.000000Z")!
assert(utc.1 == true && utc.0 == utcExpected, "fractional UTC seconds are trimmed")
assert(TodoTask.parseDue("2026-11-20T03:00:00Z")!.0 == utcExpected)

// A numeric offset is not applied; the clock time is read as local.
let offset = TodoTask.parseDue("2026-11-20T10:00:00+07:00")!
assert(offset.1 == true)
let offsetParts = local.dateComponents([.hour, .minute], from: offset.0)
assert(offsetParts.hour == 10 && offsetParts.minute == 0, "\(offsetParts)")

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
let now = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 20, hour: 9))!
func task(_ id: String, _ due: Date?, time: Bool, priority: Int = 1) -> TodoTask {
    TodoTask(id: id, content: id, priority: priority, due: due, hasTime: time, recurring: false)
}
let yesterday = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 19))!
let today = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 20))!
let sooner = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 20, hour: 8))!
let later = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 20, hour: 15))!
assert(task("yday", yesterday, time: false).overdue(now: now, calendar: calendar))
assert(!task("today", today, time: false).overdue(now: now, calendar: calendar), "all-day today is not overdue")
assert(task("sooner", sooner, time: true).overdue(now: now, calendar: calendar))
assert(!task("later", later, time: true).overdue(now: now, calendar: calendar))
assert(!task("none", nil, time: false).overdue(now: now, calendar: calendar))

let order = TodoTask.sorted([
    task("later", later, time: true, priority: 4),
    task("soon", sooner, time: true, priority: 1),
    task("yday", yesterday, time: false, priority: 1),
    task("today-urgent", today, time: false, priority: 4),
    task("today", today, time: false, priority: 2),
], now: now, calendar: calendar)
assert(order.map(\.id) == ["yday", "soon", "today-urgent", "today", "later"], "\(order.map(\.id))")
print("Passed: Todoist due dates, overdue, and sort order")

assert(TodoTask.parse(["content": "Buy"]) == nil)
assert(TodoTask.parse(["id": "1"]) == nil)
let inbox = TodoTask.parse(["id": "1", "content": "Buy milk"])!
assert(inbox.priority == 1 && inbox.due == nil && inbox.hasTime == false && inbox.recurring == false)
let timed = TodoTask.parse(["id": "2", "content": "Call", "priority": 4, "due": ["date": "2026-11-20T10:00:00", "is_recurring": true]])!
assert(timed.priority == 4 && timed.hasTime && timed.recurring)
let allDayTask = TodoTask.parse(["id": "3", "content": "Ship", "due": ["date": "2026-11-20"]])!
assert(allDayTask.hasTime == false && allDayTask.due != nil)
assert(TodoTask.parseDue("2024-02-29") != nil && TodoTask.parseDue("2026-02-29") == nil)
print("Passed: Todoist JSON keeps default priority, recurrence and leap days")
SWIFT
swift "$test_file"
