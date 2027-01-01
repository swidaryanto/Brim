import Combine
import SwiftUI

protocol BrimSettingsDelegate: AnyObject {
    func settingsRefresh()
    func setOpenAtLogin(_ on: Bool)
    func setUsageAlerts(_ on: Bool)
    func setIslandStyle(_ island: Bool)
    func setLyrics(_ on: Bool)
    func setCompactMusic(_ on: Bool)
    func setHideFromCapture(_ on: Bool)
    func setHideWhileShared(_ on: Bool)
    func setHideMenuBarWhileShared(_ on: Bool)
    func setVoiceEnabled(_ on: Bool)
    func setVoiceAI(_ on: Bool)
    func setVoiceEngine(_ engine: String)
    func setDisplayMode(_ mode: String)
    func setTouchBarDots(_ on: Bool)
    func setHideMenuBarIcons(_ on: Bool)
    func setMenuBarNumberStyle(_ style: String)
    func disconnectTodoist()
    func openURL(_ url: String)
    func quit()
    var openAtLogin: Bool { get }
    var usageAlerts: Bool { get }
    var islandStyle: Bool { get }
    var showLyrics: Bool { get }
    var showCompactMusic: Bool { get }
    var hideFromCapture: Bool { get }
    var hideWhileShared: Bool { get }
    var hideMenuBarWhileShared: Bool { get }
    var todoistConnected: Bool { get }
    var touchBarAvailable: Bool { get }
    var displayMode: String { get }
    var touchBarDots: Bool { get }
    var hideMenuBarIcons: Bool { get }
    var menuBarNumberStyle: String { get }
    var voiceSupported: Bool { get }
    var voiceEnabled: Bool { get }
    var voiceAI: Bool { get }
    var voiceEngine: String { get }
    var whisperAvailable: Bool { get }
}

final class PanelSettingsStore: ObservableObject {
    weak var delegate: BrimSettingsDelegate?
    @Published var openAtLogin = false
    @Published var usageAlerts = true
    @Published var islandStyle = false
    @Published var lyrics = true
    @Published var compactMusic = true
    @Published var hideFromCapture = true
    @Published var hideWhileShared = true
    @Published var hideMenuBarWhileShared = true
    @Published var voiceEnabled = false
    @Published var voiceAI = false
    @Published var voiceEngine = "whisper"
    @Published var displayMode = "menuBar"
    @Published var touchBarDots = true
    @Published var hideMenuBarIcons = false
    @Published var menuBarNumberStyle = "standard"
    @Published var todoistConnected = false
    @Published var touchBarAvailable = false
    @Published var voiceSupported = false
    @Published var whisperAvailable = false
    private var refreshSilence = false

    init(delegate: BrimSettingsDelegate? = nil) {
        self.delegate = delegate
    }

    func refresh() {
        guard let delegate else { return }
        delegate.settingsRefresh()
        refreshSilence = true
        openAtLogin = delegate.openAtLogin
        usageAlerts = delegate.usageAlerts
        islandStyle = delegate.islandStyle
        lyrics = delegate.showLyrics
        compactMusic = delegate.showCompactMusic
        hideFromCapture = delegate.hideFromCapture
        hideWhileShared = delegate.hideWhileShared
        hideMenuBarWhileShared = delegate.hideMenuBarWhileShared
        voiceEnabled = delegate.voiceEnabled
        voiceAI = delegate.voiceAI
        voiceEngine = delegate.voiceEngine
        displayMode = delegate.displayMode
        touchBarDots = delegate.touchBarDots
        hideMenuBarIcons = delegate.hideMenuBarIcons
        menuBarNumberStyle = delegate.menuBarNumberStyle
        todoistConnected = delegate.todoistConnected
        touchBarAvailable = delegate.touchBarAvailable
        voiceSupported = delegate.voiceSupported
        whisperAvailable = delegate.whisperAvailable
        refreshSilence = false
    }

    private func apply(_ change: () -> Void) { guard !refreshSilence else { return }; change() }

    func applyOpenAtLogin(_ on: Bool) { apply { delegate?.setOpenAtLogin(on) } }
    func applyUsageAlerts(_ on: Bool) { apply { delegate?.setUsageAlerts(on) } }
    func applyIslandStyle(_ island: Bool) { apply { delegate?.setIslandStyle(island) } }
    func applyLyrics(_ on: Bool) { apply { delegate?.setLyrics(on) } }
    func applyCompactMusic(_ on: Bool) { apply { delegate?.setCompactMusic(on) } }
    func applyHideFromCapture(_ on: Bool) { apply { delegate?.setHideFromCapture(on) } }
    func applyHideWhileShared(_ on: Bool) { apply { delegate?.setHideWhileShared(on) } }
    func applyHideMenuBarWhileShared(_ on: Bool) { apply { delegate?.setHideMenuBarWhileShared(on) } }
    func applyVoiceEnabled(_ on: Bool) { apply { delegate?.setVoiceEnabled(on) } }
    func applyVoiceAI(_ on: Bool) { apply { delegate?.setVoiceAI(on) } }
    func applyVoiceEngine(_ engine: String) { apply { delegate?.setVoiceEngine(engine) } }
    func applyDisplayMode(_ mode: String) { apply { delegate?.setDisplayMode(mode) } }
    func applyTouchBarDots(_ on: Bool) { apply { delegate?.setTouchBarDots(on) } }
    func applyHideMenuBarIcons(_ on: Bool) { apply { delegate?.setHideMenuBarIcons(on) } }
    func applyMenuBarNumberStyle(_ style: String) { apply { delegate?.setMenuBarNumberStyle(style) } }
}

enum SettingsTab: String, CaseIterable, Hashable {
    case general, island, share, voice, more
}

// Same segmented bar as Usage | Music | Tasks, for settings sections.
struct SettingsTabs: View {
    @Binding var selection: SettingsTab
    var voiceAvailable: Bool
    var compact: Bool = false
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.86)

    private var tabs: [SettingsTab] {
        SettingsTab.allCases.filter { $0 != .voice || voiceAvailable }
    }

    var body: some View {
        let inset: CGFloat = compact ? 2 : 3
        let radius: CGFloat = compact ? 7 : 8
        let fontSize: CGFloat = compact ? 10 : 11
        let padX: CGFloat = compact ? 7 : 9
        HStack(spacing: 0) {
            HStack(spacing: compact ? 1 : 2) {
                ForEach(tabs, id: \.self) { tab in
                    segment(tab) {
                        Text(tab.title).font(.system(size: fontSize, weight: selection == tab ? .semibold : .medium))
                            .padding(.horizontal, padX).padding(.vertical, 4)
                    }
                }
            }
            .padding(inset)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            Spacer(minLength: 0)
        }
        .onChange(of: voiceAvailable) { _, on in
            if !on, selection == .voice { selection = .general }
        }
    }

    private func segment<Label: View>(_ tab: SettingsTab, @ViewBuilder label: () -> Label) -> some View {
        let selected = selection == tab
        let inner: CGFloat = compact ? 5 : 6
        return Button(action: { withAnimation(spring) { selection = tab } }) {
            label()
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.88))
                .background(selected ? Color.white.opacity(0.92) : Color.clear,
                            in: RoundedRectangle(cornerRadius: inner, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: inner, style: .continuous))
        }.buttonStyle(.plain).help(tab.help)
    }
}

private extension SettingsTab {
    var title: String {
        switch self {
        case .general: return "General"
        case .island: return "Island"
        case .share: return "Share"
        case .voice: return "Voice"
        case .more: return "More"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .island: return "platter.filled.top.and.arrow.up"
        case .share: return "rectangle.inset.filled.and.person.filled"
        case .voice: return "mic"
        case .more: return "ellipsis.circle"
        }
    }
    var help: String {
        switch self {
        case .general: return "Startup, alerts, and appearance"
        case .island: return "What appears in the notch"
        case .share: return "Screen sharing and capture"
        case .voice: return "Dictation and speech engine"
        case .more: return "Links, accounts, quit"
        }
    }
}

// Settings live inside the black panel — same type, same darkness, no extra window.
struct PanelSettingsView: View {
    @ObservedObject var model: QuotaModel
    var tab: SettingsTab
    @ObservedObject var store: PanelSettingsStore
    @ObservedObject var meetings: CalendarWatch
    @AppStorage(OfficeNetwork.modeKey) private var officeMode = "off"
    @State private var officeTick = 0
    @State private var meetingPrefs = 0
    var compact: Bool { model.islandStyle }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch tab {
            case .general: generalContent
            case .island: islandContent
            case .share: shareContent
            case .voice: voiceContent
            case .more: moreContent
            }
        }
        .onAppear { store.refresh() }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: tab)
    }

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            group(nil) {
                rowToggle("Open at login", $store.openAtLogin) { store.applyOpenAtLogin($0) }
                divider()
                rowToggle("Usage alerts at 80% and 95%", $store.usageAlerts) { store.applyUsageAlerts($0) }
            }
            group("Appearance") {
                miniSegment(selection: $store.islandStyle, options: [("Notch", false), ("Island", true)],
                            action: { store.applyIslandStyle($0) })
                divider()
                rowToggle("Show music & video island", $store.compactMusic) { store.applyCompactMusic($0) }
                divider()
                rowToggle("Lyrics in music strip", $store.lyrics) { store.applyLyrics($0) }
            }
            if store.touchBarAvailable {
                group("Usage chips") {
                    displayPicker
                    if store.displayMode == "touchBar" {
                        divider()
                        rowToggle("Show dots", $store.touchBarDots) { store.applyTouchBarDots($0) }
                    } else if store.displayMode == "menuBar" {
                        divider()
                        rowToggle("Hide icons", $store.hideMenuBarIcons) { store.applyHideMenuBarIcons($0) }
                        if store.hideMenuBarIcons {
                            divider()
                            numberStylePicker
                        }
                    }
                }
            }
        }
    }

    private var islandContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            group(nil) {
                ForEach(BrimFeatures.Module.allCases, id: \.rawValue) { module in
                    if module != BrimFeatures.Module.allCases.first { divider() }
                    moduleRow(module)
                }
            }
            if BrimFeatures.enabled(.meetings) {
                meetingsSettings.id(meetingPrefs)
            }
        }
    }

  private var meetingsSettings: some View {
        group("Calendar meetings") {
            Text("Brim reads timed events from Calendar (not all-day blocks). macOS will ask for full calendar access the first time you allow it.")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if meetings.access != .granted {
                divider()
                Button(action: { meetings.requestAccess() }) {
                    Text(meetings.access == .denied ? "Open Calendar privacy settings" : "Allow calendar access")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.primary.opacity(0.9))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
            divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Remind before start").font(.system(size: 10)).foregroundStyle(.secondary)
                miniSegment(selection: leadBinding, options: [("5 min", 5), ("10 min", 10), ("15 min", 15)], action: { _ in meetings.tick() })
            }
            divider()
            rowToggle("Show again when meeting starts", showAtStartBinding) { MeetingSettings.showAtStart = $0; meetings.tick() }
            divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Ignore events longer than").font(.system(size: 10)).foregroundStyle(.secondary)
                miniSegment(selection: maxHoursBinding, options: [("2 h", 2.0), ("4 h", 4.0), ("8 h", 8.0)], action: { _ in meetings.tick() })
            }
            divider()
            rowToggle("Play sound", soundBinding) { MeetingSettings.soundOn = $0 }
            if meetings.access == .granted, !meetings.calendars.isEmpty {
                divider()
                Text("Calendars").font(.system(size: 10)).foregroundStyle(.secondary)
                ForEach(meetings.calendars, id: \.calendarIdentifier) { cal in
                    let id = cal.calendarIdentifier
                    rowToggle(cal.title, Binding(
                        get: { calendarEnabled(id) },
                        set: { setCalendar(id, $0) }
                    )) { setCalendar(id, $0) }
                }
            }
        }
    }

    private var leadBinding: Binding<Int> {
        Binding(get: { MeetingSettings.leadMinutes }, set: { MeetingSettings.leadMinutes = $0 })
    }

    private var showAtStartBinding: Binding<Bool> {
        Binding(get: { MeetingSettings.showAtStart }, set: { MeetingSettings.showAtStart = $0 })
    }

    private var maxHoursBinding: Binding<Double> {
        Binding(get: { MeetingSettings.maxDurationHours }, set: { MeetingSettings.maxDurationHours = $0 })
    }

    private var soundBinding: Binding<Bool> {
        Binding(get: { MeetingSettings.soundOn }, set: { MeetingSettings.soundOn = $0 })
    }

    private func calendarEnabled(_ id: String) -> Bool {
        let allow = MeetingSettings.calendarAllowlist
        return allow.isEmpty || allow.contains(id)
    }

    private func setCalendar(_ id: String, _ on: Bool) {
        var allow = MeetingSettings.calendarAllowlist
        let all = Set(meetings.calendars.map(\.calendarIdentifier))
        if allow.isEmpty { allow = all }
        if on { allow.insert(id) } else { allow.remove(id) }
        MeetingSettings.calendarAllowlist = allow.count == all.count ? [] : allow
        meetingPrefs += 1
        meetings.tick()
    }

    private var shareContent: some View {
        group(nil) {
            rowToggle("Hide islands from screen capture", $store.hideFromCapture) { store.applyHideFromCapture($0) }
            divider()
            rowToggle("Close islands while screen is shared", $store.hideWhileShared) { store.applyHideWhileShared($0) }
            divider()
            rowToggle("Hide menu bar pills while shared", $store.hideMenuBarWhileShared) { store.applyHideMenuBarWhileShared($0) }
        }
    }

    @ViewBuilder private var voiceContent: some View {
        if store.voiceSupported {
            group(nil) {
                rowToggle("Voice typing (press 🌐 twice)", $store.voiceEnabled) { store.applyVoiceEnabled($0) }
                if store.voiceEnabled {
                    divider()
                    rowToggle("Clean up & translate with AI", $store.voiceAI) { store.applyVoiceAI($0) }
                    divider()
                    officeModeRows
                    divider()
                    enginePicker
                }
            }
        }
    }

    // Apple voice isolation: Off, On, or only on the saved office network.
    @ViewBuilder private var officeModeRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Office mode (Apple voice isolation)").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.92))
            miniSegment(selection: $officeMode, options: [("Off", "off"), ("On", "on"), ("At office", "auto")], action: { _ in })
        }
        if officeMode == "auto" {
            let _ = officeTick
            divider()
            HStack(spacing: 8) {
                Text(officeStatus).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button(OfficeNetwork.saved == nil ? "This is my office Wi-Fi" : "Use this Wi-Fi") {
                    OfficeNetwork.saveCurrent(); officeTick += 1
                }
                .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(.primary.opacity(0.85))
            }
            .onReceive(NotificationCenter.default.publisher(for: OfficeNetwork.changed)) { _ in officeTick += 1 }
        }
    }

    private var officeStatus: String {
        if OfficeNetwork.denied { return "Allow Location for Brim in System Settings → Privacy & Security" }
        guard let office = OfficeNetwork.saved else { return "No office Wi-Fi saved" }
        return "\(office): " + (OfficeNetwork.atOffice ? "on now" : "off, not connected")
    }

    private var moreContent: some View {
        group(nil) {
            linkRow("Open Claude usage", url: "https://claude.ai/settings/usage")
            divider()
            linkRow("Open Grok Bot billing", url: "https://cursor.com/v2/billing?host=desktop")
            divider()
            linkRow("Open Gemini / Antigravity", url: "https://antigravity.google/")
            divider()
            linkRow("Open Codex usage", url: "https://chatgpt.com/codex/settings/usage")
            if store.todoistConnected {
                divider()
                Button(action: { store.delegate?.disconnectTodoist(); store.todoistConnected = false }) {
                    Text("Disconnect Todoist").font(.system(size: 11)).foregroundStyle(Color.orange.opacity(0.9))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
            divider()
            Button(action: { store.delegate?.quit() }) {
                Text("Quit Brim").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
        }
    }

    private var enginePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Speech").font(.system(size: 10)).foregroundStyle(.secondary)
            if store.whisperAvailable {
                miniSegment(selection: $store.voiceEngine,
                            options: [("Whisper", "whisper"), ("On Mac", "device"), ("Server", "server")],
                            action: { store.applyVoiceEngine($0) })
            } else {
                miniSegment(selection: $store.voiceEngine, options: [("On Mac", "device"), ("Server", "server")],
                            action: { store.applyVoiceEngine($0) })
            }
        }
    }

    private var displayPicker: some View {
        miniSegment(selection: $store.displayMode,
                    options: [("Menu bar", "menuBar"), ("Touch Bar", "touchBar"), ("Simple", "touchBarSimple")],
                    action: { store.applyDisplayMode($0) })
    }

    private var numberStylePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Numbers").font(.system(size: 10)).foregroundStyle(.secondary)
            miniSegment(selection: $store.menuBarNumberStyle,
                        options: [("Standard", "standard"), ("Roman", "roman")],
                        action: { store.applyMenuBarNumberStyle($0) })
        }
    }

    private func group(_ title: String?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) { content() }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func divider() -> some View {
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
    }

    private func rowToggle(_ title: String, _ value: Binding<Bool>, apply: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.92))
            Spacer(minLength: 8)
            Toggle("", isOn: value)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .onChange(of: value.wrappedValue) { _, on in apply(on) }
        }
    }

    private func linkRow(_ title: String, url: String) -> some View {
        Button(action: { store.delegate?.openURL(url) }) {
            HStack {
                Text(title).font(.system(size: 11))
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
            }.foregroundStyle(.primary.opacity(0.85))
        }.buttonStyle(.plain)
    }

    private func moduleRow(_ module: BrimFeatures.Module) -> some View {
        let enabled = Binding(
            get: { BrimFeatures.enabled(module) },
            set: { BrimFeatures.setEnabled(module, $0) }
        )
        return rowToggle(BrimFeatures.menuTitle(module), enabled) { _ in }
    }

  // Two- or three-way mini segmented control, matching PanelTabs.
    private func miniSegment<T: Hashable>(selection: Binding<T>, options: [(String, T)], action: @escaping (T) -> Void) -> some View {
        let spring = Animation.spring(response: 0.35, dampingFraction: 0.86)
        return HStack(spacing: compact ? 1 : 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, pair in
                let selected = selection.wrappedValue == pair.1
                Button(action: { withAnimation(spring) { selection.wrappedValue = pair.1; action(pair.1) } }) {
                    Text(pair.0).font(.system(size: compact ? 9 : 10, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.black : Color.white.opacity(0.88))
                        .padding(.horizontal, compact ? 8 : 10).padding(.vertical, 4)
                        .background(selected ? Color.white.opacity(0.92) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }.buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}