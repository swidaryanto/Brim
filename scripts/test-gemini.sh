#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-gemini-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
# Quota parsing is pure Foundation. Keychain and the network stay in main.swift.
awk '
  /^struct QuotaWindow / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^func parseClaudeDate/ {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
awk '
  /^struct GeminiUsage / {p=1}
  p {print}
  p && /^}/ {exit}
' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let now = ISO8601DateFormatter().date(from: "2026-11-27T01:20:00Z")!
func usage(_ object: [String: Any]) -> GeminiUsage? {
    let data = try! JSONSerialization.data(withJSONObject: object)
    let json = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    return GeminiUsage.parse(json, now: now)
}
func bucket(_ id: String, fraction: Double, reset: String? = nil) -> [String: Any] {
    var item: [String: Any] = ["modelId": id, "remainingFraction": fraction]
    if let reset { item["resetTime"] = reset }
    return item
}

// Known ids win in list order, before a case-insensitive "neon" or any gemini-4 bucket.
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-4-hydrogen-sonar"],
    ["modelId": "gemini-4-neon"],
])?["modelId"] as? String == "gemini-4-neon")
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-4-hydrogen-sonar"],
    ["modelId": "gemini-4-neon-high"],
])?["modelId"] as? String == "gemini-4-neon-high")
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-4-flash"],
    ["modelId": "gemini-4-hydrogen-sonar"],
])?["modelId"] as? String == "gemini-4-hydrogen-sonar")
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-2.5-pro"],
    ["modelId": "gemini-3-NEON"],
    ["modelId": "gemini-4-flash"],
])?["modelId"] as? String == "gemini-3-NEON")
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-2.5-pro"],
    ["modelId": "gemini-4-flash"],
    ["modelId": "gemini-4-pro"],
])?["modelId"] as? String == "gemini-4-flash")
assert(GeminiUsage.pickBucket([["modelId": "gemini-2.5-pro"]]) == nil)
assert(GeminiUsage.pickBucket([]) == nil)
assert(GeminiUsage.pickBucket([["remainingFraction": 0.5]]) == nil)
print("Passed: Neon bucket prefers the known ids, then any neon, then gemini-4")

// Older Gemini 3 buckets are the last fallback, after gemini-4. 3.1 Pro
// wins over another gemini-3 model when both are present.
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-2.5-pro"],
    ["modelId": "gemini-3-flash"],
    ["modelId": "gemini-3.1-pro"],
])?["modelId"] as? String == "gemini-3.1-pro")
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-2.5-pro"],
    ["modelId": "gemini-3-flash"],
])?["modelId"] as? String == "gemini-3-flash")
assert(GeminiUsage.pickBucket([
    ["modelId": "gemini-3.1-pro-high"],
    ["modelId": "gemini-4-flash"],
])?["modelId"] as? String == "gemini-4-flash", "gemini-4 still beats Gemini 3")
let gemini3 = usage(["buckets": [bucket("gemini-3.1-pro", fraction: 0.4, reset: "2026-12-04T01:20:00Z")]])!
assert(gemini3.modelId == "gemini-3.1-pro" && gemini3.window.remaining == 40 && gemini3.window.seconds == 604800)
print("Passed: Gemini 3 buckets are the last fallback after gemini-4")

let full = usage(["buckets": [bucket("gemini-4-neon", fraction: 1)]])!
assert(full.window.used == 0 && full.window.remaining == 100 && full.plan == "Gemini" && full.modelId == "gemini-4-neon")
let emptyPlan = usage(["brimPlan": "", "buckets": [bucket("gemini-4-neon", fraction: 0.5)]])!
assert(emptyPlan.plan == "Gemini" && emptyPlan.window.used == 50 && emptyPlan.window.remaining == 50)
let named = usage(["brimPlan": "AI Ultra", "buckets": [bucket("gemini-4-neon", fraction: 0)]])!
assert(named.plan == "AI Ultra" && named.window.used == 100 && named.window.remaining == 0)
let over = usage(["buckets": [bucket("gemini-4-neon", fraction: 1.4)]])!
assert(over.window.used == 0 && over.window.remaining == 100, "\(over.window.used)")
let negative = usage(["buckets": [bucket("gemini-4-neon", fraction: -0.25)]])!
assert(negative.window.used == 100 && negative.window.remaining == 0, "\(negative.window.used)")
let whole = usage(["buckets": [["modelId": "gemini-4-neon", "remainingFraction": 1]]])!
assert(whole.window.remaining == 100 && whole.window.used == 0)
assert(usage(["buckets": [["modelId": "gemini-4-neon"]]]) == nil)
assert(usage(["buckets": [["remainingFraction": 0.5]]]) == nil)
assert(usage(["buckets": []]) == nil)
assert(GeminiUsage.parse(["buckets": [["modelId": "gemini-4-neon", "remainingFraction": NSNumber(value: Double.nan)]]], now: now) == nil)
assert(GeminiUsage.parse(["buckets": [["modelId": "gemini-4-neon", "remainingFraction": NSNumber(value: Double.infinity)]]], now: now) == nil)
print("Passed: remaining fraction clamps to 0...100 and a blank plan stays Gemini")

// Reset within 8 hours is the 5-hour window; 8 hours or more, or no reset, is weekly.
let soon = usage(["buckets": [bucket("gemini-4-neon", fraction: 0.5, reset: "2026-11-27T09:19:59Z")]])!
assert(soon.window.seconds == 18000, "one second under 8 hours is the short window: \(soon.window.seconds)")
let edge = usage(["buckets": [bucket("gemini-4-neon", fraction: 0.5, reset: "2026-11-27T09:20:00Z")]])!
assert(edge.window.seconds == 604800, "exactly 8 hours is the weekly window: \(edge.window.seconds)")
let later = usage(["buckets": [bucket("gemini-4-neon", fraction: 0.5, reset: "2026-12-04T01:20:00Z")]])!
assert(later.window.seconds == 604800)
let missingReset = usage(["buckets": [bucket("gemini-4-neon", fraction: 0.5)]])!
assert(missingReset.window.seconds == 604800 && missingReset.window.reset == nil)
let passed = usage(["buckets": [bucket("gemini-4-neon", fraction: 0.5, reset: "2026-11-27T01:00:00Z")]])!
assert(passed.window.seconds == 18000, "a reset already passed is still under 8 hours")
let formatter = ISO8601DateFormatter()
formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
let expected = formatter.date(from: "2026-11-27T06:20:00.697144Z")!
let fractional = usage(["buckets": [bucket("gemini-4-neon", fraction: 0.73, reset: "2026-11-27T06:20:00.697144Z")]])!
assert(fractional.window.seconds == 18000)
assert(abs(fractional.window.reset!.timeIntervalSince(expected)) < 0.001, "\(fractional.window.reset!)")
print("Passed: Neon window is 5 hours under 8 hours to reset, otherwise weekly")
SWIFT
swift "$test_file"
