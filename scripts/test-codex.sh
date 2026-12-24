#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-codex-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
awk '
  /^struct QuotaWindow / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^struct QuotaGroup / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^struct CodexUsage / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let now = Date(timeIntervalSince1970: 1_797_200_000)
func usage(_ object: [String: Any]) -> CodexUsage? {
    let data = try! JSONSerialization.data(withJSONObject: object)
    let json = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    return CodexUsage.parse(json, now: now)
}

// Plan name formatting.
assert(CodexUsage.planName("plus") == "Plus")
assert(CodexUsage.planName("pro") == "Pro")
assert(CodexUsage.planName("prolite") == "Pro · 5×")
assert(CodexUsage.planName("team") == "Team")
assert(CodexUsage.planName("enterprise") == "Enterprise")
assert(CodexUsage.planName("free") == "Free")
assert(CodexUsage.planName("go") == "Go")
assert(CodexUsage.planName("") == "Codex")
assert(CodexUsage.planName(nil) == "Codex")
print("Passed: Codex plan names")

// Primary + secondary windows sorted shortest-first, with reset_at and reset_after_seconds fallback.
let plus = usage([
    "plan_type": "plus",
    "rate_limit": [
        "secondary_window": ["used_percent": 15, "limit_window_seconds": 604800, "reset_at": 1_797_824_698],
        "primary_window": ["used_percent": 1.4, "limit_window_seconds": 18000, "reset_at": 1_797_237_898],
    ],
])!
assert(plus.plan == "Plus")
assert(plus.groups.count == 1 && plus.groups[0].windows.count == 2)
assert(plus.window.seconds == 18000 && plus.window.used == 1 && plus.window.remaining == 99)
assert(plus.window.reset == Date(timeIntervalSince1970: 1_797_237_898))
assert(plus.groups[0].windows[1].seconds == 604800 && plus.groups[0].windows[1].remaining == 85)

let relative = usage([
    "rate_limit": [
        "primary_window": ["used_percent": 40, "limit_window_seconds": 18000, "reset_after_seconds": 3600],
    ],
])!
assert(relative.plan == "Codex" && relative.window.remaining == 60)
assert(relative.window.reset == now.addingTimeInterval(3600))
print("Passed: Codex windows sorting, reset_at, and reset_after_seconds fallback")

// Clamping, additional_rate_limits, and missing/invalid inputs.
let clamped = usage([
    "plan_type": "prolite",
    "rate_limit": [
        "primary_window": ["used_percent": 140, "limit_window_seconds": 18000],
        "secondary_window": ["used_percent": -10, "limit_window_seconds": 604800],
    ],
    "additional_rate_limits": [
        [
            "limit_name": "GPT-5.3-Codex-Spark",
            "rate_limit": [
                "primary_window": ["used_percent": 25, "limit_window_seconds": 18000],
            ],
        ],
    ],
])!
assert(clamped.plan == "Pro · 5×")
assert(clamped.groups[0].windows.map(\.used) == [100, 0])
assert(clamped.groups.count == 2 && clamped.groups[1].name == "GPT-5.3-Codex-Spark")
assert(clamped.groups[1].windows[0].remaining == 75)

assert(usage([:]) == nil)
assert(usage(["rate_limit": [:]]) == nil)
assert(CodexUsage.parse(["rate_limit": ["primary_window": ["used_percent": NSNumber(value: Double.nan)]]]) == nil)
assert(CodexUsage.parse(["rate_limit": ["primary_window": ["used_percent": NSNumber(value: Double.infinity)]]]) == nil)
print("Passed: Codex clamping, additional limits, and invalid payloads")

// A weekly-only plan still parses, an unknown plan keeps a readable name,
// and an extra limit with no name falls back to "Additional usage".
let weeklyOnly = usage([
    "plan_type": "edu",
    "rate_limit": [
        "secondary_window": ["used_percent": 20, "limit_window_seconds": 604800, "reset_after_seconds": 7200],
    ],
    "additional_rate_limits": [
        [
            "rate_limit": [
                "primary_window": ["used_percent": 10, "limit_window_seconds": 18000],
            ],
        ],
        [
            "limit_name": "Empty extra",
            "rate_limit": [:],
        ],
    ],
])!
assert(weeklyOnly.plan == "Edu")
assert(weeklyOnly.window.seconds == 604800 && weeklyOnly.window.remaining == 80)
assert(weeklyOnly.window.reset == now.addingTimeInterval(7200))
assert(weeklyOnly.groups.count == 2 && weeklyOnly.groups[1].name == "Additional usage")
assert(weeklyOnly.groups[1].windows[0].remaining == 90)
print("Passed: Codex weekly-only windows, unknown plans, and unnamed extra limits")
SWIFT
swift "$test_file"
