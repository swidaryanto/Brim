import AppKit

// A Touch Bar item has no on-screen anchor. Present a standard AppKit menu
// just below the menu bar on the display containing the pointer.
final class BatteryMenu: NSObject {
    private let menu = NSMenu(title: "Battery")
    private let charge = NSMenuItem()
    private let source = NSMenuItem()
    private let status = NSMenuItem()
    private let mode = NSMenuItem()
    private var showing = false

    override init() {
        super.init()
        menu.autoenablesItems = false
        // AppKit dims disabled menu titles. Static labels keep the system
        // foreground color without turning informational rows into actions.
        for item in [charge, source, status, mode] {
            let row = NSView(frame: NSRect(x: 0, y: 0, width: 224, height: 23))
            let label = NSTextField(labelWithString: "")
            label.textColor = .labelColor
            label.font = .systemFont(ofSize: 13, weight: item === charge ? .semibold : .regular)
            row.addSubview(label)
            item.view = row
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())
        add("Open Activity Monitor", symbol: "waveform.path.ecg", action: #selector(openMonitor))
        add("Battery Health…", symbol: "heart", action: #selector(openHealth))
        add("Battery Settings…", symbol: "gearshape", action: #selector(openSettings))
    }

    private func setText(_ text: String, on item: NSMenuItem) {
        item.title = text
        guard let row = item.view, let label = row.subviews.first as? NSTextField else { return }
        label.stringValue = text
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: 14, y: floor((row.frame.height - label.frame.height) / 2)))
        row.setFrameSize(NSSize(width: max(224, label.frame.maxX + 14), height: row.frame.height))
    }

    private func add(_ title: String, symbol: String, action: Selector) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    static func chargingText(_ state: PowerWatch.State) -> String? {
        guard state.onAC else { return nil }
        if state.percent >= 100 { return "Fully Charged" }
        guard state.charging else { return "Battery Is Not Charging" }
        guard let minutes = state.minutesToFull, minutes > 0 else { return "Charging" }
        let duration = DateComponentsFormatter()
        duration.allowedUnits = [.hour, .minute]
        duration.unitsStyle = .abbreviated
        duration.zeroFormattingBehavior = .dropAll
        guard let time = duration.string(from: TimeInterval(minutes * 60)) else { return "Charging" }
        return "Time to Full: \(time)"
    }

    func update(_ state: PowerWatch.State?) {
        guard let state else { dismiss(); return }
        setText("Battery   \(state.percent)%", on: charge)
        setText(state.onAC ? "Power Source: Power Adapter" : "Power Source: Battery", on: source)
        let detail = Self.chargingText(state)
        setText(detail ?? "", on: status)
        status.isHidden = detail == nil
        setText(ProcessInfo.processInfo.isLowPowerModeEnabled ? "Low Power Mode: On" : "Low Power Mode: Off", on: mode)
    }

    @objc func toggle() {
        if showing { dismiss(); return }
        let pointer = NSEvent.mouseLocation
        guard let state = PowerWatch.read(),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        update(state)
        let frame = screen.visibleFrame
        let anchor = NSPoint(x: frame.maxX - menu.size.width - 8, y: frame.maxY - 4)
        showing = true
        defer { showing = false }
        menu.popUp(positioning: nil, at: anchor, in: nil)
    }

    func dismiss() {
        if showing { menu.cancelTracking() }
    }

    @objc private func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
    }

    @objc private func openHealth() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension?batteryhealth")!)
    }

    @objc private func openMonitor() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}
