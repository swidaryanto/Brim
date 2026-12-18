#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
test_file="$(mktemp /tmp/brim-battery.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
cat Sources/Brim/Power.swift Sources/Brim/BatteryMenu.swift > "$test_file"
cat >> "$test_file" <<'SWIFT'
extension BatteryMenu {
static func checkBatteryMenu() {
    _ = NSApplication.shared
    var state = PowerWatch.State(percent: 60, onAC: false, charging: false, minutesToFull: nil)
    assert(BatteryMenu.chargingText(state) == nil)
    state.onAC = true
    assert(BatteryMenu.chargingText(state) == "Battery Is Not Charging")
    state.charging = true
    assert(BatteryMenu.chargingText(state) == "Charging")
    state.minutesToFull = 75
    assert(BatteryMenu.chargingText(state)?.hasPrefix("Time to Full: ") == true)
    state.percent = 100
    assert(BatteryMenu.chargingText(state) == "Fully Charged")
    print("Passed: battery power, plugged in, charging, estimate and full")
    let controller = BatteryMenu()
    state.percent = 75
    controller.update(state)
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            for item in controller.menu.items.prefix(4) {
                let row = item.view!
                let label = row.subviews.first as! NSTextField
                assert(!item.isEnabled && label.isEnabled && label.stringValue == item.title)
                assert(!label.stringValue.isEmpty && row.bounds.contains(label.frame))
                let color = label.textColor!.usingColorSpace(.sRGB)!
                assert(color.alphaComponent > 0.8)
                assert(appearance == .aqua ? color.greenComponent < 0.25 : color.greenComponent > 0.75)
            }
        }
    }
    print("Passed: readable static battery labels in Light and Dark Mode")
    guard CommandLine.arguments.contains("--interactive"), let actual = PowerWatch.read() else { return }
    let button = NSButton(title: "", target: controller, action: #selector(BatteryMenu.toggle))
    var opened = false
    let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
        guard let menu = note.object as? NSMenu, menu.title == "Battery" else { return }
        let titles = menu.items.map { $0.title }
        assert(titles.first?.contains("\(actual.percent)%") == true)
        assert(titles.contains("Battery Settings…") && titles.contains("Battery Health…") && titles.contains("Open Activity Monitor"))
        opened = true
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let close = Timer(timeInterval: 0.6, repeats: false) { _ in controller.dismiss() }
    RunLoop.main.add(close, forMode: .common)
    button.performClick(nil)
    assert(opened)
    print("Passed: tap opens battery menu with live charge and shortcuts, then dismisses")
}
}
BatteryMenu.checkBatteryMenu()
SWIFT
swift "$test_file" "$@"
