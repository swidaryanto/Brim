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

// A typed sentence often ends with punctuation. The time still counts, and
// the mark does not stay in the title.
let dotted = parsed("Call bank 14.30.")
assert(dotted.title == "Call bank" && dotted.due.hour == 14 && dotted.due.minute == 30 && dotted.due.day == 18, "\(dotted)")
let bang = parsed("Gym 1930!")
assert(bang.title == "Gym" && bang.due.hour == 19 && bang.due.minute == 30, "\(bang)")
let comma = parsed("Standup besok 09.15,")
assert(comma.title == "Standup" && comma.due.hour == 9 && comma.due.minute == 15 && comma.due.day == 19, "\(comma)")
let asked = parsed("Call bank at 14:30?")
assert(asked.title == "Call bank" && asked.due.hour == 14 && asked.due.minute == 30, "\(asked)")
let later = parsed("Call bank 14.30. Please confirm")
assert(later.title == "Call bank Please confirm" && later.due.hour == 14 && later.due.minute == 30, "\(later)")
let countedStop = parsed("Buy 100.")
assert(countedStop.title == "Buy 100." && countedStop.due.hour == nil, "a count with a period is still not a time: \(countedStop)")
let prStop = parsed("Review PR 123.")
assert(prStop.title == "Review PR 123." && prStop.due.hour == nil, "\(prStop)")
print("Passed: trailing punctuation after a reminder time is ignored")

// 12-hour times used to keep am/pm in the title and treat 9:30 pm as 09:30.
let evening = parsed("Standup 9:30 pm")
assert(evening.title == "Standup" && evening.due.hour == 21 && evening.due.minute == 30, "\(evening)")
let tight = parsed("Standup 9:30pm")
assert(tight.title == "Standup" && tight.due.hour == 21 && tight.due.minute == 30, "\(tight)")
let periods = parsed("Meeting at 9.30 p.m.")
assert(periods.title == "Meeting" && periods.due.hour == 21 && periods.due.minute == 30, "\(periods)")
let noon = parsed("Lunch 12:00 pm")
assert(noon.title == "Lunch" && noon.due.hour == 12 && noon.due.minute == 0, "\(noon)")
let midnight = parsed("Sleep 12:00 am")
assert(midnight.title == "Sleep" && midnight.due.hour == 0 && midnight.due.minute == 0, "\(midnight)")
let halfPastMidnight = parsed("Standup 12:30 am")
assert(halfPastMidnight.title == "Standup" && halfPastMidnight.due.hour == 0 && halfPastMidnight.due.minute == 30, "\(halfPastMidnight)")
let bare = parsed("Call 2pm")
assert(bare.title == "Call" && bare.due.hour == 14 && bare.due.minute == 0, "\(bare)")
let morning = parsed("Standup 9:30 am")
assert(morning.title == "Standup" && morning.due.hour == 9 && morning.due.minute == 30, "\(morning)")
let twentyFour = parsed("Call 14:30 pm")
assert(twentyFour.title == "Call" && twentyFour.due.hour == 14 && twentyFour.due.minute == 30, "\(twentyFour)")
let countedPm = parsed("Buy 100 pm")
assert(countedPm.title == "Buy 100 pm" && countedPm.due.hour == nil, "a count is still not a time: \(countedPm)")
print("Passed: reminder times honor am and pm")

// "pukul" is the Indonesian clock word. It used to stay in the title
// after the time was parsed.
let pukul = parsed("Call pukul 14.30")
assert(pukul.title == "Call" && pukul.due.hour == 14 && pukul.due.minute == 30, "\(pukul)")
let pukulCase = parsed("Standup PUKUL 09.15")
assert(pukulCase.title == "Standup" && pukulCase.due.hour == 9 && pukulCase.due.minute == 15, "\(pukulCase)")
let pukulBesok = parsed("Standup besok pukul 09.15")
assert(pukulBesok.title == "Standup" && pukulBesok.due.hour == 9 && pukulBesok.due.minute == 15 && pukulBesok.due.day == 19, "\(pukulBesok)")
print("Passed: pukul is dropped with the reminder time")

// "lusa" is the day after tomorrow. It used to stay in the title and
// keep the due date on today.
let lusa = parsed("Standup lusa 09.15")
assert(lusa.title == "Standup" && lusa.due.hour == 9 && lusa.due.minute == 15 && lusa.due.day == 20, "\(lusa)")
let lusaCase = parsed("Call LUSA at 16:00")
assert(lusaCase.title == "Call" && lusaCase.due.hour == 16 && lusaCase.due.day == 20, "\(lusaCase)")
print("Passed: lusa moves a reminder to the day after tomorrow")

// Date words used to apply only when a clock time was also typed.
let tonightless = parsed("Standup besok")
assert(tonightless.title == "Standup" && tonightless.due.hour == nil && tonightless.due.day == 19, "\(tonightless)")
let tomorrowOnly = parsed("Ship tomorrow")
assert(tomorrowOnly.title == "Ship" && tomorrowOnly.due.hour == nil && tomorrowOnly.due.day == 19, "\(tomorrowOnly)")
let lusaOnly = parsed("Call bank lusa")
assert(lusaOnly.title == "Call bank" && lusaOnly.due.hour == nil && lusaOnly.due.day == 20, "\(lusaOnly)")
print("Passed: tomorrow, besok and lusa move the day without a clock time")

// A bare hour used to stay in the title unless it had minutes or am/pm.
let jamHour = parsed("Meeting jam 8")
assert(jamHour.title == "Meeting" && jamHour.due.hour == 8 && jamHour.due.minute == 0, "\(jamHour)")
let pukulHour = parsed("Call pukul 9.")
assert(pukulHour.title == "Call" && pukulHour.due.hour == 9 && pukulHour.due.minute == 0, "\(pukulHour)")
let atHour = parsed("Standup at 14")
assert(atHour.title == "Standup" && atHour.due.hour == 14 && atHour.due.minute == 0, "\(atHour)")
let atNine = parsed("Look at 9 issues")
assert(atNine.title == "Look at 9 issues" && atNine.due.hour == nil, "a count after at is still not a time: \(atNine)")
let bareEight = parsed("Wake 8")
assert(bareEight.title == "Wake 8" && bareEight.due.hour == nil, "\(bareEight)")
let jamBesok = parsed("Standup besok jam 8")
assert(jamBesok.title == "Standup" && jamBesok.due.hour == 8 && jamBesok.due.day == 19, "\(jamBesok)")
print("Passed: jam, pukul and at read a trailing hour with no minutes")

// Midnight is a real clock time. 24:00 is not.
let midnightClock = parsed("Call 00.00")
assert(midnightClock.title == "Call" && midnightClock.due.hour == 0 && midnightClock.due.minute == 0, "\(midnightClock)")
let midnightDigits = parsed("Call 0000")
assert(midnightDigits.title == "Call" && midnightDigits.due.hour == 0 && midnightDigits.due.minute == 0, "\(midnightDigits)")
let lastMinute = parsed("Call 23.59")
assert(lastMinute.title == "Call" && lastMinute.due.hour == 23 && lastMinute.due.minute == 59, "\(lastMinute)")
let invalidHour = parsed("Call 24.00")
assert(invalidHour.title == "Call 24.00" && invalidHour.due.hour == nil, "\(invalidHour)")
let invalidDigits = parsed("Call 2400")
assert(invalidDigits.title == "Call 2400" && invalidDigits.due.hour == nil, "\(invalidDigits)")
print("Passed: midnight is a reminder time, and 24:00 stays in the title")
SWIFT
swift "$test_file"
