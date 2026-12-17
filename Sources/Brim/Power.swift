import Foundation
import IOKit.ps

// Watches the battery: tells when the charger is plugged in, and when the
// battery drops to 20% and 10% while unplugged (once each per discharge).
final class PowerWatch {
    struct State: Equatable { var percent: Int; var onAC: Bool; var charging: Bool; var minutesToFull: Int? }
    var onBatteryChange: (State?) -> Void = { _ in }
    var onPlugged: (State) -> Void = { _ in }
    var onLow: (Int) -> Void = { _ in }
    private var last: State?
    private var warned = Set<Int>()
    private var source: CFRunLoopSource?

    static func read() -> State? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for item in list {
            guard let description = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let toFull = description[kIOPSTimeToFullChargeKey] as? Int
            return State(percent: Int((Double(current) / Double(max) * 100).rounded()),
                         onAC: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                         charging: description[kIOPSIsChargingKey] as? Bool ?? false,
                         minutesToFull: toFull.flatMap { $0 > 0 ? $0 : nil })
        }
        return nil
    }

    func start() {
        last = Self.read()
        onBatteryChange(last)
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerWatch>.fromOpaque(context).takeUnretainedValue().changed()
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    private func changed() {
        let state = Self.read()
        if state?.percent != last?.percent || state?.charging != last?.charging {
            onBatteryChange(state)
        }
        guard let now = state else { last = nil; return }
        defer { last = now }
        if now.onAC {
            warned.removeAll()
            if last.map({ !$0.onAC }) ?? false { onPlugged(now) }
            return
        }
        // One warning per level; dropping straight past both shows just one.
        if now.percent <= 10, !warned.contains(10) {
            warned.formUnion([10, 20])
            onLow(now.percent)
        } else if now.percent <= 20, !warned.contains(20) {
            warned.insert(20)
            onLow(now.percent)
        }
    }
}
