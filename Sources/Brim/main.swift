import AppKit
import SwiftUI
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
        case 3600...: return "\(seconds / 3600) hours"
        case 1...: return "\(seconds / 60) minutes"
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
// One pill for the menu bar: Claude's 5-hour % left or Grok Bot's weekly % left.
struct MenuRing {
    let remaining: Int?
    let stale: Bool
    var letter: String? = nil
    var logo: NSImage? = nil      // coloured logo drawn inside the pill, left of the number
}
// Menu bar indicator: pills side by side (Claude first, then Grok Bot),
// shaped like the macOS microphone indicator. Each pill's outline lights up
// clockwise from the top centre by the % left, with the letter and number
// inside, e.g. "C 86". Drawn as a template image so macOS tints it; stale
// numbers are drawn faded. The Touch Bar shows the same image.
func menuBarImage(remaining: Int?, stale: Bool) -> NSImage {
    menuBarImage(rings: [MenuRing(remaining: remaining, stale: stale)])
}
// Sizes are for an 18 pt pill; scale grows them for the Touch Bar.
func pillFont(_ scale: CGFloat = 1) -> NSFont { .monospacedDigitSystemFont(ofSize: 10 * scale, weight: .semibold) }
func pillLetterFont(_ scale: CGFloat = 1) -> NSFont { .systemFont(ofSize: 10 * scale, weight: .bold) }
func pillWidth(_ ring: MenuRing, scale: CGFloat = 1) -> CGFloat {
    // Wide enough for "100" so the pill never changes size.
    let letter = ring.logo.map { $0.size.width * scale + 4 * scale }
        ?? ring.letter.map { ($0 as NSString).size(withAttributes: [.font: pillLetterFont(scale)]).width + 3 * scale } ?? 0
    return ceil(letter + ("100" as NSString).size(withAttributes: [.font: pillFont(scale)]).width + 11 * scale)
}
// The Touch Bar gets a white, non-template copy; it would draw a template grey.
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
    let number = ring.remaining.map { "\(max(0, min(100, $0)))" } ?? "–"
    // Logo at the left inside the pill, number centred in the space after it.
    if let logo = ring.logo {
        let size = NSSize(width: logo.size.width * scale, height: logo.size.height * scale)
        let x = frame.minX + 5.5 * scale
        logo.draw(in: NSRect(x: x, y: frame.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        let digits = NSAttributedString(string: number, attributes: [.font: pillFont(scale), .foregroundColor: color.withAlphaComponent(alpha)])
        let rest = NSRect(x: x + size.width, y: frame.minY, width: frame.maxX - x - size.width - 2 * scale, height: frame.height)
        digits.draw(at: NSPoint(x: rest.midX - digits.size().width / 2, y: frame.midY - digits.size().height / 2))
        return
    }
    // "C 86": letter a little lighter, number centred in the rest.
    let text = NSMutableAttributedString()
    if let letter = ring.letter {
        text.append(NSAttributedString(string: letter + " ", attributes: [.font: pillLetterFont(scale), .foregroundColor: color.withAlphaComponent(0.6 * alpha)]))
    }
    text.append(NSAttributedString(string: number, attributes: [.font: pillFont(scale), .foregroundColor: color.withAlphaComponent(alpha)]))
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
    // Grok Bot numbers over 30 minutes old are shown faded.
    var grokStale: Bool { grokUpdated.map { Date().timeIntervalSince($0) > 1800 } ?? true }
}

// Keep the entire panel on the screen containing the status item, including
// secondary displays with negative origins and displays above the main screen.
// The height follows the panel content, so there is no empty space below it.
func quotaPanelFrame(anchor: NSRect, visibleFrame: NSRect, height: CGFloat = 474) -> NSRect {
    let safe = visibleFrame.insetBy(dx: 10, dy: 10)
    let size = NSSize(width: min(340, safe.width), height: min(max(height, 160), safe.height))
    return NSRect(x: min(max(anchor.maxX - size.width, safe.minX), safe.maxX - size.width),
                  y: min(max(anchor.minY - size.height - 8, safe.minY), safe.maxY - size.height),
                  width: size.width, height: size.height)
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

struct FrostedBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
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

struct QuotaPanel: View {
    @ObservedObject var model: QuotaModel
    let refresh: () -> Void
    let quit: () -> Void
    var heightChanged: (CGFloat) -> Void = { _ in }
    var showSettings: () -> Void = {}
    @State private var expanded: Set<String> = []
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ClaudeMascot()
                Text("Claude").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(model.snapshot?.plan ?? "Account")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.primary.opacity(0.07), in: Capsule())
            }.padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14).reportsPanelHeight()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let snapshot = model.snapshot {
                        if let general = snapshot.groups.first, !general.windows.isEmpty {
                            HStack(alignment: .top, spacing: 20) {
                                ForEach(Array(general.windows.enumerated()), id: \.offset) { _, window in
                                    primaryMetric(window, single: general.windows.count == 1)
                                }
                            }.padding(.horizontal, 22)
                        } else {
                            Text("No usage window reported.")
                                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 22)
                        }
                        VStack(spacing: 8) {
                            ForEach(Array(snapshot.groups.dropFirst().enumerated()), id: \.offset) { index, group in
                                disclosure(group.name, id: "limits-\(index)", summary: group.windows.map { "\($0.remaining)%" }.joined(separator: " / ")) {
                                    ForEach(Array(group.windows.enumerated()), id: \.offset) { _, window in additionalRow(window) }
                                }
                            }
                            // Local Claude Code statistics (this Mac only).
                            if let stats = model.insights.stats, !stats.isEmpty {
                                disclosure("Activity", id: "activity", summary: "\(compactCount(stats.today)) today" + (stats.streak > 0 ? " · \(stats.streak)d" : "")) {
                                    HStack {
                                        smallMetric("Tokens · 7 days", value: compactCount(stats.week))
                                        smallMetric("Current streak", value: stats.streak == 1 ? "1 day" : "\(stats.streak) days")
                                    }
                                    miniBars(stats.days, color: .primary)
                                    footnote("Last 28 days · this Mac, Claude Code only")
                                }
                                if !stats.models.isEmpty {
                                    disclosure("Models", id: "models", summary: stats.models[0].name) {
                                        shareRows(Array(stats.models.prefix(4)), color: ClaudeMascot.orange)
                                        footnote("Tokens · last 7 days")
                                    }
                                }
                                if !stats.projects.isEmpty {
                                    disclosure("Projects", id: "projects", summary: stats.projects[0].name) {
                                        shareRows(Array(stats.projects.prefix(5)), color: .primary)
                                        footnote("Tokens · last 7 days")
                                    }
                                }
                            }
                        }.padding(.horizontal, 10)
                    } else if model.error == nil {
                        HStack { ProgressView().controlSize(.small); Text("Loading usage…") }
                            .font(.system(size: 12)).padding(22)
                    }
                    if let error = model.error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                            .padding(.horizontal, 22).fixedSize(horizontal: false, vertical: true)
                    }
                    if model.grok != nil || model.grokError != nil { grokSection }
                }.padding(.bottom, 10).reportsPanelHeight()
            }.scrollIndicators(.hidden)
            HStack(spacing: 7) {
                Button(action: { refresh() }) { Image(systemName: "arrow.triangle.2.circlepath").frame(width: 25, height: 28) }
                    .disabled(model.loading).keyboardShortcut("r").help("Refresh usage")
                Text(model.loading ? "Syncing…" : model.updated.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "Not synced")
                    .font(.system(size: 10))
                Spacer()
                if model.openAtLogin != nil {
                    // Settings: opens the app options menu.
                    Button(action: showSettings) { Image(systemName: "gearshape").frame(width: 28, height: 28) }
                        .help("Settings")
                }
                Button(action: { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!) }) {
                    Image(systemName: "arrow.up.right").frame(width: 28, height: 28)
                }.help("Open usage & billing")
                Button(action: quit) { Image(systemName: "power").frame(width: 28, height: 28) }
                    .keyboardShortcut("q").help("Quit")
            }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.top, 2).padding(.bottom, 10).reportsPanelHeight()
        }
        .onPreferenceChange(PanelHeightKey.self) { heightChanged(ceil($0)) }
        .background {
            if reduceTransparency { Color(nsColor: .windowBackgroundColor) }
            else {
                FrostedBackground()
                    .overlay(scheme == .dark ? Color.black.opacity(0.48) : Color.white.opacity(0.35))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
    }
    // Grok Bot: weekly remaining and where the week's usage went.
    @ViewBuilder private var grokSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5).padding(.horizontal, 22).padding(.top, 4)
            HStack(spacing: 8) {
                GrokMark()
                Text("Grok Bot").font(.system(size: 14, weight: .semibold))
                Spacer()
                if let plan = model.grok?.plan {
                    Text(plan)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(.primary.opacity(0.07), in: Capsule())
                }
                Button(action: { NSWorkspace.shared.open(URL(string: "https://cursor.com/v2/billing?host=desktop")!) }) {
                    Image(systemName: "arrow.up.right").font(.system(size: 10)).frame(width: 22, height: 22)
                }.buttonStyle(.plain).foregroundStyle(.secondary).help("Open Grok Bot billing")
            }.padding(.horizontal, 22)
            if let grok = model.grok {
                HStack(alignment: .top, spacing: 20) {
                    primaryMetric(grok.window, single: false)
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Grok Bot share").font(.system(size: 11)).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text(model.grokBreakdown.map { "\(Int(($0.total * 100).rounded()))" } ?? "–")
                                .font(.system(size: 38, weight: .semibold)).tracking(-2)
                            Text("%").font(.system(size: 20, weight: .medium)).foregroundStyle(.secondary)
                        }.monospacedDigit()
                        Text("of the weekly limit; the rest went to other apps")
                            .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.horizontal, 22).opacity(model.grokStale ? 0.5 : 1)
                if let breakdown = model.grokBreakdown, breakdown.total > 0 {
                    VStack(spacing: 8) {
                        disclosure("By source", id: "grok-sources", summary: "You \(percentText(breakdown.you))") {
                            sourceRows(breakdown)
                            miniBars(breakdown.days, color: .primary, percent: true)
                            footnote("Share of the weekly limit · this period")
                        }
                    }.padding(.horizontal, 10)
                }
            }
            if let error = model.grokError, model.grok == nil || model.grokStale {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11)).foregroundStyle(.orange)
                    .padding(.horizontal, 22).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func percentText(_ fraction: Double) -> String {
        let value = fraction * 100
        return value.formatted(.number.precision(.fractionLength(value < 10 ? 0...1 : 0...0))) + "%"
    }
    private func sourceRows(_ breakdown: GrokBreakdown) -> some View {
        let rows = [("You", breakdown.you, Color.blue), ("Routines", breakdown.routines, Color.orange), ("Bot-to-Bot", breakdown.botToBot, Color.teal)]
        return VStack(spacing: 7) {
            ForEach(rows, id: \.0) { row in
                HStack(spacing: 8) {
                    Circle().fill(row.2).frame(width: 6, height: 6)
                    Text(row.0).font(.system(size: 11)).frame(width: 80, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(row.2.opacity(0.75)).frame(width: max(3, geometry.size.width * row.1))
                    }.frame(height: 5)
                    Text(percentText(row.1)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }
    private func footnote(_ text: String) -> some View {
        Text(text).font(.system(size: 9)).foregroundStyle(.secondary)
    }
    // Name, a bar for its share of the largest row, and its token count.
    private func shareRows(_ rows: [ShareRow], color: Color) -> some View {
        let largest = max(rows.first?.tokens ?? 1, 1)
        return VStack(spacing: 7) {
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    Text(row.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                        .frame(width: 104, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(color.opacity(0.7))
                            .frame(width: max(3, geometry.size.width * row.tokens / largest))
                    }.frame(height: 5)
                    Text(compactCount(row.tokens)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }
    private func disclosure<Content: View>(_ title: String, id: String, summary: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
            } label: {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: title.count > 24 ? 10 : 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(summary).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: expanded.contains(id) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded.contains(id) ? "Expanded" : "Collapsed")
            if expanded.contains(id) { content() }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
    }
    private func miniBars(_ days: [DailyActivity], color: Color, percent: Bool = false) -> some View {
        let maximum = max(days.map(\.value).max() ?? 0, percent ? 0.0001 : 1)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(days) { day in
                RoundedRectangle(cornerRadius: 2).fill(color.opacity(day.value > 0 ? 0.65 : 0.12))
                    .frame(maxWidth: .infinity).frame(height: max(2, 32 * day.value / maximum))
                    .help(percent ? "\(day.date): \(percentText(day.value)) of the weekly limit" : "\(day.date): \(compactCount(day.value)) tokens")
            }
        }.frame(height: 34).accessibilityLabel("Daily activity")
    }
    private func primaryMetric(_ window: QuotaWindow, single: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("\(window.label) remaining").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(window.remaining)").font(.system(size: single ? 50 : 38, weight: .semibold)).tracking(-2)
                Text("%").font(.system(size: single ? 28 : 20, weight: .medium)).foregroundStyle(.secondary)
            }.monospacedDigit()
            meter(window, color: .primary, height: 5)
            Text(resetText(window)).font(.system(size: 10)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func additionalRow(_ window: QuotaWindow) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(window.label).font(.system(size: 11)).foregroundStyle(.secondary)
                Text(resetText(window)).font(.system(size: 9)).foregroundStyle(.secondary)
            }.frame(width: 110, alignment: .leading)
            meter(window, color: scheme == .dark ? Color(red: 0.73, green: 0.65, blue: 0.98) : Color(red: 0.43, green: 0.31, blue: 0.72), height: 18)
            Text("\(window.remaining)%").font(.system(size: 20, weight: .semibold)).monospacedDigit()
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .frame(width: 62, alignment: .trailing)
        }.padding(.vertical, 9)
    }
    private func meter(_ window: QuotaWindow, color: Color, height: CGFloat) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 3) {
                ForEach(0..<20) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(index < Int(ceil(Double(window.remaining) / 5)) ? (window.remaining <= 10 ? Color.orange : color) : .primary.opacity(0.1))
                }
            }.frame(width: geometry.size.width)
        }.frame(height: height).accessibilityLabel("\(window.remaining) percent remaining")
    }
    private func resetText(_ window: QuotaWindow) -> String { resetPhrase(window) }
    private func smallMetric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 15, weight: .medium)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

final class QuotaHostingView: NSHostingView<QuotaPanel> {
    // Controls should respond to the first click while another app is active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class QuotaWindowPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private let panel = QuotaWindowPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var outsideMonitor: Any?
    private var localMonitor: Any?
    private let model = QuotaModel()
    private var contentHeight: CGFloat = 474
    private var lastAttempt: Date?
    private var retryNotBefore: Date?
    private var backoff: TimeInterval = 0
    private static let cacheKey = "lastUsage"
    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.migrateFromClaudeQuota()
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.image = menuBarImage(remaining: nil, stale: true)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.sendAction(on: [.leftMouseUp])
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // A nonactivating panel must not implicitly hide on app deactivation:
        // AppKit can leave isVisible true even while the panel is hidden.
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = QuotaHostingView(rootView: QuotaPanel(model: model, refresh: { [weak self] in self?.refresh(force: true) }, quit: { NSApp.terminate(nil) },
                                                       heightChanged: { [weak self] height in
            guard let self, height > 0, abs(height - self.contentHeight) > 0.5 else { return }
            self.contentHeight = height
            if self.panel.isVisible { self.positionPanel() }
        }, showSettings: { [weak self] in self?.showSettingsMenu() }))
        host.sizingOptions = []
        panel.contentView = host
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismissIfOutside()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.type == .keyDown && event.keyCode == 53 { self.panel.orderOut(nil); return nil }
            if event.type != .keyDown { self.dismissIfOutside() }
            return event
        }
        setUpOpenAtLogin()
        setUpAlerts()
        applyDisplayMode()
        loadCachedUsage()
        loadCachedGrok()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
        Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in self?.refresh() }
    }
    // Brim was called ClaudeQuota (id.septian.claudequota). On the first run,
    // carry over its saved usage numbers and choices. Open at login is not
    // copied, so Brim registers its own login item.
    private static func migrateFromClaudeQuota() {
        let defaults = UserDefaults.standard, key = "migratedFromClaudeQuota"
        guard !defaults.bool(forKey: key), let old = UserDefaults(suiteName: "id.septian.claudequota") else { return }
        defaults.set(true, forKey: key)
        for name in [cacheKey, grokCacheKey, alertsKey, sentAlertsKey, displayKey] where defaults.object(forKey: name) == nil {
            if let value = old.object(forKey: name) { defaults.set(value, forKey: name) }
        }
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
    // Settings menu, opened from the gear button at the mouse position.
    private func showSettingsMenu() {
        let menu = NSMenu()
        let login = NSMenuItem(title: "Open at login", action: #selector(toggleOpenAtLogin), keyEquivalent: "")
        login.target = self
        login.state = model.openAtLogin == true ? .on : .off
        menu.addItem(login)
        let alerts = NSMenuItem(title: "Usage alerts at 80% and 95%", action: #selector(toggleAlerts), keyEquivalent: "")
        alerts.target = self
        alerts.state = alertsEnabled ? .on : .off
        menu.addItem(alerts)
        if PrivateTouchBar.isAvailable {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "Show usage in", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for (title, action, on) in [("Menu bar", #selector(showInMenuBar), !showInTouchBar),
                                        ("Touch Bar", #selector(showInTouchBarSelected), showInTouchBar && display == "touchBar"),
                                        ("Touch Bar, simple", #selector(showInTouchBarSimple), showInTouchBar && display == "touchBarSimple")] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.state = on ? .on : .off
                item.indentationLevel = 1
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    // Where usage shows: the menu bar (default) or the whole Touch Bar.
    private static let displayKey = "showIn"
    private var display: String { UserDefaults.standard.string(forKey: Self.displayKey) ?? "menuBar" }
    private var showInTouchBar: Bool { display.hasPrefix("touchBar") && PrivateTouchBar.isAvailable }
    private lazy var usageBar = UsageTouchBar(open: { [weak self] in self?.togglePopover() })
    private func applyDisplayMode() {
        statusItem.isVisible = !showInTouchBar
        usageBar.simple = display == "touchBarSimple"
        if showInTouchBar { usageBar.show() } else { usageBar.hide() }
        updateMenuBar()
    }
    @objc private func showInMenuBar() { setDisplay("menuBar") }
    @objc private func showInTouchBarSelected() { setDisplay("touchBar") }
    @objc private func showInTouchBarSimple() { setDisplay("touchBarSimple") }
    private func setDisplay(_ value: String) {
        UserDefaults.standard.set(value, forKey: Self.displayKey)
        applyDisplayMode()
        if panel.isVisible { positionPanel() }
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
    @objc private func toggleAlerts() {
        UserDefaults.standard.set(!alertsEnabled, forKey: Self.alertsKey)
        setUpAlerts()
        if alertsEnabled, let snapshot = model.snapshot { checkAlerts(snapshot) }
        if alertsEnabled, let grok = model.grok { checkAlerts([grok.window], service: "Grok Bot", prefix: "grok-") }
    }
    private func checkAlerts(_ snapshot: QuotaSnapshot) { checkAlerts(snapshot.groups.flatMap(\.windows), service: "Claude", prefix: "") }
    // prefix keeps each service's periods apart (Claude and Grok Bot both have weekly windows).
    private func checkAlerts(_ windows: [QuotaWindow], service: String, prefix: String) {
        guard alertsEnabled, canNotify else { return }
        var sent = UserDefaults.standard.dictionary(forKey: Self.sentAlertsKey) as? [String: Int] ?? [:]
        let mine = sent.filter { $0.key.hasPrefix(prefix) && (prefix.isEmpty ? !$0.key.hasPrefix("grok-") : true) }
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
    @objc private func toggleOpenAtLogin() { setOpenAtLogin(!(model.openAtLogin ?? false)) }
    private func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            model.error = "Could not change Open at login. Check System Settings → General → Login Items."
        }
        syncOpenAtLogin()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }
    private func showPanel() {
        positionPanel()
        panel.makeKeyAndOrderFront(nil)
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
        guard shouldDismissQuotaPanel(at: point, panelFrame: panel.frame, statusFrame: statusButtonFrame) else { return }
        panel.orderOut(nil)
    }
    @objc private func screenChanged() { if panel.isVisible { positionPanel() } }
    private func positionPanel() {
        // A hidden menu bar or a crowded notch can leave the status item without
        // an on-screen window. Opening from Finder must still show the panel.
        let anchorFrame = statusButtonFrame
        guard let screen = anchorFrame.flatMap({ anchor in
            NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }
        }) ?? NSScreen.main else { return }
        let anchor = anchorFrame ?? NSRect(x: screen.visibleFrame.maxX - 30, y: screen.visibleFrame.maxY, width: 20, height: 20)
        panel.setFrame(quotaPanelFrame(anchor: anchor, visibleFrame: screen.visibleFrame, height: contentHeight), display: true)
    }
    @objc private func togglePopover() {
        if panel.isVisible { panel.orderOut(nil) }
        else { showPanel() }
    }
    private func showUsage(_ snapshot: QuotaSnapshot, stale: Bool) { updateMenuBar() }
    // Claude ring first; the Grok Bot ring appears once Grok Bot usage is known.
    private func updateMenuBar() {
        let claude = model.snapshot?.menuRemaining
        // One-colour logos in a template image, so macOS draws the whole
        // indicator in the menu bar's own colour, like its system icons.
        var rings = [MenuRing(remaining: claude, stale: model.stale || claude == nil, logo: claudeMascotImage(height: 8.5, template: true))]
        var labels = [claude.map { "Claude, \($0) percent left in 5 hours" } ?? "Claude usage"]
        var tips = [model.error ?? ("Claude · " + (model.snapshot?.groups.flatMap { group in group.windows.map { "\($0.label): \($0.remaining)% left" } }.joined(separator: ", ") ?? "no data"))]
        if let grok = model.grok {
            rings.append(MenuRing(remaining: grok.window.remaining, stale: grokStale, logo: grokMarkImage(size: 11)))
            labels.append("Grok Bot, \(grok.window.remaining) percent left this week")
            tips.append(model.grokError.flatMap { grokStale ? $0 : nil } ?? "Grok Bot · Weekly: \(grok.window.remaining)% left. \(resetPhrase(grok.window)).")
        }
        statusItem.button?.image = menuBarImage(rings: rings)
        if showInTouchBar {
            usageBar.update(claude: model.snapshot?.groups.first?.windows.first, claudeStale: model.stale || claude == nil,
                            grok: model.grok?.window, grokStale: grokStale)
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
        refreshInsights()
        refreshGrok(force: force)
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
    // Grok Bot: numbers older than 30 minutes are shown faded.
    private static let grokCacheKey = "lastGrokUsage"
    private var grokStale: Bool { model.grokStale }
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
    // Grok Bot shares the Cursor login saved in the Keychain. Like the Claude
    // login, it is only read: never refreshed, logged or stored.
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
            let token = try readGrokToken()
            // The split by source is extra; the weekly number works without it.
            async let split = try? URLSession.shared.data(for: grokRequest("GetGrokBotUsageBreakdown", token: token))
            let (data, response) = try await URLSession.shared.data(for: grokRequest("GetSandUsageStatus", token: token))
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: break
            case 401, 403: throw failure("Grok Bot session expired. Open Grok Bot to sign in again.")
            default: throw failure("Could not refresh Grok Bot usage. Try again shortly.")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  GrokUsage.parse(json) != nil else { throw failure("Could not read Grok Bot usage.") }
            let breakdown = await split
            return .success((data, (breakdown?.1 as? HTTPURLResponse)?.statusCode == 200 ? breakdown?.0 : nil))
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

let appDelegate = AppDelegate()
let application = NSApplication.shared
application.delegate = appDelegate
application.run()
