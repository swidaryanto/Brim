#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/quota-insights-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
cat "$project_dir/Sources/Brim/Insights.swift" > "$test_file"
cat >> "$test_file" <<'SWIFT'
func line(_ id: String, _ time: String, model: String = "claude-opus-5-5", cwd: String = "/Users/me/Work/app", tokens: Int = 100, type: String = "assistant") -> Data {
    let usage = ["input_tokens": tokens, "output_tokens": 0, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0]
    let object: [String: Any] = ["type": type, "timestamp": time, "cwd": cwd, "requestId": "r-" + id,
                                 "message": ["id": id, "model": model, "usage": usage, "content": [["type": "text", "text": "secret"]]]]
    return try! JSONSerialization.data(withJSONObject: object)
}
// Parsing keeps only model, project, time and tokens.
let parsed = parseLogLine(line("m1", "2026-11-18T05:00:00.123Z"))!
assert(parsed.entry.project == "app" && parsed.entry.tokens == 100 && parsed.key == "m1|r-m1")
assert(parseLogLine(line("m2", "2026-11-18T05:00:00Z", type: "user")) == nil)
assert(parseLogLine(line("m3", "2026-11-18T05:00:00Z", model: "<synthetic>")) == nil)
assert(parseLogLine(Data("not json".utf8)) == nil)
// An empty or missing cwd still counts, under Other. Cache tokens add in.
let noCwd = parseLogLine(line("m4", "2026-11-18T05:00:00Z", cwd: ""))!
assert(noCwd.entry.project == "Other" && noCwd.entry.tokens == 100, noCwd.entry.project)
let cacheLine: Data = {
    let usage: [String: Any] = ["input_tokens": 1, "output_tokens": 2, "cache_creation_input_tokens": 3, "cache_read_input_tokens": 4]
    let object: [String: Any] = ["type": "assistant", "timestamp": "2026-11-18T05:00:00Z", "cwd": "/Users/me/Work/app",
                                 "message": ["id": "m5", "model": "claude-opus-5-5", "usage": usage]]
    return try! JSONSerialization.data(withJSONObject: object)
}()
let cached = parseLogLine(cacheLine)!
assert(cached.entry.tokens == 10 && cached.key == "m5|", "\(cached.entry.tokens) \(cached.key)")
print("Passed: assistant lines only, synthetic skipped, project from cwd")

assert(modelDisplayName("claude-opus-5-5") == "Opus 5.5")
assert(modelDisplayName("claude-sonnet-4-5-20250929") == "Sonnet 4.5")
assert(modelDisplayName("claude-haiku-5-5") == "Haiku 5.5")
assert(modelDisplayName("claude-opus-4-1-20250805") == "Opus 4.1")
// Version-first ids from older Claude Code logs. The family is not the first token.
assert(modelDisplayName("claude-3-5-sonnet-20241022") == "Sonnet 3.5")
assert(modelDisplayName("claude-3-7-sonnet-20250219") == "Sonnet 3.7")
assert(modelDisplayName("claude-3-opus-20240229") == "Opus 3")
assert(modelDisplayName("claude-3-5-haiku-20241022") == "Haiku 3.5")
assert(modelDisplayName("claude-2.1") == "2.1")
assert(modelDisplayName("claude") == "claude")
print("Passed: model names")

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
let now = parseClaudeLogDate("2026-11-18T05:00:00Z")!   // 12:00 in Jakarta
func entry(_ time: String, _ tokens: Double, model: String = "claude-opus-5-5", project: String = "app") -> LogEntry {
    LogEntry(time: parseClaudeLogDate(time)!, model: model, project: project, tokens: tokens)
}
let stats = summarize([
    entry("2026-11-18T01:00:00Z", 500),                       // today
    entry("2026-11-17T20:00:00Z", 300),                       // 03:00 Nov 18 Jakarta: today, not UTC Nov 17
    entry("2026-11-16T05:00:00Z", 200, model: "claude-sonnet-5-5", project: "web"),
    entry("2026-11-14T05:00:00Z", 50),                        // gap on Nov 15 ends the streak
    entry("2026-10-01T05:00:00Z", 999)                        // outside 28 days
], now: now, calendar: calendar)
assert(stats.days.count == 28 && stats.days.last!.date == "2026-11-18", "\(stats.days.last!.date)")
assert(stats.today == 800, "\(stats.today)")
assert(stats.streak == 1, "streak \(stats.streak)")
assert(stats.week == 1050)
assert(stats.models.map(\.name) == ["Opus 5.5", "Sonnet 5.5"] && stats.models[0].tokens == 850)
assert(stats.projects.map(\.name) == ["app", "web"])
let quietToday = summarize([entry("2026-11-17T05:00:00Z", 10), entry("2026-11-16T05:00:00Z", 10)], now: now, calendar: calendar)
assert(quietToday.streak == 2 && quietToday.today == 0, "a streak survives a quiet morning")
assert(summarize([], now: now, calendar: calendar).isEmpty)
print("Passed: local days, today, 7-day totals, streak gaps, model and project ranking")

let en = Locale(identifier: "en_US")
assert(compactCount(1_500_000_000, locale: en) == "1.5B" && compactCount(28_837_526, locale: en) == "28.8M")
assert(compactCount(nil) == "—")
assert(compactCount(0, locale: en) == "0" && compactCount(999, locale: en) == "999")
assert(compactCount(999.4, locale: en) == "999" && compactCount(999.5, locale: en) == "1K", compactCount(999.5, locale: en))
assert(compactCount(1_000, locale: en) == "1K" && compactCount(1_500, locale: en) == "1.5K")
assert(compactCount(999_949, locale: en) == "999.9K", compactCount(999_949, locale: en))
assert(compactCount(999_950, locale: en) == "1M", compactCount(999_950, locale: en))
assert(compactCount(999_999, locale: en) == "1M" && compactCount(1_000_000, locale: en) == "1M")
assert(compactCount(999_950_000, locale: en) == "1B", compactCount(999_950_000, locale: en))
assert(compactCount(999_949_999_999, locale: en) == "999.9B", compactCount(999_949_999_999, locale: en))
assert(compactCount(999_950_000_000, locale: en) == "1T", compactCount(999_950_000_000, locale: en))
assert(compactCount(1_000_000_000_000, locale: en) == "1T" && compactCount(1_500_000_000_000, locale: en) == "1.5T")
assert(compactCount(-1_500, locale: en) == "-1.5K", compactCount(-1_500, locale: en))
print("Passed: compact counts")

let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }
let file = folder.appendingPathComponent("fixture.jsonl")
let scanner = LogScanner(root: folder)
let stamp = ISO8601DateFormatter().string(from: Date())
var fixture = Data(repeating: 32, count: 1024 * 1024 - 8)
fixture.append(line("first", stamp))
fixture.append(10)
fixture.append(line("second", stamp))
try fixture.write(to: file)
let first = await scanner.scan()
assert(first.week == 100)
fixture.append(10)
fixture.append(line("third", stamp))
fixture.append(10)
try fixture.write(to: file)
let second = await scanner.scan()
let unchanged = await scanner.scan()
assert(second.week == 300 && unchanged.week == 300)
print("Passed: chunk boundaries, incomplete lines, appended data and repeat scans")
SWIFT
swift "$test_file"
