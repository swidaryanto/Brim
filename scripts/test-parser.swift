// Run via scripts/test-parser.sh (the app model is prepended).
func window(_ used: Double) -> [String: Any] { ["utilization": used, "resets_at": "2026-11-18T08:19:59.514142+00:00"] }

let team = QuotaSnapshot.parse(["five_hour": window(8.0), "seven_day": window(19.4), "seven_day_opus": NSNull(), "extra_usage": ["is_enabled": false]], plan: claudePlanName("team"))
assert(team.plan == "Team")
assert(team.menuTitle == "92%", "menu shows 5h left only")
assert(team.groups.count == 1, "null model windows stay hidden")
assert(team.groups[0].windows.map(\.remaining) == [92, 81])
let reset = team.groups[0].windows[0].reset!
assert(abs(reset.timeIntervalSince1970 - ISO8601DateFormatter().date(from: "2026-11-18T08:19:59Z")!.timeIntervalSince1970 - 0.514) < 0.01, "\(reset)")
print("Passed: Teams 5h + weekly, microsecond reset dates, null windows hidden")

let clamped = QuotaSnapshot.parse(["five_hour": window(120), "seven_day": window(-5)])
assert(clamped.groups[0].windows.map(\.used) == [100, 0])
let weeklyOnly = QuotaSnapshot.parse(["five_hour": NSNull(), "seven_day": window(40)])
assert(weeklyOnly.menuTitle == "60%")
let withOpus = QuotaSnapshot.parse(["five_hour": window(1), "seven_day": window(2), "seven_day_opus": window(70)])
assert(withOpus.groups.count == 2 && withOpus.groups[1].name == "Opus weekly limit")
assert(QuotaSnapshot.parse([:]).menuTitle == "Claude —")
assert(claudePlanName(nil) == "Claude" && claudePlanName("max") == "Max")
print("Passed: clamping, weekly-only, Opus card when present, missing data, plan names")

assert(team.menuRemaining == 92 && QuotaSnapshot.parse([:]).menuRemaining == nil)
let icon = menuBarImage(remaining: 92, stale: false)
assert(icon.isTemplate && icon.size.width >= 20 && icon.size.width <= 40 && icon.size.height <= 22, "\(icon.size)")
assert(menuBarImage(remaining: nil, stale: true).isTemplate)
print("Passed: menu bar icon fits the bar, empty state")
assert(nextBackoff(previous: 0, retryAfter: nil) == 300)
assert(nextBackoff(previous: 300, retryAfter: nil) == 600)
assert(nextBackoff(previous: 1800, retryAfter: nil) == 1800)
assert(nextBackoff(previous: 0, retryAfter: 900) == 900)
print("Passed: 429 backoff 5, 10 ... 30 min, honors Retry-After")

// Alerts: 80% and 95% used, once per reset period.
let now = ISO8601DateFormatter().date(from: "2026-11-18T05:00:00Z")!
let alertReset = now.addingTimeInterval(3 * 3600)
func used(_ value: Int, seconds: Int = 18000, reset: Date = alertReset) -> QuotaWindow { QuotaWindow(seconds: seconds, used: value, reset: reset) }
assert(dueAlerts([used(79)], sent: [:], now: now).isEmpty)
let first = dueAlerts([used(80)], sent: [:], now: now)
assert(first.count == 1 && first[0].threshold == 80)
assert(dueAlerts([used(90)], sent: [first[0].key: 80], now: now).isEmpty, "80% is not repeated")
assert(dueAlerts([used(96)], sent: [first[0].key: 80], now: now).map(\.threshold) == [95])
assert(dueAlerts([used(99)], sent: [:], now: now).map(\.threshold) == [95], "a jump past both sends only 95")
let jitter = used(85, reset: alertReset.addingTimeInterval(0.9))
assert(dueAlerts([jitter], sent: [first[0].key: 80], now: now).isEmpty, "reset jitter is the same period")
assert(dueAlerts([used(85, reset: alertReset.addingTimeInterval(5 * 3600))], sent: [first[0].key: 80], now: now).count == 1, "a new period alerts again")
assert(dueAlerts([used(90, reset: now.addingTimeInterval(-60))], sent: [:], now: now).isEmpty, "old periods never alert")
assert(dueAlerts([used(82), used(81, seconds: 604800, reset: alertReset.addingTimeInterval(86400))], sent: [:], now: now).count == 2)
let text = alertText(used(82), now: now)
assert(text.title == "Claude 5-hour limit: 82% used" && text.body.hasPrefix("18% left. Resets "), text.body)
assert(alertText(used(95, seconds: 604800), now: now).title == "Claude weekly limit: 95% used")
print("Passed: alerts at 80/95%, once per period, jitter, new period, both windows")

// Grok Bot weekly usage and the two-ring menu bar.
let cliReport = #"{"status":"ok","period":"weekly","plan":"Premium","usedPercent":44.095,"resetsAt":"2026-12-17T04:53:07Z"}"#
let cliStatus = GrokUsage.weeklyStatus(fromCLI: Data(cliReport.utf8))!
let cliUsage = GrokUsage.parse(try! JSONSerialization.jsonObject(with: cliStatus) as! [String: Any])!
assert(cliUsage.window.remaining == 56 && cliUsage.window.reset != nil && cliUsage.plan == "Premium")
assert(quotaDetailText(cliUsage.window) == "Wk 56% left · \(compactReset(cliUsage.window))")
assert(quotaDetailText(QuotaWindow(seconds: 604800, used: 46, reset: nil)) == "Wk 54% left")
for invalid in ["weekly", "ok", "2026-12-17T04:53:07Z", "44.095"] {
    assert(GrokUsage.weeklyStatus(fromCLI: Data(cliReport.replacingOccurrences(of: invalid, with: "invalid").utf8)) == nil)
}
let grok = GrokUsage.parse(["usagePercent": 67, "nextResetTimestampUtc": "2026-11-19T04:53:07.892Z", "grokPlanLabel": "Grok Bot Plan"])!
assert(grok.plan == "Grok Bot Plan" && grok.window.remaining == 33 && grok.window.seconds == 604800)
assert(grok.window.reset == ISO8601DateFormatter().date(from: "2026-11-19T04:53:07Z")!.addingTimeInterval(0.892))
assert(GrokUsage.parse(["usagePercent": 140])!.window.remaining == 0, "clamped")
assert(GrokUsage.parse(["usagePercent": 10])!.plan == "Grok Bot")
assert(GrokUsage.parse(["usagePercent": 10, "grokPlanLabel": "Grok Bot Plan", "cursorPlanName": "Premium"])!.plan == "Premium")
assert(GrokUsage.parse([:]) == nil && GrokUsage.parse(["usagePercent": 5, "usesPooledEnterpriseAllowance": true]) == nil)
let two = menuBarImage(rings: [MenuRing(remaining: 92, stale: false), MenuRing(remaining: 33, stale: true)])
assert(two.isTemplate && two.size.height == 22 && two.size.width == pillWidth(MenuRing(remaining: 1, stale: false)) * 2 + 5, "\(two.size)")
let lettered = menuBarImage(rings: [MenuRing(remaining: 92, stale: false, letter: "C"), MenuRing(remaining: 33, stale: false, letter: "G")])
assert(lettered.size.width > two.size.width && lettered.size.width < 96 && lettered.size.height == 22, "\(lettered.size)")
let outline = capsuleOutline(NSRect(x: 0, y: 0, width: 40, height: 18))
assert(abs(outline.first!.x - 20) < 0.01 && outline.first!.y == 0 && abs(outline.last!.x - 20) < 0.01, "outline starts and ends at top centre")
assert(outline[60].x > 30 && outline[120].y > 15, "clockwise: right end, then bottom")
assert(alertText(used(82, seconds: 604800), service: "Grok Bot", now: now).title == "Grok Bot weekly limit: 82% used")
print("Passed: Grok Bot usage parse, two rings side by side")

// Gemini Neon (Antigravity) remainingFraction → % left; hydrogen-sonar is Neon's quota id.
let neonNow = ISO8601DateFormatter().date(from: "2026-11-27T01:20:00Z")!
let neonReset = "2026-11-27T06:20:00Z"
let neon = GeminiUsage.parse(["buckets": [
    ["modelId": "gemini-2.5-flash", "remainingFraction": 0.4, "resetTime": neonReset],
    ["modelId": "gemini-4-hydrogen-sonar", "remainingFraction": 0.73, "resetTime": neonReset],
]], now: neonNow)!
assert(neon.modelId == "gemini-4-hydrogen-sonar" && neon.plan == "Gemini")
assert(neon.window.remaining == 73 && neon.window.used == 27 && neon.window.seconds == 18000, "\(neon.window)")
assert(GeminiUsage.parse(["buckets": [["modelId": "gemini-4-neon-high", "remainingFraction": 1.0, "resetTime": "2026-12-01T00:00:00Z"]]], now: neonNow)!.window.seconds == 604800)
assert(GeminiUsage.pickBucket([["modelId": "claude-opus-5-5-high"], ["modelId": "gemini-4-neon"]])?["modelId"] as? String == "gemini-4-neon")
assert(GeminiUsage.parse(["buckets": []]) == nil)
let three = menuBarImage(rings: [MenuRing(remaining: 84, stale: false), MenuRing(remaining: 99, stale: false), MenuRing(remaining: 73, stale: false)])
assert(three.isTemplate && three.size.height == 22 && three.size.width > two.size.width, "\(three.size)")
assert(alertText(used(82, seconds: 18000), service: "Neon", now: now).title == "Neon 5-hour limit: 82% used")
print("Passed: Gemini Neon usage parse, three rings side by side")

// Codex (OpenAI) usage parse and four rings side by side.
let codex = CodexUsage.parse([
    "plan_type": "plus",
    "rate_limit": [
        "primary_window": ["used_percent": 1, "limit_window_seconds": 18000, "reset_at": 1797237898],
        "secondary_window": ["used_percent": 12, "limit_window_seconds": 604800, "reset_at": 1797824698],
    ],
])!
assert(codex.plan == "Plus" && codex.window.remaining == 99 && codex.window.seconds == 18000)
assert(codex.groups.count == 1 && codex.groups[0].windows.map(\.remaining) == [99, 88])
assert(CodexUsage.parse([:]) == nil)
let four = menuBarImage(rings: [MenuRing(remaining: 84, stale: false), MenuRing(remaining: 99, stale: false), MenuRing(remaining: 73, stale: false), MenuRing(remaining: 99, stale: false)])
assert(four.isTemplate && four.size.height == 22 && four.size.width > three.size.width, "\(four.size)")
assert(alertText(used(82, seconds: 18000), service: "Codex", now: now).title == "Codex 5-hour limit: 82% used")
print("Passed: Codex usage parse, four rings side by side")

let split = GrokBreakdown.parse(["weeklyLimitPpm": ["periodStartMs": "1794459187892", "bySource": [
    ["dayMs": "1794441600000", "source": "GROK_BOT_USAGE_SOURCE_USER", "ppm": 115356],
    ["dayMs": "1794441600000", "source": "GROK_BOT_USAGE_SOURCE_AUTOMATION", "ppm": 3952],
    ["dayMs": "1794528000000", "source": "GROK_BOT_USAGE_SOURCE_AGENT", "ppm": 26330],
    ["dayMs": "1794528000000", "source": "GROK_BOT_USAGE_SOURCE_USER", "ppm": 323346]]]])!
assert(abs(split.you - 0.438702) < 1e-9 && abs(split.routines - 0.003952) < 1e-9 && abs(split.botToBot - 0.02633) < 1e-9)
assert(split.days.count == 7 && split.days[0].date == "2026-11-12" && abs(split.days[1].value - 0.349676) < 1e-9, "\(split.days)")
assert(GrokBreakdown.parse([:]) == nil)
print("Passed: Grok Bot split by source, daily bars, C/G letters")

// Roman numerals for iconless menu bar pills.
assert(romanNumeral(0) == "0" && romanNumeral(1) == "I" && romanNumeral(4) == "IV" && romanNumeral(9) == "IX")
assert(romanNumeral(42) == "XLII" && romanNumeral(88) == "LXXXVIII" && romanNumeral(99) == "XCIX" && romanNumeral(100) == "C")
assert(romanNumeral(-5) == "0" && romanNumeral(120) == "C")
assert(pillNumberText(MenuRing(remaining: nil, stale: true, roman: true)) == "–")
assert(pillNumberText(MenuRing(remaining: 67, stale: false, roman: true)) == "LXVII")
assert(pillRomanFont().pointSize < pillFont().pointSize)
let romanWide = menuBarImage(rings: [MenuRing(remaining: 88, stale: false, roman: true)])
let romanShort = menuBarImage(rings: [MenuRing(remaining: 100, stale: false, roman: true)])
assert(romanWide.isTemplate && romanWide.size.width >= romanShort.size.width && romanShort.size.width == pillWidth(MenuRing(remaining: 100, stale: false)))
print("Passed: Roman numerals, smaller font, pill sizing")
