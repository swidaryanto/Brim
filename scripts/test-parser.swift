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
assert(icon.isTemplate && icon.size.width >= 20 && icon.size.height <= 22, "\(icon.size)")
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
