#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
test_file="$(mktemp /tmp/brim-playback.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import SwiftUI' > "$test_file"
sed -n '/^private struct PlaybackSchedule:/,/^}/p' Sources/Brim/NowPlayingViews.swift >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let start = Date(timeIntervalSinceReferenceDate: 100)
for interval in [0.25, 0.5, 15.0] {
    for running in [true, false, true] {
        let schedule = PlaybackSchedule(interval: interval, running: running)
        let dates = Array(schedule.entries(from: start, mode: .normal).prefix(3))
        let active = [start, start.addingTimeInterval(interval), start.addingTimeInterval(2 * interval)]
        assert(dates == (running ? active : [start]))
    }
}
print("Passed: playback schedules pause and resume at the original cadence")
SWIFT
swift "$test_file"
