import AppKit
import SwiftUI
import Combine
import Foundation
import ServiceManagement
import UserNotifications

struct QuotaWindow {
    let seconds: Int
    let used: Int
    let reset: Date?
    var remaining: Int { 100 - used }
    var label: String {
        switch seconds {
        case 18000: return "5 hours"
        case 604800: return "Weekly"
        case 86400: return "Daily"
        case 3600...:
            let hours = seconds / 3600
            return hours == 1 ? "1 hour" : "\(hours) hours"
        case 1...:
            let minutes = seconds / 60
            return minutes == 1 ? "1 minute" : "\(minutes) minutes"
        default: return "Usage limit"
        }
    }
    var shortLabel: String {
        switch seconds {
        case 18000: return "5h"
        case 604800: return "wk"
        case 86400: return "day"
        default: return label
        }
    }
}
struct QuotaGroup {
    let name: String
    let windows: [QuotaWindow]
}
func parseClaudeDate(_ raw: String?) -> Date? {
    guard let raw else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: raw) { return date }
    // Drop microseconds, which some Foundation versions reject.
    let trimmed = raw.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: trimmed)
}
func claudePlanName(_ raw: String?) -> String {
    guard let raw, !raw.isEmpty else { return "Claude" }
    return ["team": "Team", "pro": "Pro", "max": "Max", "enterprise": "Enterprise", "free": "Free"][raw.lowercased()] ?? raw.capitalized
}
struct QuotaSnapshot {
    let plan: String
    let groups: [QuotaGroup]
    let balance: String?
    let resets: Int?
    // Menu bar shows only the percentage left in the 5-hour window (or the
    // first window the plan reports), e.g. "92%". Weekly stays in the panel.
    var menuTitle: String {
        guard let window = groups.first?.windows.first else { return "Claude —" }
        return "\(window.remaining)%"
    }
    var menuRemaining: Int? { groups.first?.windows.first?.remaining }
    // Parses api.anthropic.com/api/oauth/usage. Windows report utilization
    // (percent used, 0-100) and resets_at; null windows are not on this plan.
    static func parse(_ json: [String: Any], plan: String = "Claude") -> QuotaSnapshot {
        func window(_ key: String, seconds: Int) -> QuotaWindow? {
            guard let value = json[key] as? [String: Any],
                  let used = (value["utilization"] as? NSNumber)?.doubleValue, used.isFinite else { return nil }
            return QuotaWindow(seconds: seconds, used: Int(max(0, min(100, used.rounded()))), reset: parseClaudeDate(value["resets_at"] as? String))
        }
        var groups = [QuotaGroup(name: "General usage", windows: [window("five_hour", seconds: 18000), window("seven_day", seconds: 604800)].compactMap { $0 })]
        for (key, name) in [("seven_day_opus", "Opus weekly limit"), ("seven_day_sonnet", "Sonnet weekly limit")] {
            if let extra = window(key, seconds: 604800) { groups.append(QuotaGroup(name: name, windows: [extra])) }
        }
        return QuotaSnapshot(plan: plan, groups: groups, balance: nil, resets: nil)
    }
}
// Grok Bot weekly usage from Cursor's dashboard service
// (GetSandUsageStatus). usagePercent is percent used, 0-100.
struct GrokUsage {
    // Normalize the CLI response before caching it. Session costs and other
    // periods are not comparable to the weekly plan allowance.
    static func weeklyStatus(fromCLI data: Data) -> Data? {
        struct Report: Decodable {
            let status, period, resetsAt: String
            let plan: String?
            let usedPercent: Double
        }
        guard let report = try? JSONDecoder().decode(Report.self, from: data),
              report.status == "ok", report.period == "weekly",
              report.usedPercent >= 0, parseClaudeDate(report.resetsAt) != nil else { return nil }
        return try? JSONSerialization.data(withJSONObject: [
            "cursorPlanName": report.plan ?? "Grok Bot",
            "usagePercent": report.usedPercent,
            "nextResetTimestampUtc": report.resetsAt
        ])
    }

    let plan: String
    let window: QuotaWindow
    static func parse(_ json: [String: Any]) -> GrokUsage? {
        guard let used = (json["usagePercent"] as? NSNumber)?.doubleValue, used.isFinite,
              json["usesPooledEnterpriseAllowance"] as? Bool != true else { return nil }
        // cursorPlanName is the paid tier ("Premium"); grokPlanLabel is generic.
        let plan = [json["cursorPlanName"], json["grokPlanLabel"]].lazy.compactMap { $0 as? String }.first { !$0.isEmpty } ?? "Grok Bot"
        return GrokUsage(plan: plan, window: QuotaWindow(seconds: 604800, used: Int(max(0, min(100, used.rounded()))),
                                                       reset: parseClaudeDate(json["nextResetTimestampUtc"] as? String)))
    }
}
// Gemini 4 Neon (Antigravity / T3) from Google's cloudcode-pa quota.
// remainingFraction is share left (1 = full); T3's slug is gemini-4-neon,
// the quota API currently lists it as gemini-4-hydrogen-sonar.
struct GeminiUsage {
    let plan: String
    let modelId: String
    let window: QuotaWindow
    static let neonModelIds = ["gemini-4-neon", "gemini-4-hydrogen-sonar"]
    static func parse(_ json: [String: Any], now: Date = Date()) -> GeminiUsage? {
        guard let bucket = pickBucket(json["buckets"] as? [[String: Any]] ?? []),
              let modelId = bucket["modelId"] as? String, !modelId.isEmpty,
              let remaining = (bucket["remainingFraction"] as? NSNumber)?.doubleValue, remaining.isFinite else { return nil }
        let reset = parseClaudeDate(bucket["resetTime"] as? String)
        // Neon buckets don't name their window; infer from how soon they reset.
        let seconds: Int
        if let reset, reset.timeIntervalSince(now) < 8 * 3600 { seconds = 18000 }
        else { seconds = 604800 }
        let used = Int(max(0, min(100, ((1 - remaining) * 100).rounded())))
        return GeminiUsage(plan: (json["brimPlan"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Gemini", modelId: modelId,
                           window: QuotaWindow(seconds: seconds, used: used, reset: reset))
    }
    static func pickBucket(_ buckets: [[String: Any]]) -> [String: Any]? {
        for id in neonModelIds {
            if let match = buckets.first(where: {
                let model = ($0["modelId"] as? String) ?? ""
                return model == id || model.hasPrefix(id + "-")
            }) { return match }
        }
        if let neon = buckets.first(where: {
            (($0["modelId"] as? String) ?? "").localizedCaseInsensitiveContains("neon")
        }) { return neon }
        if let g4 = buckets.first(where: { (($0["modelId"] as? String) ?? "").hasPrefix("gemini-4-") }) {
            return g4
        }
        if let g3Pro = buckets.first(where: { (($0["modelId"] as? String) ?? "").hasPrefix("gemini-3.1-pro") }) {
            return g3Pro
        }
        return buckets.first(where: { (($0["modelId"] as? String) ?? "").hasPrefix("gemini-3-") })
    }
}
// OpenAI Codex usage from ChatGPT's wham/usage endpoint.
// Windows report used_percent (0-100), limit_window_seconds, and reset_at.
struct CodexUsage {
    let plan: String
    let groups: [QuotaGroup]
    var window: QuotaWindow { groups[0].windows[0] }
    static func planName(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "Codex" }
        return ["prolite": "Pro · 5×", "pro": "Pro", "plus": "Plus", "team": "Team", "enterprise": "Enterprise", "free": "Free"][raw.lowercased()] ?? raw.capitalized
    }
    static func parse(_ json: [String: Any], now: Date = Date()) -> CodexUsage? {
        func windows(_ raw: Any?) -> [QuotaWindow] {
            guard let rate = raw as? [String: Any] else { return [] }
            return ["primary_window", "secondary_window"].compactMap { key in
                guard let value = rate[key] as? [String: Any],
                      let used = (value["used_percent"] as? NSNumber)?.doubleValue, used.isFinite else { return nil }
                let seconds = (value["limit_window_seconds"] as? NSNumber)?.intValue ?? 0
                let reset = (value["reset_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                    ?? (value["reset_after_seconds"] as? NSNumber).map { now.addingTimeInterval($0.doubleValue) }
                return QuotaWindow(seconds: seconds, used: Int(max(0, min(100, used.rounded()))), reset: reset)
            }.sorted { $0.seconds < $1.seconds }
        }
        let primary = windows(json["rate_limit"])
        var groups: [QuotaGroup] = []
        if !primary.isEmpty {
            groups.append(QuotaGroup(name: "General usage", windows: primary))
        }
        for extra in json["additional_rate_limits"] as? [[String: Any]] ?? [] {
            let extraWindows = windows(extra["rate_limit"])
            if !extraWindows.isEmpty {
                groups.append(QuotaGroup(name: extra["limit_name"] as? String ?? "Additional usage", windows: extraWindows))
            }
        }
        guard !groups.isEmpty else { return nil }
        return CodexUsage(plan: planName(json["plan_type"] as? String), groups: groups)
    }
}
// Grok Bot's share of the weekly limit by source (GetGrokBotUsageBreakdown).
// The server reports parts per million of the limit, per day and source.
struct GrokBreakdown {
    var you = 0.0, routines = 0.0, botToBot = 0.0   // fractions of the weekly limit
    var days: [DailyActivity] = []                  // oldest first, all sources
    var total: Double { you + routines + botToBot }
    static func parse(_ json: [String: Any], calendar: Calendar = .current) -> GrokBreakdown? {
        guard let weekly = json["weeklyLimitPpm"] as? [String: Any],
              let rows = weekly["bySource"] as? [[String: Any]] else { return nil }
        func number(_ value: Any?) -> Double? {
            if let n = value as? NSNumber { return n.doubleValue }
            return (value as? String).flatMap(Double.init)
        }
        var result = GrokBreakdown(), perDay: [String: Double] = [:]
        for row in rows {
            guard let ppm = number(row["ppm"]), let day = number(row["dayMs"]) else { continue }
            let share = ppm / 1_000_000
            switch row["source"] as? String {
            case "GROK_BOT_USAGE_SOURCE_USER": result.you += share
            case "GROK_BOT_USAGE_SOURCE_AUTOMATION": result.routines += share
            case "GROK_BOT_USAGE_SOURCE_AGENT": result.botToBot += share
            default: break
            }
            // dayMs marks a UTC day; label it by that UTC date.
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            perDay[localDay(Date(timeIntervalSince1970: day / 1000), calendar: utc), default: 0] += share
        }
        // One bar per day of the current period, including empty days.
        if let start = number(weekly["periodStartMs"]) {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            let first = utc.startOfDay(for: Date(timeIntervalSince1970: start / 1000))
            result.days = (0..<7).map { offset in
                let key = localDay(utc.date(byAdding: .day, value: offset, to: first)!, calendar: utc)
                return DailyActivity(date: key, value: perDay[key] ?? 0)
            }
        } else {
            result.days = perDay.keys.sorted().map { DailyActivity(date: $0, value: perDay[$0]!) }
        }
        return result
    }
}
// One menu-bar pill: % left, faded when the numbers are stale, with an
// optional logo or letter. Claude, Grok Bot, Neon and Codex each get their own.
struct MenuRing {
    let remaining: Int?
    let stale: Bool
    var letter: String? = nil
    var logo: NSImage? = nil      // coloured logo drawn inside the pill, left of the number
    var roman: Bool = false
}
// Menu bar indicator: pills side by side (Claude, then Grok Bot, Neon and
// Codex once each usage is known), shaped like the macOS microphone indicator.
// Each pill's outline lights up clockwise from the top centre by the % left.
// The live pills draw a one-colour logo beside the number; a letter such as
// "C 86" is only the fallback when no logo is set. Drawn as a template image
// so macOS tints it; stale numbers are drawn faded. The Touch Bar draws its
// own chips, not this image.
func menuBarImage(remaining: Int?, stale: Bool) -> NSImage {
    menuBarImage(rings: [MenuRing(remaining: remaining, stale: stale)])
}
// Sizes are for an 18 pt pill. A taller pill scales the type with it.
func pillFont(_ scale: CGFloat = 1) -> NSFont { .monospacedDigitSystemFont(ofSize: 10 * scale, weight: .semibold) }
func pillRomanFont(_ scale: CGFloat = 1) -> NSFont { .systemFont(ofSize: 8 * scale, weight: .semibold) }
func pillLetterFont(_ scale: CGFloat = 1) -> NSFont { .systemFont(ofSize: 10 * scale, weight: .bold) }
func romanNumeral(_ value: Int) -> String {
    let clamped = max(0, min(100, value))
    if clamped == 0 { return "0" }
    let table = [(100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
    var n = clamped, out = ""
    for (v, s) in table {
        while n >= v { out += s; n -= v }
    }
    return out
}
func pillNumberText(_ ring: MenuRing) -> String {
    guard let remaining = ring.remaining else { return "–" }
    let clamped = max(0, min(100, remaining))
    return ring.roman ? romanNumeral(clamped) : "\(clamped)"
}
func pillWidth(_ ring: MenuRing, scale: CGFloat = 1) -> CGFloat {
    // Wide enough for "100" so the pill never changes size; Roman numerals
    // expand only when wider than the standard pill.
    let letter = ring.logo.map { $0.size.width * scale + 4 * scale }
        ?? ring.letter.map { ($0 as NSString).size(withAttributes: [.font: pillLetterFont(scale)]).width + 3 * scale } ?? 0
    let baseWidth = ("100" as NSString).size(withAttributes: [.font: pillFont(scale)]).width
    let textWidth = ring.roman
        ? max(baseWidth, (pillNumberText(ring) as NSString).size(withAttributes: [.font: pillRomanFont(scale)]).width)
        : baseWidth
    return ceil(letter + textWidth + 11 * scale)
}
// No colour: a template image, so the menu bar tints it. A colour turns the
// template off, because a template would draw grey.
func menuBarImage(rings: [MenuRing], height: CGFloat = 22, pill: CGFloat = 18, color: NSColor? = nil) -> NSImage {
    let scale = pill / 18, gap: CGFloat = 5 * scale
    let width = rings.reduce(0) { $0 + pillWidth($1, scale: scale) } + gap * CGFloat(max(0, rings.count - 1))
    let image = NSImage(size: NSSize(width: max(1, width), height: height), flipped: true) { _ in
        var x: CGFloat = 0
        for ring in rings {
            let w = pillWidth(ring, scale: scale)
            drawPill(ring, in: NSRect(x: x, y: (height - pill) / 2, width: w, height: pill), scale: scale, color: color ?? .black)
            x += w + gap
        }
        return true
    }
    image.isTemplate = color == nil
    return image
}
// Points along a capsule outline, clockwise (y down) from the top centre,
// spaced by arc length so a fraction of them is that fraction of the outline.
func capsuleOutline(_ rect: NSRect, steps: Int = 240) -> [NSPoint] {
    let r = rect.height / 2, straight = max(0, rect.width - rect.height)
    let half = straight / 2, arc = CGFloat.pi * r
    let total = 2 * straight + 2 * arc
    let left = rect.minX + r, right = rect.maxX - r, midY = rect.midY
    return (0...steps).map { step in
        var d = total * CGFloat(step) / CGFloat(steps)
        if d <= half { return NSPoint(x: rect.midX + d, y: rect.minY) }                       // top, to the right
        d -= half
        if d <= arc { let a = -CGFloat.pi / 2 + d / r; return NSPoint(x: right + r * cos(a), y: midY + r * sin(a)) } // right end
        d -= arc
        if d <= straight { return NSPoint(x: right - d, y: rect.maxY) }                        // bottom, to the left
        d -= straight
        if d <= arc { let a = CGFloat.pi / 2 + d / r; return NSPoint(x: left + r * cos(a), y: midY + r * sin(a)) }   // left end
        d -= arc
        return NSPoint(x: left + d, y: rect.minY)                                              // top, back to centre
    }
}
private func drawPill(_ ring: MenuRing, in frame: NSRect, scale: CGFloat, color: NSColor) {
    let line: CGFloat = 1.8 * scale
    let rect = frame.insetBy(dx: line / 2, dy: line / 2)
    let alpha: CGFloat = ring.stale ? 0.4 : 1
    let left = CGFloat(max(0, min(100, ring.remaining ?? 0))) / 100
    let track = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
    track.lineWidth = line
    color.withAlphaComponent(0.25 * alpha).setStroke()
    track.stroke()
    if left > 0 {
        let points = capsuleOutline(rect)
        let path = NSBezierPath()
        path.lineWidth = line
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        for point in points.prefix(Int((CGFloat(points.count - 1) * left).rounded()) + 1) {
            path.isEmpty ? path.move(to: point) : path.line(to: point)
        }
        color.withAlphaComponent(alpha).setStroke()
        path.stroke()
    }
    let number = pillNumberText(ring)
    let numberFont = ring.roman ? pillRomanFont(scale) : pillFont(scale)
    // Logo at the left inside the pill, number centred in the space after it.
    if let logo = ring.logo {
        let size = NSSize(width: logo.size.width * scale, height: logo.size.height * scale)
        let x = frame.minX + 5.5 * scale
        logo.draw(in: NSRect(x: x, y: frame.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        let digits = NSAttributedString(string: number, attributes: [.font: numberFont, .foregroundColor: color.withAlphaComponent(alpha)])
        let rest = NSRect(x: x + size.width, y: frame.minY, width: frame.maxX - x - size.width - 2 * scale, height: frame.height)
        digits.draw(at: NSPoint(x: rest.midX - digits.size().width / 2, y: frame.midY - digits.size().height / 2))
        return
    }
    // "C 86": letter a little lighter, number centred in the rest.
    let text = NSMutableAttributedString()
    if let letter = ring.letter {
        text.append(NSAttributedString(string: letter + " ", attributes: [.font: pillLetterFont(scale), .foregroundColor: color.withAlphaComponent(0.6 * alpha)]))
    }
    text.append(NSAttributedString(string: number, attributes: [.font: numberFont, .foregroundColor: color.withAlphaComponent(alpha)]))
    let size = text.size()
    text.draw(at: NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
}
// After a 429, wait longer each time: Retry-After if Claude sends it,
// otherwise 5, 10, 20 then 30 minutes.
func nextBackoff(previous: TimeInterval, retryAfter: TimeInterval?) -> TimeInterval {
    max(retryAfter ?? 0, previous == 0 ? 300 : min(previous * 2, 1800))
}

// "Resets 15.20" today, "Resets Sun 18.00" within a week, else a date.
func resetPhrase(_ window: QuotaWindow, now: Date = Date()) -> String {
    guard let date = window.reset else { return "Reset not reported" }
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDate(date, inSameDayAs: now) { return "Resets \(time)" }
    if date.timeIntervalSince(now) < 6 * 86400 { return "Resets \(date.formatted(.dateTime.weekday(.abbreviated))) \(time)" }
    return "Resets \(date.formatted(.dateTime.month(.abbreviated).day())) \(time)"
}

// Compact reset label for the narrow row layout: "15.20", "Thu 11.53", or "Full".
func compactReset(_ window: QuotaWindow, now: Date = Date()) -> String {
    guard let date = window.reset else { return window.remaining >= 100 ? "Full" : "—" }
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDate(date, inSameDayAs: now) { return time }
    if date.timeIntervalSince(now) < 6 * 86400 { return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)" }
    return date.formatted(.dateTime.month(.abbreviated).day())
}

// Short window badge: "5h" or "Wk". Anything else uses the full label
// ("Daily", "2 hours"). A day is not shortened to shortLabel's "day".
func compactWindowTag(_ window: QuotaWindow) -> String {
    if window.seconds == 18000 || window.label.lowercased().hasPrefix("5 hour") { return "5h" }
    if window.seconds == 604800 || window.label.lowercased().hasPrefix("week") { return "Wk" }
    return window.label
}

func quotaDetailText(_ window: QuotaWindow) -> String {
    let reset = window.reset == nil ? "" : " · \(compactReset(window))"
    return "\(compactWindowTag(window)) \(window.remaining)% left\(reset)"
}

// Usage alerts: a notification when a window reaches 80% and 95% used,
// once per reset period. A jump past both sends only the higher one.
let alertThresholds = [80, 95]
// Identifies a window's reset period. Reset times jitter by a second or so
// between responses, so they are rounded to 10 minutes.
func alertKey(_ window: QuotaWindow) -> String? {
    guard let reset = window.reset else { return nil }
    return "\(window.seconds)-\(Int((reset.timeIntervalSince1970 / 600).rounded()))"
}
func dueAlerts(_ windows: [QuotaWindow], sent: [String: Int], now: Date = Date()) -> [(key: String, threshold: Int, window: QuotaWindow)] {
    windows.compactMap { window in
        guard let key = alertKey(window), let reset = window.reset, reset > now,
              let reached = alertThresholds.last(where: { window.used >= $0 }),
              reached > (sent[key] ?? 0) else { return nil }
        return (key, reached, window)
    }
}
func alertText(_ window: QuotaWindow, service: String = "Claude", now: Date = Date()) -> (title: String, body: String) {
    let name = window.seconds == 18000 ? "5-hour" : window.seconds == 604800 ? "weekly" : window.label.lowercased()
    return ("\(service) \(name) limit: \(window.used)% used", "\(window.remaining)% left. \(resetPhrase(window, now: now)).")
}

final class QuotaModel: ObservableObject {
    @Published var snapshot: QuotaSnapshot?
    @Published var loading = false
    @Published var error: String?
    @Published var stale = false
    // nil when running outside an installed .app (e.g. from .build), where
    // login items are unavailable; the switch is hidden then.
    @Published var openAtLogin: Bool?
    @Published var updated: Date?
    @Published var insights = InsightsResult()
    @Published var insightsLoading = false
    @Published var insightsUpdated: Date?
    @Published var grok: GrokUsage?
    @Published var grokUpdated: Date?
    @Published var grokError: String?
    @Published var grokBreakdown: GrokBreakdown?
    @Published var grokLoading = false
    @Published var gemini: GeminiUsage?
    @Published var geminiUpdated: Date?
    @Published var geminiError: String?
    @Published var geminiLoading = false
    @Published var codex: CodexUsage?
    @Published var codexUpdated: Date?
    @Published var codexError: String?
    @Published var codexLoading = false
    // Height of the notch (or menu bar) the panel hangs below.
    @Published var topInset: CGFloat = 32
    @Published var notchWidth: CGFloat = 185
    @Published var panelWidth: CGFloat = 440
    @Published var contentHeight: CGFloat = 0
    @Published var expanded = false
    @Published var showDetails = false
    @Published var settingsOpen = false
    @Published var settingsTab: SettingsTab = .general
    @Published var tab: PanelTab = .usage
    // The small Now Playing tab beside the notch while the panel is closed.
    @Published var compactShown = false
    // The compact tab grown into a small player while hovered.
    @Published var compactExpanded = false
    // Synced lyrics found for the song (and lyrics turned on): the music
    // pill shows the line being sung; the hover player gets a lyric row.
    @Published var lyricsShown = false
    // Only plain lyrics (no timing): shown in the hover player, not the pill.
    @Published var plainLyricsShown = false
    static let lyricRow: CGFloat = 20, plainLyricRow: CGFloat = 54
    var lyricExtra: CGFloat {
        guard claudeBack == nil else { return 0 }
        return lyricsShown ? Self.lyricRow : plainLyricsShown ? Self.plainLyricRow : 0
    }
    // When Claude's limit is used up: the time it comes back. The compact
    // tab counts down to it.
    @Published var claudeBack: Date?
    // A task or reminder that is due right now, shown in the compact tab.
    @Published var compactAlert: String?
    // Look of every black shape: "notch" (hangs from the top edge, like the
    // notch) or "island" (a floating pill, like the iPhone's Dynamic Island).
    static let styleKey = "shapeStyle"
    @Published var islandStyle = UserDefaults.standard.string(forKey: QuotaModel.styleKey) == "island"
    static let islandGap: CGFloat = 6, islandPill: CGFloat = 32
    var hasNotch: Bool { notchWidth >= 100 }
    // Where the black shape starts below the screen's top edge.
    var shapeTop: CGFloat { islandStyle ? Self.islandGap : 0 }
    // Height of the small resting shape (closed panel, compact tabs).
    var pillHeight: CGFloat { islandStyle ? Self.islandPill : max(topInset, 24) }
    // Width the shapes grow from and shrink back to.
    var restWidth: CGFloat { islandStyle && !hasNotch ? 120 : notchWidth + 12 }
    // Black space inside a grown shape kept clear above its content: the
    // notch itself when there is one, else just a little.
    var headroom: CGFloat { islandStyle ? 0 : (hasNotch ? topInset : 6) }
    // Grok Bot, Neon and Codex numbers over 30 minutes old are shown faded.
    var grokStale: Bool { grokUpdated.map { Date().timeIntervalSince($0) > 1800 } ?? true }
    var geminiStale: Bool { geminiUpdated.map { Date().timeIntervalSince($0) > 1800 } ?? true }
    var codexStale: Bool { codexUpdated.map { Date().timeIntervalSince($0) > 1800 } ?? true }
    // Claude, plus Grok Bot, Neon and Codex when they have numbers or an error.
    // Unused for layout: the panel width stays fixed and the rows are
    // stacked, not side-by-side columns.
    var usageColumns: Int {
        1 + (grok != nil || grokError != nil ? 1 : 0) + (gemini != nil || geminiError != nil ? 1 : 0) + (codex != nil || codexError != nil ? 1 : 0)
    }
}

// The panel window hangs from the top edge of the screen, centred under the
// notch, at a fixed width however many usage rows are showing.
// Extra room around the panel lets the opening spring overshoot unclipped.
func quotaPanelFrame(screenFrame: NSRect, height: CGFloat = 260, maxWidth: CGFloat = 400) -> NSRect {
    let width = min(maxWidth, screenFrame.width - 44) + 24
    let height = min(max(height, 120) + 16, screenFrame.height - 20)
    return NSRect(x: screenFrame.midX - width / 2, y: screenFrame.maxY - height, width: width, height: height)
}

func shouldDismissQuotaPanel(at point: NSPoint, panelFrame: NSRect, statusFrame: NSRect?) -> Bool {
    !panelFrame.contains(point) && statusFrame?.contains(point) != true
}

// Sums the natural heights of the header, content and footer.
struct PanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}
extension View {
    func reportsPanelHeight() -> some View {
        background(GeometryReader { Color.clear.preference(key: PanelHeightKey.self, value: $0.size.height) })
    }
}

// Claude Code pixel mascot, drawn in code on a 16 x 10 grid: body, two
// arms, four legs, and two eyes cut out so the panel shows through.
struct ClaudeMascot: View {
    static let orange = Color(red: 0xCB / 255, green: 0x7B / 255, blue: 0x5D / 255)
    // (x, y, width, height) in grid squares, y downwards.
    private static let body: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (2, 0, 12, 8), (0, 4, 2, 2), (14, 4, 2, 2),         // body, arms
        (3, 8, 1, 2), (5, 8, 1, 2), (10, 8, 1, 2), (12, 8, 1, 2) // legs
    ]
    private static let eyes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(4, 2, 1, 2), (11, 2, 1, 2)]
    // Whole points per square keep the pixel edges sharp.
    var unit: CGFloat = 2
    var body: some View {
        Canvas { context, _ in
            func rect(_ r: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Path {
                Path(CGRect(x: r.0 * unit, y: r.1 * unit, width: r.2 * unit, height: r.3 * unit))
            }
            for part in Self.body { context.fill(rect(part), with: .color(Self.orange)) }
            context.blendMode = .destinationOut
            for eye in Self.eyes { context.fill(rect(eye), with: .color(.black)) }
        }
        .frame(width: 16 * unit, height: 10 * unit)
        .accessibilityLabel("Claude")
    }
}

// Grok Bot mark for the panel: a filled circle with two slanted eyes cut
// out, drawn in code in the text colour so it suits light and dark mode.
struct GrokMark: View {
    static let green = Color(red: 0x3F / 255, green: 0xCC / 255, blue: 0x9E / 255)
    var size: CGFloat = 20
    var body: some View {
        Canvas { context, canvas in
            let rect = CGRect(origin: .zero, size: canvas)
            context.fill(Path(ellipseIn: rect), with: .foreground)
            context.blendMode = .destinationOut
            for eye in grokEyes { context.fill(Path(grokEyePath(eye, in: rect)), with: .color(.black)) }
        }
        .frame(width: size, height: size)
        .frame(width: 32, height: 20)
        .accessibilityLabel("Grok Bot")
    }
}

// Neon column mark: the one-colour Antigravity logo, drawn white.
struct NeonMark: View {
    var size: CGFloat = 15
    var body: some View {
        Image(nsImage: antigravityImage(size: size, color: false))
            .renderingMode(.template).foregroundStyle(.white)
            .frame(width: size, height: size)
            .frame(width: 18, height: 20)
            .accessibilityLabel("Antigravity")
    }
}

// Codex row mark: the OpenAI blossom logo, drawn white.
struct CodexMark: View {
    var size: CGFloat = 15
    var body: some View {
        Image(nsImage: codexMarkImage(size: size, tint: .white))
            .frame(width: size, height: size)
            .frame(width: 18, height: 20)
            .accessibilityLabel("Codex")
    }
}

// The black shape in the current style. `card` is the grown shape (panel,
// alerts, voice); otherwise the small resting tab or pill.
struct BrimShape: View {
    @ObservedObject var model: QuotaModel
    var width: CGFloat
    var height: CGFloat
    var card: Bool
    var body: some View {
        Group {
            if model.islandStyle {
                RoundedRectangle(cornerRadius: card ? min(22, height / 2) : height / 2, style: .continuous)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: card ? min(22, height / 2) : height / 2, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            } else {
                NotchPanelShape(ear: card ? 10 : 6, radius: card ? 24 : 10).fill(Color.black)
            }
        }
        .frame(width: width, height: height)
        .padding(.top, model.shapeTop)
    }
}

// Black tab that drops out of the notch: flat top with small outward curves
// (ears) where it meets the screen edge, and rounded bottom corners.
struct NotchPanelShape: Shape {
    var ear: CGFloat = 10, radius: CGFloat = 24
    // Lets the corners morph smoothly with the size instead of snapping.
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        let ear = min(ear, rect.height / 2), radius = min(radius, rect.height / 2)
        let left = rect.minX + ear, right = rect.maxX - ear
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: left, y: rect.minY), tangent2End: CGPoint(x: left, y: rect.maxY), radius: ear)
        path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: right, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: ear)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// Usage panel as a wide black tab under the notch. The usage tab stacks one
// row each for Claude (its first window, usually 5 hours), Grok Bot's week,
// Neon and Codex (its first window, usually 5 hours), with % left and a
// reset. Details, not those rows, adds Claude's other limits and activity,
// Grok Bot's share, and Codex's weekly and extra limits. Always dark, so it
// blends into the notch.
struct QuotaPanel: View {
    @ObservedObject var model: QuotaModel
    @ObservedObject var settings: PanelSettingsStore
    @ObservedObject var player: NowPlaying
    @ObservedObject var todoist: Todoist
    @ObservedObject var reminders: Reminders
    @ObservedObject var meetings: CalendarWatch
    let refresh: () -> Void
    let quit: () -> Void
    var heightChanged: (CGFloat) -> Void = { _ in }
    var showSettings: () -> Void = {}
    var close: () -> Void = {}
    // Dynamic Island style: the black shape springs open from the notch's
    // own size to the full panel; the content fades in just after it starts
    // growing and fades out first when closing. The window never resizes
    // during this (its clear parts let clicks through); only the shape moves.
    var body: some View {
        let open = model.expanded
        return ZStack(alignment: .top) {
            BrimShape(model: model, width: open ? model.panelWidth : model.restWidth,
                      height: open ? max(model.contentHeight - model.shapeTop, model.pillHeight) : model.pillHeight, card: open)
            content
                .frame(width: model.panelWidth)
                .opacity(open ? 1 : 0)
                .scaleEffect(open ? 1 : 0.92, anchor: .top)
                .animation(open ? .easeOut(duration: 0.22).delay(0.08) : .easeIn(duration: 0.12), value: open)
                .allowsHitTesting(open)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Clicking the strip behind the notch closes the panel, since the
            // panel can cover the menu bar pill that opened it.
            // Space for the notch only when there is one; without it the tabs
            // sit near the top edge.
            Color.black.opacity(0.001).frame(height: model.islandStyle ? model.shapeTop + 15 : (model.hasNotch ? max(model.topInset - 6, 0) : 12))
                .contentShape(Rectangle()).onTapGesture(perform: close)
            // Tucked close under the notch, with a smaller gap to the content below.
            if let alert = model.compactAlert {
                // Due now, while the panel is open: a banner on top. Click to see tasks.
                Button(action: { model.tab = .tasks; model.compactAlert = nil }) {
                    HStack(spacing: 8) {
                        Image(systemName: "bell.fill").foregroundStyle(Color.yellow).symbolEffect(.bounce, value: alert)
                        Text(alert).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer()
                        Text("Now").font(.system(size: 10)).foregroundStyle(.secondary)
                    }.padding(.horizontal, 12).frame(height: 30)
                        .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).padding(.top, -10).padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if model.settingsOpen {
                HStack(spacing: 6) {
                    Button(action: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { model.settingsOpen = false }
                    }) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.system(size: 9, weight: .semibold))
                            Text("Back")
                        }.padding(.horizontal, 9).frame(height: 20)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }.buttonStyle(.plain)
                    SettingsTabs(selection: $model.settingsTab, voiceAvailable: settings.voiceSupported,
                                 compact: model.islandStyle)
                }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.top, -12).padding(.bottom, -4)
                ScrollView {
                    PanelSettingsView(model: model, tab: model.settingsTab, store: settings, meetings: meetings)
                }
                .scrollIndicators(.hidden)
            } else {
            // Section bar on the left, refresh and settings on the right of the same row.
            HStack(spacing: 6) {
                if BrimFeatures.enabled(.music) || BrimFeatures.enabled(.tasks) || BrimFeatures.enabled(.meetings) {
                    PanelTabs(selection: $model.tab, musicPlaying: player.playing,
                              tasksOverdue: todoist.overdueCount + reminders.tasks.filter { $0.overdue() }.count > 0,
                              showMusic: BrimFeatures.enabled(.music), showTasks: BrimFeatures.enabled(.tasks),
                              showMeetings: BrimFeatures.enabled(.meetings),
                              compact: model.islandStyle)
                }
                if model.tab == .usage {
                    Button(action: { refresh() }) {
                        let icon = Image(systemName: "arrow.triangle.2.circlepath").frame(width: 24, height: 20)
                        if model.expanded && model.loading {
                            // Detach the animation clock as soon as the panel closes or sync finishes.
                            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                                icon.rotationEffect(.degrees(phase * 360))
                            }
                        } else {
                            icon
                        }
                    }
                    .disabled(model.loading).keyboardShortcut("r")
                    .help(model.loading ? "Syncing…" : model.updated.map { "Synced \($0.formatted(date: .omitted, time: .shortened)). Click to refresh." } ?? "Refresh usage")
                    // Claude's other limits, activity, Grok Bot's week and Codex's
                    // weekly and extra limits stay hidden until asked for.
                    Button(action: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { model.showDetails.toggle() }
                    }) {
                        HStack(spacing: 3) {
                            Text("Details")
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                                .rotationEffect(.degrees(model.showDetails ? 180 : 0))
                        }.padding(.horizontal, 9).frame(height: 20)
                            .background(.primary.opacity(model.showDetails ? 0.14 : 0.08), in: Capsule())
                    }.help(model.showDetails ? "Hide details" : "Show details")
                }
                Button(action: showSettings) { Image(systemName: "gearshape").frame(width: 16, height: 20).contentShape(Rectangle().inset(by: -4)) }.help("Settings")
            }
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.top, -12).padding(.bottom, -6)
            if model.tab == .music, BrimFeatures.enabled(.music) { MusicPlayerView(visible: model.expanded, player: player) }
            else if model.tab == .tasks, BrimFeatures.enabled(.tasks) { TasksView(todoist: todoist, reminders: reminders) }
            else if model.tab == .meetings, BrimFeatures.enabled(.meetings) { MeetingsView(meetings: meetings) }
            else { Group {
            VStack(spacing: 9) {
                if let windows = model.snapshot?.groups.first?.windows, !windows.isEmpty {
                    usageRow(
                        name: "Claude",
                        plan: model.snapshot?.plan,
                        window: windows[0],
                        barColor: ClaudeMascot.orange,
                        stale: model.stale,
                        phase: 0
                    ) { ClaudeMascot(unit: 1.05) }
                } else {
                    HStack(spacing: 8) {
                        ClaudeMascot(unit: 1.05).frame(width: 18, alignment: .center)
                        Text("Claude").font(.system(size: 12.5, weight: .semibold))
                        Spacer(minLength: 4)
                        if let error = model.error {
                            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                                .lineLimit(1).truncationMode(.tail)
                        } else if model.snapshot == nil {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Loading…").foregroundStyle(.secondary) }
                        } else {
                            Text("No window").foregroundStyle(.secondary)
                        }
                    }.font(.system(size: 11))
                }
                if let grok = model.grok {
                    usageRow(
                        name: "Grok",
                        plan: grok.plan,
                        window: grok.window,
                        barColor: GrokMark.green,
                        stale: model.grokStale,
                        phase: 1.3
                    ) { GrokMark(size: 13) }
                } else if let error = model.grokError {
                    errorRow(name: "Grok", error: error) { GrokMark(size: 13) }
                }
                if let gemini = model.gemini {
                    usageRow(
                        name: "Gemini",
                        plan: gemini.plan,
                        window: gemini.window,
                        barColor: Color(red: 0.39, green: 0.66, blue: 1.0),
                        stale: model.geminiStale,
                        phase: 2.6
                    ) { NeonMark(size: 13) }
                } else if let error = model.geminiError {
                    errorRow(name: "Gemini", error: error) { NeonMark(size: 13) }
                }
                if let codex = model.codex {
                    usageRow(
                        name: "Codex",
                        plan: codex.plan,
                        window: codex.window,
                        barColor: Color.white.opacity(0.88),
                        stale: model.codexStale,
                        phase: 3.9
                    ) { CodexMark(size: 13) }
                } else if let error = model.codexError {
                    errorRow(name: "Codex", error: error) { CodexMark(size: 13) }
                }
            }
            if model.snapshot != nil, let error = model.error {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.grok != nil, let error = model.grokError, model.grokStale {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.gemini != nil, let error = model.geminiError, model.geminiStale {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.codex != nil, let error = model.codexError, model.codexStale {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.showDetails { infoLine.transition(.opacity) }
            } }
            }
        }
        // Even space on all four sides (the top comes from the strip above).
        .padding(.horizontal, 16).padding(.bottom, 14)
        .fixedSize(horizontal: false, vertical: true)
        .reportsPanelHeight()
        .onPreferenceChange(PanelHeightKey.self) { heightChanged(ceil($0)) }
    }
    private func usageRow<Icon: View>(
        name: String,
        plan: String?,
        window: QuotaWindow,
        barColor: Color,
        stale: Bool,
        phase: Double,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let fillColor: Color = window.remaining <= 10 ? .red : (window.remaining <= 20 ? .orange : barColor)
        let tip = [name, plan, "\(window.label): \(window.remaining)% left", resetPhrase(window)]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                icon().frame(width: 17, height: 14, alignment: .center)
                Text(name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            }.frame(width: 74, alignment: .leading)
            HStack(spacing: 8) {
                UsageDitherLine(reading: window, color: fillColor, active: model.expanded, phase: phase)
                    .frame(maxWidth: .infinity)
                HStack(alignment: .firstTextBaseline, spacing: 2.5) {
                    Text("\(window.remaining)%")
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                    Text("left")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: 56, alignment: .trailing)
                Text(compactReset(window))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 58, alignment: .trailing)
            }
            .opacity(stale ? 0.65 : 1)
        }
        .help(stale ? "\(tip) (stale — refreshing)" : tip)
    }
    private func errorRow<Icon: View>(name: String, error: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                icon().frame(width: 17, height: 14, alignment: .center)
                Text(name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            }.frame(width: 74, alignment: .leading)
            Label(error, systemImage: "exclamationmark.circle")
                .font(.system(size: 11)).foregroundStyle(.orange)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
    }
    // Weekly limits, activity, and optional usage breakdowns.
    private var infoLine: some View {
        let claudeExtra: String? = {
            var parts: [String] = (model.snapshot?.groups.first?.windows.dropFirst() ?? []).map(quotaDetailText)
            parts += (model.snapshot?.groups.dropFirst() ?? []).map { group in
                "\(group.name) " + group.windows.map { "\($0.remaining)% left" }.joined(separator: "/")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }()
        let claudeActivity: String = {
            if let stats = model.insights.stats, !stats.isEmpty {
                return "\(compactCount(stats.today))" + (stats.streak > 0 ? " · \(stats.streak)d streak" : " today")
            }
            return model.insightsLoading || model.insightsUpdated == nil ? "Loading…" : "No activity"
        }()
        let codexExtra: String? = {
            guard let codex = model.codex else { return nil }
            var parts: [String] = (codex.groups.first?.windows.dropFirst() ?? []).map(quotaDetailText)
            parts += codex.groups.dropFirst().map { group in
                "\(group.name) " + group.windows.map { "\($0.remaining)% left" }.joined(separator: "/")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }()
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ClaudeMascot(unit: 0.95).frame(width: 16, height: 12, alignment: .center)
                if let claudeExtra {
                    Text(claudeExtra).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(claudeActivity).font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1)
            }.padding(.vertical, 7)
            if let grok = model.grok {
                Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5)
                HStack(spacing: 6) {
                    GrokMark(size: 11).frame(width: 16, height: 12, alignment: .center)
                    Text(quotaDetailText(grok.window)).font(.system(size: 11)).foregroundStyle(.secondary)
                        .monospacedDigit().lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 6)
                    Text(grok.plan).font(.system(size: 11, weight: .medium)).lineLimit(1)
                }.padding(.vertical, 7).opacity(model.grokStale ? 0.5 : 1)
            }
            if let breakdown = model.grokBreakdown, breakdown.total > 0 {
                Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5)
                HStack(spacing: 6) {
                    GrokMark(size: 11).frame(width: 16, height: 12, alignment: .center)
                    Text("Share \(percentText(breakdown.total))").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer(minLength: 6)
                    Text("You \(percentText(breakdown.you)) · Bot \(percentText(breakdown.botToBot))")
                        .font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1)
                }.padding(.vertical, 7)
            }
            if let codexExtra, let codex = model.codex {
                Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5)
                HStack(spacing: 6) {
                    CodexMark(size: 11).frame(width: 16, height: 12, alignment: .center)
                    Text(codexExtra).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    Spacer(minLength: 6)
                    Text(codex.plan).font(.system(size: 11, weight: .medium)).lineLimit(1)
                }.padding(.vertical, 7)
            }
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private func percentText(_ fraction: Double) -> String {
        let value = fraction * 100
        return value.formatted(.number.precision(.fractionLength(value < 10 ? 0...1 : 0...0))) + "%"
    }
}

final class QuotaHostingView: NSHostingView<QuotaPanel> {
    // Controls should respond to the first click while another app is active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class QuotaWindowPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var onCancel: () -> Void = {}
    override func cancelOperation(_ sender: Any?) { onCancel() }
    // Allow sitting over the menu bar and notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    // --test-meeting must be one flag (hyphen). Quit Brim before relaunching with args.
    private static let islandTestArgs = ["--test-meeting", "--test-meeting-panel", "--test-charging", "--test-claude-back", "--test-alert", "--test-voice"]
    private static var launchesIslandTest: Bool { islandTestArgs.contains { CommandLine.arguments.contains($0) } }

    private var statusItem: NSStatusItem!
    private let panel = QuotaWindowPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var outsideMonitor: Any?
    private var localMonitor: Any?
    private let model = QuotaModel()
    private let player = NowPlaying()
    private let lyrics = Lyrics()
    private var lyricsWatch: [AnyCancellable] = []
    private let todoist = Todoist()
    private let reminders = Reminders()
    private let meetings = CalendarWatch()
    private let power = PowerWatch()
    private var musicPausedForVoice = false
    private lazy var voiceTyping: VoiceTyping = {
        let typing = VoiceTyping(model: model)
        // The voice island takes the notch; small tabs step aside meanwhile.
        typing.willShow = { [weak self] in self?.compact.set(shown: false, on: nil); self?.island.close() }
        typing.didHide = { [weak self] in self?.updateCompact() }
        typing.recording = { [weak self] on in
            guard let self else { return }
            if on, self.player.playing {
                self.musicPausedForVoice = true
                self.player.togglePlayPause()
            } else if !on, self.musicPausedForVoice {
                self.musicPausedForVoice = false
                // A beat later, so the text lands before the music is back.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if !self.player.playing { self.player.togglePlayPause() } }
            }
        }
        return typing
    }()
    private var claudeBackTimer: Timer?
    private var alertCheck = Date()
    private var alerted = Set<String>()
    private lazy var island: AlertIsland = {
        let island = AlertIsland(model: model)
        island.onDone = { [weak self] task in
            if task.source == .reminders { self?.reminders.complete(task) } else { self?.todoist.complete(task) }
        }
        island.onJoin = { [weak self] moment in
            if let url = moment.joinURL { NSWorkspace.shared.open(url) }
            if moment.meetingPhase == .soon, let key = moment.meetingKey { MeetingSettings.markJoined(key) }
        }
        island.onTap = { [weak self] moment in
            if let url = moment.joinURL {
                NSWorkspace.shared.open(url)
                if moment.meetingPhase == .soon, let key = moment.meetingKey { MeetingSettings.markJoined(key) }
                return
            }
            self?.model.tab = moment.task != nil ? .tasks : (moment.meetingKey != nil ? .meetings : .usage)
            self?.showPanel()
        }
        island.onClosed = { [weak self] in self?.updateCompact() }
        return island
    }()
    private var playerWatch: AnyCancellable?
    private let settingsStore = PanelSettingsStore()
    private lazy var compact = NowPlayingCompact(model: model, player: player, lyrics: lyrics) { [weak self] in
        guard let self else { return }
        self.model.tab = self.model.claudeBack != nil ? .usage : .music
        self.showPanel()
    }
    private var contentHeight: CGFloat = 260
    private var lastAttempt: Date?
    private var retryNotBefore: Date?
    private var backoff: TimeInterval = 0
    private var menuBarHiddenForCapture = false
    private var focusObserver: NSObjectProtocol?
    private static let cacheKey = "lastUsage"

    // A menu bar app: only one process. A second launch (Finder, `open`, or CLI) wakes the first.
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard let bundleId = Bundle.main.bundleIdentifier else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .filter { $0.processIdentifier != pid && !$0.isTerminated }
        if others.isEmpty {
            Recovery.start()
            return
        }
        others.sorted { ($0.launchDate ?? .distantFuture) < ($1.launchDate ?? .distantFuture) }.first?
            .activate(options: [.activateIgnoringOtherApps])
        DistributedNotificationCenter.default().post(name: .brimFocusRequest, object: nil)
        exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.image = menuBarImage(remaining: nil, stale: true)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.sendAction(on: [.leftMouseUp])
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // A nonactivating panel must not implicitly hide on app deactivation:
        // AppKit can leave isVisible true even while the panel is hidden.
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        settingsStore.delegate = self
        let host = QuotaHostingView(rootView: QuotaPanel(model: model, settings: settingsStore, player: player, todoist: todoist, reminders: reminders, meetings: meetings, refresh: { [weak self] in self?.refresh(force: true) }, quit: { NSApp.terminate(nil) },
                                                       heightChanged: { [weak self] height in
            guard let self, height > 0, abs(height - self.contentHeight) > 0.5 else { return }
            self.contentHeight = height
            // Animate the black shape to the new height (e.g. details shown).
            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { self.model.contentHeight = height }
            // The window only grows, and only if the content outgrows it.
            if self.panel.isVisible, height + 16 > self.panel.frame.height { self.positionPanel() }
        }, showSettings: { [weak self] in self?.openSettingsInPanel() }, close: { [weak self] in self?.hidePanel() }))
        panel.onCancel = { [weak self] in self?.hidePanel() }
        host.sizingOptions = []
        panel.contentView = host
        CaptureStealth.shared.track(panel)
        CaptureStealth.shared.start()
        focusObserver = DistributedNotificationCenter.default().addObserver(
            forName: .brimFocusRequest, object: nil, queue: .main
        ) { [weak self] _ in
            NSApp.activate(ignoringOtherApps: true)
            self?.restoreTouchBarIfNeeded()
            self?.showPanel()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(modulesDidChange), name: .brimModulesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(captureStealthChanged), name: .brimCaptureStealthChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenCaptureChanged), name: .brimScreenCaptureChanged, object: nil)
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismissIfOutside()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.type == .keyDown && event.keyCode == 53 { self.hidePanel(); return nil }
            // No Edit menu in a menu bar app, so ⌘X/C/V/A/Z go to the text field here.
            if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               let key = event.charactersIgnoringModifiers?.lowercased(),
               let action = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)),
                             "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:"))][key],
               NSApp.sendAction(action, to: nil, from: self) { return nil }
            if event.type != .keyDown { self.dismissIfOutside() }
            return event
        }
        player.start()
        playerWatch = player.$playing.removeDuplicates().combineLatest(model.$compactExpanded.removeDuplicates())
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateCompact() }
            }
        todoist.start()
        // Lyrics follow the song: look them up once the title and length settle.
        lyricsWatch.append(player.$title.combineLatest(player.$duration)
            .debounce(for: .seconds(0.6), scheduler: DispatchQueue.main)
            .sink { [weak self] title, duration in
                guard let self else { return }
                self.lyrics.load(title: title, artist: self.player.artist, duration: duration)
            })
        lyricsWatch.append(lyrics.$lines.combineLatest(lyrics.$plain).receive(on: DispatchQueue.main).sink { [weak self] lines, plain in
            let synced = Lyrics.enabled && !lines.isEmpty, text = Lyrics.enabled && lines.isEmpty && !plain.isEmpty
            guard let self, self.model.lyricsShown != synced || self.model.plainLyricsShown != text else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                self.model.lyricsShown = synced
                self.model.plainLyricsShown = text
            }
        })
        reminders.start()
        power.onBatteryChange = { [weak self] state in self?.usageBar.updateBattery(state) }
        power.onPlugged = { [weak self] state in
            let full = state.minutesToFull.map { " · full in " + ($0 >= 60 ? "\($0 / 60)h \($0 % 60)m" : "\($0)m") } ?? ""
            self?.showMoment(IslandMoment(symbol: "bolt.fill", tint: .green, title: "Charging", subtitle: "\(state.percent)%" + full, sound: "Pop"))
        }
        power.onLow = { [weak self] percent in
            self?.showMoment(IslandMoment(symbol: percent <= 10 ? "battery.0percent" : "battery.25percent", tint: percent <= 10 ? .red : .orange,
                                          title: "Low battery", subtitle: "\(percent)% left · plug in soon", seconds: 6, sound: "Funk"))
        }
        power.start()
        meetings.onSoon = { [weak self] in self?.showMeetingMoment(.meetingSoon($0)) }
        meetings.onNow = { [weak self] in self?.showMeetingMoment(.meetingNow($0)) }
        meetings.start()
        WhisperServer.cleanUpOrphan()
        voiceTyping.start()
        // For trying the island: open Brim with --test-charging or --test-claude-back.
        if CommandLine.arguments.contains("--test-charging") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.hidePanel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.power.onPlugged(PowerWatch.read() ?? .init(percent: 78, onAC: true, charging: true, minutesToFull: 65)) }
            }
        }
        if CommandLine.arguments.contains("--test-claude-back") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.hidePanel()
                self?.model.claudeBack = Date().addingTimeInterval(12 * 60)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.updateCompact() }
            }
        }
        if let index = CommandLine.arguments.firstIndex(of: "--analyze-voice") {
            let path = CommandLine.arguments.dropFirst(index + 1).first
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { VoiceDebug.analyze(path) }
        }
        if CommandLine.arguments.contains("--test-voice") || VoiceTyping.dryRun {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.hidePanel(); self?.voiceTyping.toggle() }
        }
        // For trying the alert: open Brim with --test-alert.
        if CommandLine.arguments.contains("--test-alert") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.hidePanel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self?.showAlert(TodoTask(id: "test", content: "Test alert from Brim", priority: 1, due: Date(), hasTime: true, recurring: false, source: .reminders))
                }
            }
        }
        if CommandLine.arguments.contains("--test-meeting") || CommandLine.arguments.contains("--test-meeting-panel") {
            let panelOpen = CommandLine.arguments.contains("--test-meeting-panel")
            taskLog("meeting test=scheduled panel_open=\(panelOpen)")
            DispatchQueue.main.asyncAfter(deadline: .now() + (panelOpen ? 2.5 : 1.5)) { [weak self] in
                if !panelOpen { self?.forceCollapseForTest() }
                DispatchQueue.main.asyncAfter(deadline: .now() + (panelOpen ? 0 : 0.5)) {
                    let start = Date().addingTimeInterval(8 * 60)
                    let c = MeetingCandidate(key: "test", title: "Daily standup", start: start,
                                             joinURL: URL(string: "https://meet.google.com/abc-defg-hij"))
                    self?.showMeetingMoment(.meetingSoon(c), test: true)
                }
            }
        }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.checkDueAlerts() }
        setUpOpenAtLogin()
        setUpAlerts()
        applyDisplayMode()
        loadCachedUsage()
        loadCachedGrok()
        loadCachedGemini()
        loadCachedCodex()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self?.restoreTouchBarIfNeeded()
                self?.refresh()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.restoreTouchBarIfNeeded() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.restoreTouchBarIfNeeded() }
        }
        refresh()
        if !Self.launchesIslandTest {
            DispatchQueue.main.async { [weak self] in self?.showPanel() }
        }
        Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in self?.refresh() }
    }
    // Open at login uses the system login item for this app. It is turned on
    // once on first launch; afterwards the switch in the panel decides.
    private func setUpOpenAtLogin() {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let key = "openAtLoginConfigured"
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            try? SMAppService.mainApp.register()
        }
        syncOpenAtLogin()
    }
    private func syncOpenAtLogin() {
        let status = SMAppService.mainApp.status
        model.openAtLogin = status == .enabled || status == .requiresApproval
    }
    private func openSettingsInPanel() {
        if !(panel.isVisible && model.expanded) { showPanel() }
        settingsStore.refresh()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
            model.settingsOpen = true
            model.settingsTab = .general
            model.showDetails = false
        }
    }
    private func setLyricsEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Lyrics.showKey)
        if on { lyrics.load(title: player.title, artist: player.artist, duration: player.duration) }
        else { lyrics.clear() }
    }
    private func setUsageAlertsEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.alertsKey)
        setUpAlerts()
        if on, let snapshot = model.snapshot { checkAlerts(snapshot) }
        if on, let grok = model.grok { checkAlerts([grok.window], service: "Grok Bot", prefix: "grok-") }
        if on, let gemini = model.gemini { checkAlerts([gemini.window], service: "Neon", prefix: "gemini-") }
        if on, let codex = model.codex { checkAlerts(codex.groups.flatMap(\.windows), service: "Codex", prefix: "codex-") }
    }
    @objc private func modulesDidChange() {
        normalizePanelTab()
        if !BrimFeatures.enabled(.tasks), !BrimFeatures.enabled(.meetings) { island.close() }
        else if island.island.moment?.task != nil, !BrimFeatures.enabled(.tasks) { island.close() }
        else if island.island.moment?.meetingKey != nil, !BrimFeatures.enabled(.meetings) { island.close() }
        meetings.start()
        updateMenuBar()
        updateCompact()
    }
    @objc private func captureStealthChanged() {
        CaptureStealth.shared.applyAll()
        CaptureStealth.shared.start()
        applyScreenShareStealth()
    }
    @objc private func screenCaptureChanged() { applyScreenShareStealth() }
    private func normalizePanelTab() {
        if model.tab == .music, !BrimFeatures.enabled(.music) { model.tab = .usage }
        if model.tab == .tasks, !BrimFeatures.enabled(.tasks) { model.tab = .usage }
        if model.tab == .meetings, !BrimFeatures.enabled(.meetings) { model.tab = .usage }
    }
    private func applyScreenShareStealth() {
        let shared = CaptureStealth.shared.screenIsShared
        if BrimFeatures.hideWhileShared, shared {
            if panel.isVisible { hidePanel() }
            compact.set(shown: false, on: nil)
            island.close()
            if BrimFeatures.hideMenuBarWhileShared, !showInTouchBar, statusItem.isVisible {
                statusItem.isVisible = false
                menuBarHiddenForCapture = true
            }
            return
        }
        if menuBarHiddenForCapture {
            statusItem.isVisible = true
            menuBarHiddenForCapture = false
            applyDisplayMode()
        }
        if !shared { updateCompact() }
    }
    private func applyIslandStyle(_ island: Bool) {
        UserDefaults.standard.set(island ? "island" : "notch", forKey: QuotaModel.styleKey)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { model.islandStyle = island }
        if panel.isVisible { positionPanel() }
    }
    // Where usage shows: the menu bar (default) or the whole Touch Bar.
    private static let displayKey = "showIn"
    private static let touchBarDotsKey = "touchBarShowDots"
    private var display: String { UserDefaults.standard.string(forKey: Self.displayKey) ?? "menuBar" }
    private var showInTouchBar: Bool { display.hasPrefix("touchBar") && PrivateTouchBar.isAvailable }
    private lazy var usageBar = UsageTouchBar(open: { [weak self] in self?.togglePopover() })
    private func applyDisplayMode() {
        statusItem.isVisible = !showInTouchBar
        usageBar.showDots = touchBarDots
        usageBar.simple = display == "touchBarSimple"
        if showInTouchBar { usageBar.show() } else { usageBar.hide() }
        updateMenuBar()
    }
    private func restoreTouchBarIfNeeded() {
        guard showInTouchBar else { return }
        usageBar.ensurePresented()
    }
    private func setDisplay(_ value: String) {
        UserDefaults.standard.set(value, forKey: Self.displayKey)
        applyDisplayMode()
        if panel.isVisible { positionPanel() }
    }
    private static let hideMenuBarIconsKey = "hideMenuBarIcons"
    private var menuBarIconsHidden: Bool { UserDefaults.standard.bool(forKey: Self.hideMenuBarIconsKey) }
    private func setHideMenuBarIconsEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.hideMenuBarIconsKey)
        updateMenuBar()
    }
    private static let menuBarNumberStyleKey = "menuBarNumberStyle"
    private var menuBarNumberStyleValue: String {
        UserDefaults.standard.string(forKey: Self.menuBarNumberStyleKey) == "roman" ? "roman" : "standard"
    }
    private func setMenuBarNumberStyleValue(_ style: String) {
        UserDefaults.standard.set(style, forKey: Self.menuBarNumberStyleKey)
        updateMenuBar()
    }
    // Alerts are on by default; the choice is kept in preferences.
    private static let alertsKey = "usageAlerts", sentAlertsKey = "sentAlerts"
    private var alertsEnabled: Bool { UserDefaults.standard.object(forKey: Self.alertsKey) as? Bool ?? true }
    private var canNotify: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    private func setUpAlerts() {
        guard canNotify else { return }
        UNUserNotificationCenter.current().delegate = self
        if alertsEnabled { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }
    private func checkAlerts(_ snapshot: QuotaSnapshot) { checkAlerts(snapshot.groups.flatMap(\.windows), service: "Claude", prefix: "") }
    // prefix keeps each service's periods apart (Claude and Grok Bot both have weekly windows).
    private func checkAlerts(_ windows: [QuotaWindow], service: String, prefix: String) {
        guard alertsEnabled, canNotify else { return }
        var sent = UserDefaults.standard.dictionary(forKey: Self.sentAlertsKey) as? [String: Int] ?? [:]
        let mine = sent.filter {
            prefix.isEmpty ? (!$0.key.hasPrefix("grok-") && !$0.key.hasPrefix("gemini-") && !$0.key.hasPrefix("codex-")) : $0.key.hasPrefix(prefix)
        }
            .reduce(into: [String: Int]()) { $0[String($1.key.dropFirst(prefix.count))] = $1.value }
        for alert in dueAlerts(windows, sent: mine) {
            sent[prefix + alert.key] = alert.threshold
            let text = alertText(alert.window, service: service)
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(prefix)\(alert.key)-\(alert.threshold)", content: content, trigger: nil))
        }
        // Forget periods that reset more than 8 days ago.
        let oldest = Int(Date().addingTimeInterval(-8 * 86400).timeIntervalSince1970 / 600)
        sent = sent.filter { Int($0.key.split(separator: "-").last ?? "") ?? 0 >= oldest }
        UserDefaults.standard.set(sent, forKey: Self.sentAlertsKey)
    }
    // Show banners even though the app counts as frontmost while the panel is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
    private func applyOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            model.error = "Could not change Open at login. Check System Settings → General → Login Items."
        }
        syncOpenAtLogin()
    }
    // The background Whisper server goes away with Brim.
    func applicationWillTerminate(_ notification: Notification) {
        if let focusObserver { DistributedNotificationCenter.default().removeObserver(focusObserver) }
        WhisperServer.stop()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }
    private func showPanel() {
        normalizePanelTab()
        if !panel.isVisible {
            var instant = Transaction(); instant.disablesAnimations = true
            withTransaction(instant) { model.expanded = false }
        }
        positionPanel()
        compact.set(shown: false, on: nil)
        if !panel.isVisible || !model.expanded {
            panel.contentView?.isHidden = false
            panel.makeKeyAndOrderFront(nil)
            panel.displayIfNeeded()
            // Next pass, so the closed shape is drawn first and the spring has a start.
            DispatchQueue.main.async { [weak self] in
                withAnimation(.spring(response: 0.45, dampingFraction: 0.74)) { self?.model.expanded = true }
            }
        }
        todoist.refresh(ifOlderThan: 60)
        reminders.refresh()
        // Opening the panel only re-checks when the last check is over a minute old.
        if lastAttempt.map({ Date().timeIntervalSince($0) > 60 }) ?? true { refresh() }
    }
    private var statusButtonFrame: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
    private func dismissIfOutside() {
        guard panel.isVisible else { return }
        let point = NSEvent.mouseLocation
        // Status-item events can be routed through a system window, so compare
        // screen coordinates instead of relying on NSEvent.window identity.
        guard shouldDismissQuotaPanel(at: point, panelFrame: panelVisibleFrame, statusFrame: statusButtonFrame) else { return }
        hidePanel()
    }
    // The window is padded for the spring; clicks in that clear margin count as outside.
    private var panelVisibleFrame: NSRect {
        let frame = panel.frame
        return NSRect(x: frame.midX - model.panelWidth / 2, y: frame.maxY - model.contentHeight, width: model.panelWidth, height: model.contentHeight)
    }
    // Shrinks back into the notch, then hides the window.
    private func hidePanel() {
        guard panel.isVisible, model.expanded else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 1)) { model.expanded = false; model.settingsOpen = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.model.expanded else { return }
            self.panel.orderOut(nil)
            self.panel.contentView?.isHidden = true
            self.updateCompact()
        }
    }

    // Island test flags: hide the panel without waiting on the open animation.
    private func forceCollapseForTest() {
        var instant = Transaction(); instant.disablesAnimations = true
        withTransaction(instant) { model.expanded = false; model.settingsOpen = false }
        panel.orderOut(nil)
        compact.set(shown: false, on: nil)
    }
    @objc private func screenChanged() { if panel.isVisible { positionPanel() } }
    private func positionPanel() {
        // A hidden menu bar or a crowded notch can leave the status item without
        // an on-screen window. Opening from Finder must still show the panel.
        let anchorFrame = statusButtonFrame
        guard let screen = anchorFrame.flatMap({ anchor in
            NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }
        }) ?? NSScreen.main else { return }
        updateMetrics(for: screen)
        // Tall enough for the panel with details, so it never resizes mid-animation.
        let maxWidth: CGFloat = 400
        let frame = quotaPanelFrame(screenFrame: screen.frame, height: max(contentHeight, 400), maxWidth: maxWidth)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
    private func updateMetrics(for screen: NSScreen) {
        // Notch height, or the menu bar's height on screens without a notch.
        let inset = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : screen.frame.maxY - screen.visibleFrame.maxY
        if model.topInset != inset { model.topInset = inset }
        var notch: CGFloat = 0
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea { notch = screen.frame.width - left.width - right.width }
        // No notch (e.g. Touch Bar MacBooks): a small gap, so the panel opens
        // from a point and the music tab is a short pill.
        if notch <= 0 { notch = 24 }
        if model.notchWidth != notch { model.notchWidth = notch }
        let maxWidth: CGFloat = 400
        let width = min(maxWidth, screen.frame.width - 44)
        if model.panelWidth != width { model.panelWidth = width }
    }
    // A task or reminder with a time pops out of the notch when it is due,
    // for 8 seconds (or until clicked). Only times passed since the last
    // check count, so nothing old fires at launch.
    private func checkDueAlerts() {
        guard BrimFeatures.enabled(.tasks) else { return }
        let now = Date(), since = alertCheck
        alertCheck = now
        let due = (todoist.tasks + reminders.tasks).filter { task in
            guard task.hasTime, let date = task.due else { return false }
            return date > since && date <= now && !alerted.contains("\(task.id)@\(date.timeIntervalSince1970)")
        }
        guard let task = due.first, let date = task.due else { return }
        taskLog("alert due=\(date.formatted(date: .omitted, time: .shortened)) source=\(task.source)")
        alerted.insert("\(task.id)@\(date.timeIntervalSince1970)")
        showAlert(task)
    }
    // Panel open: a banner inside it. Otherwise the island grows from the notch.
    private func showAlert(_ task: TodoTask) {
        if panel.isVisible && model.expanded {
            NSSound(named: "Glass")?.play()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { model.compactAlert = task.content }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                withAnimation(.spring(response: 0.3, dampingFraction: 1)) { self?.model.compactAlert = nil }
            }
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        updateMetrics(for: screen)
        compact.set(shown: false, on: nil)
        island.show(.due(task), on: screen, topInset: model.topInset)
    }
    // Short system moments (charging, low battery, Claude back) use the same
    // island; skipped while the panel is open.
    private func showMoment(_ moment: IslandMoment) {
        guard BrimFeatures.enabled(.systemMoments) else { return }
        guard !(panel.isVisible && model.expanded), !(island.isShowing && island.island.moment?.task != nil),
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        updateMetrics(for: screen)
        compact.set(shown: false, on: nil)
        island.show(moment, on: screen, topInset: model.topInset)
    }

    // Meetings can show while the usage panel is open (unlike charging). Music can keep playing.
    private func showMeetingMoment(_ moment: IslandMoment, test: Bool = false) {
        guard test || BrimFeatures.enabled(.meetings) else {
            taskLog("meeting show=blocked module_off")
            return
        }
        if island.isShowing, island.island.moment?.meetingKey == moment.meetingKey,
           island.island.moment?.meetingPhase == moment.meetingPhase { return }
        guard !(island.isShowing && island.island.moment?.task != nil), test || !voiceTyping.active,
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else {
            taskLog("meeting show=blocked other")
            return
        }
        if test { taskLog("meeting show=test panel=\(panel.isVisible && model.expanded)") }
        updateMetrics(for: screen)
        // Hide the music compact chip only while the meeting island is up; playback continues.
        compact.set(shown: false, on: nil)
        island.show(moment, on: screen, topInset: model.topInset)
        if let key = moment.meetingKey, let phase = moment.meetingPhase {
            MeetingSettings.markFired(key, phase: phase)
        }
    }
    // Claude's limit used up: count down to when it comes back, then say so.
    // Uses the latest reset among the used-up windows (5 hours or weekly).
    private func updateClaudeBack() {
        let windows = model.snapshot?.groups.first?.windows ?? []
        let back = windows.filter { $0.remaining <= 0 }.compactMap(\.reset).filter { $0 > Date() }.max()
        guard back != model.claudeBack else { return }
        model.claudeBack = back
        claudeBackTimer?.invalidate()
        if let back {
            claudeBackTimer = Timer.scheduledTimer(withTimeInterval: max(back.timeIntervalSinceNow, 1), repeats: false) { [weak self] _ in
                guard let self else { return }
                self.model.claudeBack = nil
                self.updateCompact()
                self.showMoment(IslandMoment(symbol: "sparkles", tint: Color(red: 0.85, green: 0.47, blue: 0.34), title: "Claude is back",
                                             subtitle: "Your limit has reset", seconds: 6, sound: "Hero"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.refresh(force: true) }
            }
        }
        updateCompact()
    }
    // Shows the small tab while the panel is closed and no alert is showing:
    // Claude's countdown while its limit is used up, else the song.
    private func updateCompact() {
        // While the hover player is open it stays, even when the music
        // pauses or the track changes; it hides once the pointer leaves.
        let musicWanted = BrimFeatures.enabled(.music) && BrimFeatures.showCompactMusic && (player.playing || model.compactExpanded)
        let claudeWanted = BrimFeatures.enabled(.systemMoments) && model.claudeBack != nil
        let sharing = BrimFeatures.hideWhileShared && CaptureStealth.shared.screenIsShared
        let wanted = (musicWanted || claudeWanted) && !sharing && !island.isShowing && !voiceTyping.active && !(panel.isVisible && model.expanded)
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        if wanted { updateMetrics(for: screen) }
        compact.set(shown: wanted, on: screen)
    }
    @objc private func togglePopover() {
        if panel.isVisible && model.expanded { hidePanel() }
        else { showPanel() }
    }
    private func showUsage(_ snapshot: QuotaSnapshot, stale: Bool) { updateMenuBar() }
    // Claude pill first. Grok Bot, Neon and Codex pills are added once that usage is known.
    private func updateMenuBar() {
        guard !menuBarHiddenForCapture else { return }
        if !BrimFeatures.enabled(.menuBarUsage), !showInTouchBar {
            statusItem.button?.image = menuBarImage(remaining: nil, stale: true)
            statusItem.button?.setAccessibilityLabel("Brim")
            statusItem.button?.toolTip = "Open Brim"
            return
        }
        let showIcons = !menuBarIconsHidden
        let useRoman = menuBarIconsHidden && menuBarNumberStyleValue == "roman"
        let claude = model.snapshot?.menuRemaining
        // One-colour logos in a template image, so macOS draws the whole
        // indicator in the menu bar's own colour, like its system icons.
        var rings = [MenuRing(remaining: claude, stale: model.stale || claude == nil, logo: showIcons ? claudeMascotImage(height: 8.5, template: true) : nil, roman: useRoman)]
        var labels = [claude.map { "Claude, \($0) percent left in 5 hours" } ?? "Claude usage"]
        var tips = [model.error ?? ("Claude · " + (model.snapshot?.groups.flatMap { group in group.windows.map { "\($0.label): \($0.remaining)% left" } }.joined(separator: ", ") ?? "no data"))]
        if let grok = model.grok {
            rings.append(MenuRing(remaining: grok.window.remaining, stale: grokStale, logo: showIcons ? grokMarkImage(size: 11) : nil, roman: useRoman))
            labels.append("Grok Bot, \(grok.window.remaining) percent left this week")
            tips.append(model.grokError.flatMap { grokStale ? $0 : nil } ?? "Grok Bot · Weekly: \(grok.window.remaining)% left. \(resetPhrase(grok.window)).")
        }
        if let gemini = model.gemini {
            rings.append(MenuRing(remaining: gemini.window.remaining, stale: geminiStale, logo: showIcons ? antigravityImage(size: 12, color: false) : nil, roman: useRoman))
            labels.append("Neon, \(gemini.window.remaining) percent left")
            tips.append(model.geminiError.flatMap { geminiStale ? $0 : nil } ?? "Neon · \(gemini.window.label): \(gemini.window.remaining)% left. \(resetPhrase(gemini.window)).")
        }
        if let codex = model.codex {
            rings.append(MenuRing(remaining: codex.window.remaining, stale: codexStale, logo: showIcons ? codexMarkImage(size: 12) : nil, roman: useRoman))
            labels.append("Codex, \(codex.window.remaining) percent left")
            let summary = codex.groups.flatMap { group in group.windows.map { "\($0.label): \($0.remaining)% left" } }.joined(separator: ", ")
            tips.append(model.codexError.flatMap { codexStale ? $0 : nil } ?? "Codex · \(summary)")
        }
        statusItem.button?.image = menuBarImage(rings: rings)
        if showInTouchBar {
            usageBar.update(claude: model.snapshot?.groups.first?.windows.first, claudeStale: model.stale || claude == nil,
                            grok: model.grokError != nil && grokStale ? nil : model.grok?.window, grokStale: grokStale,
                            gemini: model.gemini?.window, geminiStale: geminiStale,
                            codex: model.codex?.window, codexStale: codexStale)
        }
        statusItem.button?.setAccessibilityLabel(labels.joined(separator: "; "))
        statusItem.button?.toolTip = tips.joined(separator: "\n")
    }
    // Shows a usage response and remembers it (usage numbers only, never the
    // login) so a restart shows numbers right away.
    private func apply(json data: Data, date: Date, plan: String) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let snapshot = QuotaSnapshot.parse(json, plan: plan)
        guard !snapshot.groups[0].windows.isEmpty else { return }
        model.snapshot = snapshot
        updateClaudeBack()
        model.updated = date
        model.error = nil
        model.stale = false
        UserDefaults.standard.set(["json": data, "plan": plan, "date": date], forKey: Self.cacheKey)
        showUsage(snapshot, stale: false)
        checkAlerts(snapshot)
        if panel.isVisible { positionPanel() }
    }
    private func loadCachedUsage() {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.cacheKey),
              let data = saved["json"] as? Data, let date = saved["date"] as? Date else { return }
        apply(json: data, date: date, plan: saved["plan"] as? String ?? "Claude")
    }
    // Claude Code keeps its own copy of the same usage response in
    // ~/.claude.json (cachedUsageUtilization). Reading it costs no request.
    private static func readClaudeCodeUsage() -> (json: Data, date: Date)? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cached = root["cachedUsageUtilization"] as? [String: Any],
              let usage = cached["utilization"] as? [String: Any],
              let fetched = (cached["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let json = try? JSONSerialization.data(withJSONObject: usage) else { return nil }
        return (json, Date(timeIntervalSince1970: fetched / 1000))
    }
    private var currentPlan: String { (try? Self.readClaudeLogin().plan) ?? model.snapshot?.plan ?? "Claude" }
    private func refresh(force: Bool = false) {
        // Opening the panel and waking can coincide with a scheduled refresh.
        if force || Date().timeIntervalSince(model.insightsUpdated ?? .distantPast) >= 60 {
            refreshInsights()
        }
        refreshGrok(force: force)
        refreshGemini(force: force)
        refreshCodex(force: force)
        guard !model.loading else { return }
        // 1. Newer numbers from Claude Code's own copy: free, no request.
        if let local = Self.readClaudeCodeUsage(), local.date > (model.updated ?? .distantPast) {
            apply(json: local.json, date: local.date, plan: currentPlan)
        }
        // 2. Ask Claude only when the newest numbers are over 5 minutes old.
        let age = model.updated.map { Date().timeIntervalSince($0) } ?? .infinity
        if age < 300 && !force { return }
        if let wait = retryNotBefore, wait > Date() {
            if age > 1800 { markStale("Claude limits how often usage can be checked. Next check at \(wait.formatted(date: .omitted, time: .shortened)).") }
            return
        }
        model.loading = true
        lastAttempt = Date()
        Task { @MainActor [weak self] in
            let result = await Self.fetchQuota()
            guard let self else { return }
            self.model.loading = false
            switch result {
            case .success(let usage):
                self.backoff = 0
                self.retryNotBefore = nil
                self.apply(json: usage.json, date: Date(), plan: usage.snapshot.plan)
            case .failure(let error):
                var message = error.localizedDescription
                if let limited = error as? RateLimited {
                    self.backoff = nextBackoff(previous: self.backoff, retryAfter: limited.retryAfter)
                    let wait = Date().addingTimeInterval(self.backoff)
                    self.retryNotBefore = wait
                    message = "Claude limits how often usage can be checked. Next check at \(wait.formatted(date: .omitted, time: .shortened))."
                }
                // Numbers under 30 minutes old are still shown normally.
                let age = self.model.updated.map { Date().timeIntervalSince($0) } ?? .infinity
                if age > 1800 || error is RateLimited == false { self.markStale(message) }
            }
        }
    }
    // Keep the last numbers, faded, so the bar never goes blank.
    private func markStale(_ message: String) {
        model.error = message
        model.stale = true
        updateMenuBar()
    }
    // Grok Bot, Neon and Codex: numbers older than 30 minutes are shown faded.
    private static let grokCacheKey = "lastGrokUsage"
    private static let geminiCacheKey = "lastGeminiUsage"
    private static let codexCacheKey = "lastCodexUsage"
    private var grokStale: Bool { model.grokStale }
    private var geminiStale: Bool { model.geminiStale }
    private var codexStale: Bool { model.codexStale }
    // Usage numbers only are kept (never the login), so a restart shows them.
    private func applyGrok(json data: Data, breakdown: Data?, date: Date) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = GrokUsage.parse(json) else { return }
        model.grok = usage
        model.grokUpdated = date
        model.grokError = nil
        var cache: [String: Any] = ["date": date]
        let kept = json.filter { ["usagePercent", "nextResetTimestampUtc", "grokPlanLabel", "cursorPlanName", "currentPeriodStart"].contains($0.key) }
        cache["json"] = try? JSONSerialization.data(withJSONObject: kept)
        model.grokBreakdown = nil
        if let breakdown, let parsed = (try? JSONSerialization.jsonObject(with: breakdown) as? [String: Any]).flatMap({ GrokBreakdown.parse($0) }) {
            model.grokBreakdown = parsed
            cache["breakdown"] = breakdown
        }
        UserDefaults.standard.set(cache, forKey: Self.grokCacheKey)
        updateMenuBar()
        checkAlerts([usage.window], service: "Grok Bot", prefix: "grok-")
        if panel.isVisible { positionPanel() }
    }
    private func loadCachedGrok() {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.grokCacheKey),
              let data = saved["json"] as? Data, let date = saved["date"] as? Date else { return }
        applyGrok(json: data, breakdown: saved["breakdown"] as? Data, date: date)
    }
    private func refreshGrok(force: Bool) {
        guard !model.grokLoading else { return }
        let age = model.grokUpdated.map { Date().timeIntervalSince($0) } ?? .infinity
        if age < 300 && !force { return }
        model.grokLoading = true
        Task { @MainActor [weak self] in
            let result = await Self.fetchGrok()
            guard let self else { return }
            self.model.grokLoading = false
            switch result {
            case .success(let data): self.applyGrok(json: data.status, breakdown: data.breakdown, date: Date())
            case .failure(let error):
                self.model.grokError = error.localizedDescription
                self.updateMenuBar()
            }
        }
    }
    // New Grok Bot sign-ins can leave the legacy Cursor login unchanged.
    // Let Grok manage its own session when the dashboard rejects that login.
    private static func grokCLIStatus() async throws -> Data {
        try await Task.detached(priority: .utility) {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let paths = [home + "/.local/bin/grok", home + "/.grok/bin/grok",
                         "/opt/homebrew/bin/grok", "/usr/local/bin/grok"]
            guard let path = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
                throw failure("Grok login unavailable. Install the Grok CLI or reconnect Cursor.")
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = ["usage", "--json"]
            let output = Pipe()
            process.standardOutput = output
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
                if process.isRunning { process.terminate() }
            }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw failure("Grok usage unavailable. Check your login with grok usage --json.")
            }
            guard let status = GrokUsage.weeklyStatus(fromCLI: data) else {
                throw failure("Grok did not return a weekly usage reading.")
            }
            return status
        }.value
    }
    private static func readGrokToken() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "cursor-access-token", "-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { throw failure("Open Grok Bot to sign in.") }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw failure("Open Grok Bot to sign in.")
        }
        return token
    }
    private static func grokRequest(_ method: String, token: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/\(method)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        return request
    }
    private static func fetchGrok() async -> Result<(status: Data, breakdown: Data?), Error> {
        do {
            guard let token = try? readGrokToken() else {
                return .success((try await grokCLIStatus(), nil))
            }
            // The split by source is extra; the weekly number works without it.
            async let split = try? URLSession.shared.data(for: grokRequest("GetGrokBotUsageBreakdown", token: token))
            let (data, response) = try await URLSession.shared.data(for: grokRequest("GetSandUsageStatus", token: token))
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: break
            case 401, 403: return .success((try await grokCLIStatus(), nil))
            default: throw failure("Could not refresh Grok Bot usage. Try again shortly.")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  GrokUsage.parse(json) != nil else { throw failure("Could not read Grok Bot usage.") }
            let breakdown = await split
            return .success((data, (breakdown?.1 as? HTTPURLResponse)?.statusCode == 200 ? breakdown?.0 : nil))
        } catch { return .failure(error) }
    }
    // Neon (Gemini 4) shares the Antigravity Google login in Keychain service
    // `gemini` / account `antigravity`. Access tokens last ~1 hour; Brim
    // refreshes them with Antigravity's OAuth client and writes the new
    // access token back (refresh token unchanged).
    private static let antigravityClientId = "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com"
    private static let antigravityClientSecret = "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"

    private func applyGemini(json data: Data, date: Date) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = GeminiUsage.parse(json) else { return }
        model.gemini = usage
        model.geminiUpdated = date
        model.geminiError = nil
        // Cache only the Neon bucket (usage numbers, never the login).
        var kept: [String: Any] = [:]
        if let buckets = json["buckets"] as? [[String: Any]], let bucket = GeminiUsage.pickBucket(buckets) {
            var row: [String: Any] = [:]
            for key in ["modelId", "remainingFraction", "resetTime", "tokenType"] {
                if let value = bucket[key] { row[key] = value }
            }
            kept["buckets"] = [row]
        }
        if let plan = json["brimPlan"] as? String { kept["brimPlan"] = plan }
        let cached = (try? JSONSerialization.data(withJSONObject: kept)) ?? data
        UserDefaults.standard.set(["json": cached, "date": date], forKey: Self.geminiCacheKey)
        updateMenuBar()
        checkAlerts([usage.window], service: "Neon", prefix: "gemini-")
        if panel.isVisible { positionPanel() }
    }
    private func loadCachedGemini() {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.geminiCacheKey),
              let data = saved["json"] as? Data, let date = saved["date"] as? Date else { return }
        applyGemini(json: data, date: date)
    }
    private func refreshGemini(force: Bool) {
        guard !model.geminiLoading else { return }
        let age = model.geminiUpdated.map { Date().timeIntervalSince($0) } ?? .infinity
        if age < 300 && !force { return }
        model.geminiLoading = true
        Task { @MainActor [weak self] in
            let result = await Self.fetchGemini()
            guard let self else { return }
            self.model.geminiLoading = false
            switch result {
            case .success(let data): self.applyGemini(json: data, date: Date())
            case .failure(let error):
                self.model.geminiError = error.localizedDescription
                self.updateMenuBar()
            }
        }
    }
    private struct GeminiSession {
        var account: String
        var blob: [String: Any]
        var access: String?
        var refresh: String?
        var expiry: Date?
        var canRefresh: Bool { account == "antigravity" }
        var needsRefresh: Bool {
            guard let access, !access.isEmpty else { return true }
            // Refresh a minute early so a slow quota call doesn't race expiry.
            guard let expiry else { return false }
            return expiry.timeIntervalSinceNow < 60
        }
    }
    private static func readGeminiKeychain(account: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "gemini", "-a", account, "-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }
    private static func readGeminiSession() throws -> GeminiSession {
        // Antigravity migrated its Keychain account from `antigravity` to `antigravity-unified`.
        guard let found = ["antigravity", "antigravity-unified"].lazy.compactMap({ account in
            readGeminiKeychain(account: account).map { (account, $0) }
        }).first else {
            throw failure("Open Antigravity or T3 with Gemini to sign in.")
        }
        let (account, raw) = found
        // Antigravity stores go-keyring-base64:<json with token.access_token>.
        let payload: Data
        if raw.hasPrefix("go-keyring-base64:"), let decoded = Data(base64Encoded: String(raw.dropFirst("go-keyring-base64:".count))) {
            payload = decoded
        } else if let direct = raw.data(using: .utf8) {
            payload = direct
        } else {
            throw failure("Open Antigravity or T3 with Gemini to sign in.")
        }
        guard let json = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            throw failure("Open Antigravity or T3 with Gemini to sign in.")
        }
        let nested = json["token"] as? [String: Any]
        let access = (nested?["access_token"] as? String) ?? (json["access_token"] as? String)
        let refresh = (nested?["refresh_token"] as? String) ?? (json["refresh_token"] as? String)
        let expiryRaw = (nested?["expiry"] as? String) ?? (json["expiry"] as? String)
        return GeminiSession(account: account, blob: json, access: access, refresh: refresh, expiry: parseClaudeDate(expiryRaw) ?? parseGeminiExpiry(expiryRaw))
    }
    // Antigravity writes expiries like 2026-11-27T11:07:57.697144+07:00.
    private static func parseGeminiExpiry(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
    private static func geminiAccessToken() async throws -> (token: String, session: GeminiSession) {
        let session = try readGeminiSession()
        if let access = session.access, !session.needsRefresh { return (access, session) }
        if session.canRefresh { return (try await refreshGeminiAccess(session), session) }
        if let access = session.access, !access.isEmpty { return (access, session) }
        throw failure("Gemini session expired. Open Antigravity or T3 with Gemini to sign in again.")
    }
    private static func refreshGeminiAccess(_ session: GeminiSession) async throws -> String {
        guard let refresh = session.refresh, !refresh.isEmpty else {
            throw failure("Gemini session expired. Open Antigravity or T3 with Gemini to sign in again.")
        }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form: [(String, String)] = [
            ("client_id", antigravityClientId),
            ("client_secret", antigravityClientSecret),
            ("refresh_token", refresh),
            ("grant_type", "refresh_token")
        ]
        request.httpBody = form.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String, !access.isEmpty else {
            throw failure("Gemini session expired. Open Antigravity or T3 with Gemini to sign in again.")
        }
        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        // Keep Antigravity's Keychain blob shape so T3 can keep using it.
        var blob = session.blob
        var token = (blob["token"] as? [String: Any]) ?? [:]
        token["access_token"] = access
        token["expires_in"] = Int(expiresIn)
        token["expiry"] = geminiExpiryString(Date().addingTimeInterval(expiresIn))
        if let type = json["token_type"] as? String { token["token_type"] = type }
        // Google may omit refresh_token on refresh; keep the existing one.
        if token["refresh_token"] == nil { token["refresh_token"] = refresh }
        blob["token"] = token
        writeGeminiSession(blob)
        return access
    }
    private static func geminiExpiryString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
    private static func writeGeminiSession(_ blob: [String: Any]) {
        guard let payload = try? JSONSerialization.data(withJSONObject: blob) else { return }
        let raw = "go-keyring-base64:" + payload.base64EncodedString()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        // -U updates the existing item Antigravity created; no extra prompt.
        process.arguments = ["add-generic-password", "-U", "-s", "gemini", "-a", "antigravity", "-w", raw]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        _ = try? process.run()
        process.waitUntilExit()
    }
    // Plan from loadCodeAssist: paidTier "Google AI Pro" shows as "Pro";
    // without a paid tier the badge stays "Gemini".
    private static func fetchGeminiPlan(token: String) async -> String? {
        var request = URLRequest(url: URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = Data(#"{"metadata":{"ideType":"ANTIGRAVITY","pluginType":"GEMINI"}}"#.utf8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("antigravity", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = (json["paidTier"] as? [String: Any])?["name"] as? String, !name.isEmpty else { return nil }
        let short = name.replacingOccurrences(of: "Google AI ", with: "")
        return short.isEmpty ? name : short
    }
    private static func fetchGeminiModelsFallback(token: String) async -> [String: Any]? {
        var request = URLRequest(url: URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("antigravity", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [String: [String: Any]] else { return nil }
        let buckets: [[String: Any]] = models.compactMap { modelId, info in
            guard let quota = info["quotaInfo"] as? [String: Any],
                  let remaining = quota["remainingFraction"] else { return nil }
            var bucket: [String: Any] = ["modelId": modelId, "remainingFraction": remaining]
            if let reset = quota["resetTime"] { bucket["resetTime"] = reset }
            return bucket
        }
        let payload: [String: Any] = ["buckets": buckets]
        return GeminiUsage.parse(payload) != nil ? payload : nil
    }
    private static func fetchGemini() async -> Result<Data, Error> {
        do {
            let auth = try await geminiAccessToken()
            var token = auth.token
            let session = auth.session
            var request = URLRequest(url: URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.httpBody = Data("{}".utf8)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Without this UA the quota API returns 403 (no valid license).
            request.setValue("antigravity", forHTTPHeaderField: "User-Agent")
            var (data, response) = try await URLSession.shared.data(for: request)
            var status = (response as? HTTPURLResponse)?.statusCode
            // Access token can still be rejected; force one refresh and retry for legacy sessions.
            if (status == 401 || status == 403), session.canRefresh {
                let latest = try readGeminiSession()
                if latest.canRefresh {
                    token = try await refreshGeminiAccess(latest)
                    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    (data, response) = try await URLSession.shared.data(for: request)
                    status = (response as? HTTPURLResponse)?.statusCode
                }
            }
            var json: [String: Any]
            if status == 200,
               let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               GeminiUsage.parse(parsed) != nil {
                json = parsed
            } else if status == 403, let fallback = await fetchGeminiModelsFallback(token: token) {
                // Unified Antigravity sessions use fetchAvailableModels instead of retrieveUserQuota.
                json = fallback
            } else {
                switch status {
                case 401, 403: throw failure("Gemini session expired. Open Antigravity or T3 with Gemini to sign in again.")
                case 200: throw failure("Could not read Neon usage.")
                default: throw failure("Could not refresh Neon usage. Try again shortly.")
                }
            }
            // Plan name rides along in the cached JSON; best effort.
            if let plan = await fetchGeminiPlan(token: token) { json["brimPlan"] = plan }
            return .success((try? JSONSerialization.data(withJSONObject: json)) ?? data)
        } catch { return .failure(error) }
    }
    // OpenAI Codex uses the ChatGPT login saved by the Codex CLI in
    // ~/.codex/auth.json (or $CODEX_HOME/auth.json). Read-only: never
    // refreshed, logged or stored.
    private struct CodexNotConfigured: Error {}
    private func applyCodex(json data: Data, date: Date) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = CodexUsage.parse(json, now: date) else { return }
        model.codex = usage
        model.codexUpdated = date
        model.codexError = nil
        // Cache only plan and rate-limit windows (never email, account id or tokens).
        let kept = json.filter { ["plan_type", "rate_limit", "additional_rate_limits"].contains($0.key) }
        let cached = (try? JSONSerialization.data(withJSONObject: kept)) ?? data
        UserDefaults.standard.set(["json": cached, "date": date], forKey: Self.codexCacheKey)
        updateMenuBar()
        checkAlerts(usage.groups.flatMap(\.windows), service: "Codex", prefix: "codex-")
        if panel.isVisible { positionPanel() }
    }
    private func loadCachedCodex() {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.codexCacheKey),
              let data = saved["json"] as? Data, let date = saved["date"] as? Date else { return }
        applyCodex(json: data, date: date)
    }
    private func refreshCodex(force: Bool) {
        guard !model.codexLoading else { return }
        let age = model.codexUpdated.map { Date().timeIntervalSince($0) } ?? .infinity
        if age < 300 && !force { return }
        model.codexLoading = true
        Task { @MainActor [weak self] in
            let result = await Self.fetchCodex()
            guard let self else { return }
            self.model.codexLoading = false
            switch result {
            case .success(let data): self.applyCodex(json: data, date: Date())
            case .failure(let error):
                if error is CodexNotConfigured && self.model.codex == nil {
                    self.model.codexError = nil
                } else {
                    self.model.codexError = error.localizedDescription
                    self.updateMenuBar()
                }
            }
        }
    }
    private static var codexAuthURL: URL {
        if let home = ProcessInfo.processInfo.environment["CODEX_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home).appendingPathComponent("auth.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
    }
    private static func readCodexLogin() throws -> (token: String, accountId: String?) {
        let url = codexAuthURL
        guard FileManager.default.fileExists(atPath: url.path) else { throw CodexNotConfigured() }
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty else {
            throw failure("Run codex to sign in.")
        }
        let accountId = (tokens["account_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (token, accountId)
    }
    private static func fetchCodex() async -> Result<Data, Error> {
        do {
            let login = try readCodexLogin()
            var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
            request.timeoutInterval = 20
            request.setValue("Bearer \(login.token)", forHTTPHeaderField: "Authorization")
            if let accountId = login.accountId {
                request.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
            }
            request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: break
            case 401, 403: throw failure("Codex session expired. Run codex to sign in again.")
            default: throw failure("Could not refresh Codex usage. Try again shortly.")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  CodexUsage.parse(json) != nil else { throw failure("Could not read Codex usage.") }
            return .success(data)
        } catch { return .failure(error) }
    }
    private func refreshInsights() {
        guard !model.insightsLoading else { return }
        model.insightsLoading = true
        Task { @MainActor [weak self] in
            let result = await InsightsService.fetch()
            guard let self else { return }
            self.model.insights = result
            self.model.insightsUpdated = Date()
            self.model.insightsLoading = false
        }
    }
    // Reads the Claude Code login from the macOS Keychain through the
    // `security` tool, which Claude Code itself uses, so no extra Keychain
    // prompt appears. Only the claudeAiOauth part is kept; other stored
    // logins are ignored. The token is never refreshed, logged or stored.
    private static func readClaudeLogin() throws -> (token: String, expires: Date?, plan: String) {
        var blob: Data?
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus == 0 { blob = data }
        }
        // Some setups store the login in a file instead of the Keychain.
        if blob == nil {
            blob = try? Data(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/.credentials.json"))
        }
        guard let blob,
              let root = try? JSONSerialization.jsonObject(with: blob) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else {
            throw failure("Sign in to Claude Code to see usage.")
        }
        let expires = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return (token, expires, claudePlanName(oauth["subscriptionType"] as? String))
    }
    struct RateLimited: LocalizedError {
        let retryAfter: TimeInterval?
        var errorDescription: String? { "Claude limits how often usage can be checked." }
    }
    private static func fetchQuota() async -> Result<(snapshot: QuotaSnapshot, json: Data), Error> {
        do {
            let login = try readClaudeLogin()
            if let expires = login.expires, expires < Date() {
                throw failure("Session expired. Open Claude Code to refresh it.")
            }
            var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
            request.timeoutInterval = 20
            request.setValue("Bearer \(login.token)", forHTTPHeaderField: "Authorization")
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            switch status {
            case 200: break
            case 401, 403: throw failure("Session expired. Open Claude Code to refresh it.")
            case 429:
                let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
                throw RateLimited(retryAfter: header.flatMap(TimeInterval.init))
            default: throw failure("Could not refresh usage. Try again shortly.")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw failure("Could not read usage response.") }
            return .success((QuotaSnapshot.parse(json, plan: login.plan), data))
        } catch { return .failure(error) }
    }
    private static func failure(_ message: String) -> NSError { NSError(domain: "Brim", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}

extension AppDelegate: BrimSettingsDelegate {
    func settingsRefresh() { syncOpenAtLogin() }
    func setOpenAtLogin(_ on: Bool) { applyOpenAtLogin(on) }
    func setUsageAlerts(_ on: Bool) { setUsageAlertsEnabled(on) }
    func setIslandStyle(_ island: Bool) { applyIslandStyle(island) }
    func setLyrics(_ on: Bool) { setLyricsEnabled(on) }
    func setCompactMusic(_ on: Bool) { BrimFeatures.showCompactMusic = on }
    func setHideFromCapture(_ on: Bool) { BrimFeatures.hideFromCapture = on }
    func setHideWhileShared(_ on: Bool) { BrimFeatures.hideWhileShared = on }
    func setHideMenuBarWhileShared(_ on: Bool) { BrimFeatures.hideMenuBarWhileShared = on }
    func setVoiceEnabled(_ on: Bool) { voiceTyping.setEnabled(on) }
    func setVoiceAI(_ on: Bool) { voiceTyping.setAI(on) }
    func setVoiceEngine(_ engine: String) { voiceTyping.setEngine(engine) }
    func setDisplayMode(_ mode: String) { setDisplay(mode) }
    func setTouchBarDots(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.touchBarDotsKey)
        usageBar.showDots = on
    }
    func setHideMenuBarIcons(_ on: Bool) { setHideMenuBarIconsEnabled(on) }
    func setMenuBarNumberStyle(_ style: String) { setMenuBarNumberStyleValue(style) }
    func disconnectTodoist() { todoist.disconnect() }
    func openURL(_ url: String) { if let link = URL(string: url) { NSWorkspace.shared.open(link) } }
    func quit() { NSApp.terminate(nil) }
    var openAtLogin: Bool { model.openAtLogin ?? false }
    var usageAlerts: Bool { alertsEnabled }
    var islandStyle: Bool { model.islandStyle }
    var showLyrics: Bool { Lyrics.enabled }
    var showCompactMusic: Bool { BrimFeatures.showCompactMusic }
    var hideFromCapture: Bool { BrimFeatures.hideFromCapture }
    var hideWhileShared: Bool { BrimFeatures.hideWhileShared }
    var hideMenuBarWhileShared: Bool { BrimFeatures.hideMenuBarWhileShared }
    var todoistConnected: Bool { todoist.connected }
    var touchBarAvailable: Bool { PrivateTouchBar.isAvailable }
    var displayMode: String { display }
    var touchBarDots: Bool { UserDefaults.standard.object(forKey: Self.touchBarDotsKey) as? Bool ?? true }
    var hideMenuBarIcons: Bool { menuBarIconsHidden }
    var menuBarNumberStyle: String { menuBarNumberStyleValue }
    var voiceSupported: Bool { VoiceTyping.supported }
    var voiceEnabled: Bool { voiceTyping.enabled }
    var voiceAI: Bool { voiceTyping.voice.useAI }
    var voiceEngine: String { voiceTyping.voice.engine }
    var whisperAvailable: Bool { Whisper.available }
}

// A helper can close stdin during a write. Let the writer handle EPIPE
// instead of terminating Brim, even before the helper exit callback runs.
signal(SIGPIPE, SIG_IGN)
let appDelegate = AppDelegate()
let application = NSApplication.shared
application.delegate = appDelegate
application.run()
