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
// Menu bar indicator: a closed ring whose lit length (clockwise from the
// top) is the 5-hour % left, with that number inside it. Drawn as a
// template image so macOS tints it; stale numbers are drawn faded.
func menuBarImage(remaining: Int?, stale: Bool) -> NSImage {
    let size: CGFloat = 22, radius: CGFloat = 9.8, line: CGFloat = 2.2
    let center = NSPoint(x: size / 2, y: size / 2)
    // Angles in degrees, y down: 270 is straight up. Clockwise full circle.
    let start = 270.0, sweep = 360.0
    func arc(_ from: Double, _ to: Double) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = line
        path.lineCapStyle = .round
        let steps = max(2, Int((to - from) / 4))
        for step in 0...steps {
            let a = (from + (to - from) * Double(step) / Double(steps)) * .pi / 180
            let p = NSPoint(x: center.x + radius * CGFloat(cos(a)), y: center.y + radius * CGFloat(sin(a)))
            step == 0 ? path.move(to: p) : path.line(to: p)
        }
        return path
    }
    let alpha: CGFloat = stale ? 0.4 : 1
    let left = Double(max(0, min(100, remaining ?? 0)))
    let text = remaining.map { "\(max(0, min(100, $0)))" } ?? "–"
    // One size for 1, 2 and 3 digits, small enough that "100" fits.
    let font = NSFont.monospacedDigitSystemFont(ofSize: 6.8, weight: .semibold)
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black.withAlphaComponent(alpha)]
    let textSize = (text as NSString).size(withAttributes: attributes)
    let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        NSColor.black.withAlphaComponent(0.25 * alpha).setStroke()
        arc(start, start + sweep).stroke()
        if left > 0 {
            NSColor.black.withAlphaComponent(alpha).setStroke()
            arc(start, start + sweep * left / 100).stroke()
        }
        (text as NSString).draw(at: NSPoint(x: center.x - textSize.width / 2, y: center.y - textSize.height / 2), withAttributes: attributes)
        return true
    }
    image.isTemplate = true
    return image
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
func alertText(_ window: QuotaWindow, now: Date = Date()) -> (title: String, body: String) {
    let name = window.seconds == 18000 ? "5-hour" : window.seconds == 604800 ? "weekly" : window.label.lowercased()
    return ("Claude \(name) limit: \(window.used)% used", "\(window.remaining)% left. \(resetPhrase(window, now: now)).")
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
    private func miniBars(_ days: [DailyActivity], color: Color) -> some View {
        let maximum = max(days.map(\.value).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(days) { day in
                RoundedRectangle(cornerRadius: 2).fill(color.opacity(day.value > 0 ? 0.65 : 0.12))
                    .frame(maxWidth: .infinity).frame(height: max(2, 32 * day.value / maximum))
                    .help("\(day.date): \(compactCount(day.value)) tokens")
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
        loadCachedUsage()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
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
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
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
    }
    private func checkAlerts(_ snapshot: QuotaSnapshot) {
        guard alertsEnabled, canNotify else { return }
        var sent = UserDefaults.standard.dictionary(forKey: Self.sentAlertsKey) as? [String: Int] ?? [:]
        for alert in dueAlerts(snapshot.groups.flatMap(\.windows), sent: sent) {
            sent[alert.key] = alert.threshold
            let text = alertText(alert.window)
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(alert.key)-\(alert.threshold)", content: content, trigger: nil))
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
    private func showUsage(_ snapshot: QuotaSnapshot, stale: Bool) {
        statusItem.button?.image = menuBarImage(remaining: snapshot.menuRemaining, stale: stale)
        statusItem.button?.setAccessibilityLabel(snapshot.menuRemaining.map { "Claude, \($0) percent left in 5 hours" } ?? "Claude usage")
        statusItem.button?.toolTip = "Claude · " + snapshot.groups.flatMap { group in group.windows.map { "\($0.label): \($0.remaining)% left" } }.joined(separator: "\n")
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
        if let snapshot = model.snapshot { showUsage(snapshot, stale: true) }
        statusItem.button?.toolTip = message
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
    private static func failure(_ message: String) -> NSError { NSError(domain: "ClaudeQuota", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}

let appDelegate = AppDelegate()
let application = NSApplication.shared
application.delegate = appDelegate
application.run()
