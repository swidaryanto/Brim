#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-quota-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Dates, Grok CLI usage and 429 backoff are pure Foundation. The menu bar
# parser suite also draws AppKit pills, so those checks cannot run on Linux.
awk '
  /^struct QuotaWindow / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^func parseClaudeDate/ {p=1}
  p {print}
  /^func claudePlanName/ {n=1}
  n && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^struct GrokUsage / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^func nextBackoff/ {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(parseClaudeDate(nil) == nil && parseClaudeDate("") == nil && parseClaudeDate("tomorrow") == nil)
let fractional = parseClaudeDate("2026-11-18T08:19:59.514142+00:00")!
assert(abs(fractional.timeIntervalSince1970 - ISO8601DateFormatter().date(from: "2026-11-18T08:19:59Z")!.timeIntervalSince1970 - 0.514) < 0.01, "\(fractional)")
assert(parseClaudeDate("2026-11-18T08:19:59Z") == ISO8601DateFormatter().date(from: "2026-11-18T08:19:59Z"))
assert(parseClaudeDate("2026-11-18T15:19:59+07:00") == ISO8601DateFormatter().date(from: "2026-11-18T08:19:59Z"))
print("Passed: Claude reset dates keep fractional seconds and offsets")

assert(claudePlanName(nil) == "Claude" && claudePlanName("") == "Claude")
assert(claudePlanName("MAX") == "Max" && claudePlanName("pro") == "Pro")
assert(claudePlanName("unknown-plan") == "Unknown-Plan")
print("Passed: Claude plan names")

let cliReport = #"{"status":"ok","period":"weekly","plan":"Premium","usedPercent":44.095,"resetsAt":"2026-12-17T04:53:07Z"}"#
let cliStatus = GrokUsage.weeklyStatus(fromCLI: Data(cliReport.utf8))!
let cliUsage = GrokUsage.parse(try! JSONSerialization.jsonObject(with: cliStatus) as! [String: Any])!
assert(cliUsage.window.remaining == 56 && cliUsage.window.reset != nil && cliUsage.plan == "Premium")
assert(GrokUsage.weeklyStatus(fromCLI: Data(cliReport.replacingOccurrences(of: "weekly", with: "daily").utf8)) == nil)
assert(GrokUsage.weeklyStatus(fromCLI: Data(cliReport.replacingOccurrences(of: "44.095", with: "-1").utf8)) == nil)
let noPlan = GrokUsage.weeklyStatus(fromCLI: Data(#"{"status":"ok","period":"weekly","usedPercent":10,"resetsAt":"2026-12-17T04:53:07Z"}"#.utf8))!
assert((try! JSONSerialization.jsonObject(with: noPlan) as! [String: Any])["cursorPlanName"] as? String == "Grok Bot")
assert(GrokUsage.parse(["usagePercent": 10, "grokPlanLabel": "", "cursorPlanName": ""])!.plan == "Grok Bot")
assert(GrokUsage.parse(["usagePercent": -8])!.window.used == 0)
assert(GrokUsage.parse(["usagePercent": 140])!.window.remaining == 0)
assert(GrokUsage.parse([:]) == nil)
print("Passed: Grok CLI weekly usage, missing plan, and clamped percents")

assert(nextBackoff(previous: 0, retryAfter: nil) == 300)
assert(nextBackoff(previous: 300, retryAfter: nil) == 600)
assert(nextBackoff(previous: 1200, retryAfter: nil) == 1800)
assert(nextBackoff(previous: 1800, retryAfter: nil) == 1800)
assert(nextBackoff(previous: 0, retryAfter: 900) == 900)
assert(nextBackoff(previous: 600, retryAfter: 10) == 1200, "a short Retry-After does not undercut the exponential wait")
assert(nextBackoff(previous: 1800, retryAfter: 3600) == 3600)
print("Passed: 429 backoff 5, 10 ... 30 min, honors a longer Retry-After")
SWIFT
swift "$test_file"
