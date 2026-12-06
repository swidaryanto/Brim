#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-reminders-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Quick-add parsing is pure Foundation. The rest of Reminders.swift needs EventKit.
sed -n '/^func parseReminderInput/,/^}/p' "$project_dir/Sources/Brim/Reminders.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
let now = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 18, hour: 9, minute: 0))!
func parsed(_ text: String) -> (title: String, due: DateComponents) {
    parseReminderInput(text, now: now, calendar: calendar)
}
let bank = parsed("Call bank 14.30")
assert(bank.title == "Call bank" && bank.due.hour == 14 && bank.due.minute == 30 && bank.due.day == 18, "\(bank)")
let colon = parsed("Call bank 14:30")
assert(colon.title == "Call bank" && colon.due.hour == 14 && colon.due.minute == 30, "\(colon)")
let gym = parsed("Gym 1930")
assert(gym.title == "Gym" && gym.due.hour == 19 && gym.due.minute == 30 && gym.due.day == 18, "\(gym)")
let early = parsed("Wake 0830")
assert(early.title == "Wake" && early.due.hour == 8 && early.due.minute == 30, "\(early)")
let jam = parsed("Meeting jam 8.30")
assert(jam.title == "Meeting" && jam.due.hour == 8 && jam.due.minute == 30, "\(jam)")
let at = parsed("Standup at 9:05")
assert(at.title == "Standup" && at.due.hour == 9 && at.due.minute == 5, "\(at)")
let besok = parsed("Standup besok 09.15")
assert(besok.title == "Standup" && besok.due.hour == 9 && besok.due.minute == 15 && besok.due.day == 19, "\(besok)")
let tomorrow = parsed("Ship tomorrow at 16:00")
assert(tomorrow.title == "Ship" && tomorrow.due.hour == 16 && tomorrow.due.minute == 0 && tomorrow.due.day == 19, "\(tomorrow)")
let counted = parsed("Buy 100 at 14.30")
assert(counted.title == "Buy 100" && counted.due.hour == 14 && counted.due.minute == 30 && counted.due.day == 18, "\(counted)")
let laterCount = parsed("Call at 14.30 about 100")
assert(laterCount.title == "Call about 100" && laterCount.due.hour == 14 && laterCount.due.minute == 30, "\(laterCount)")
let jamCase = parsed("JAM 14.30 standup")
assert(jamCase.title == "standup" && jamCase.due.hour == 14 && jamCase.due.minute == 30, "\(jamCase)")
let buy = parsed("Buy 100")
assert(buy.title == "Buy 100" && buy.due.hour == nil && buy.due.day == 18, "\(buy)")
let pr = parsed("Review PR 123")
assert(pr.title == "Review PR 123" && pr.due.hour == nil, "\(pr)")
let room = parsed("Room 101")
assert(room.title == "Room 101" && room.due.hour == nil, "\(room)")
let shorthand = parsed("Wake 830")
assert(shorthand.title == "Wake 830" && shorthand.due.hour == nil, "three digits are not a time: \(shorthand)")
let only = parsed("14.30")
assert(only.title == "14.30" && only.due.hour == 14 && only.due.minute == 30, "\(only)")
let plain = parsed("Call bank")
assert(plain.title == "Call bank" && plain.due.hour == nil && plain.due.day == 18, "\(plain)")
print("Passed: reminder times keep counts and PR numbers in the title")
SWIFT
swift "$test_file"
