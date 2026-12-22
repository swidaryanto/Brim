import AppKit
import CoreGraphics

// Keeps Brim overlays out of screen capture and optionally tucked away while
// the display is being shared or recorded.
final class CaptureStealth {
    static let shared = CaptureStealth()
    private let windows = NSHashTable<NSWindow>.weakObjects()
    private var timer: Timer?
    private(set) var screenIsShared = false

    private init() {}

    func track(_ window: NSWindow) {
        windows.add(window)
        apply(to: window)
    }

    func applyAll() {
        for window in windows.allObjects { apply(to: window) }
    }

    func apply(to window: NSWindow) {
        window.sharingType = BrimFeatures.hideFromCapture ? .none : .readOnly
    }

    func start() {
        timer?.invalidate()
        guard BrimFeatures.hideWhileShared else {
            timer = nil
            screenIsShared = false
            return
        }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let shared = Self.screenIsBeingCaptured
        guard shared != screenIsShared else { return }
        screenIsShared = shared
        NotificationCenter.default.post(name: .brimScreenCaptureChanged, object: nil, userInfo: ["shared": shared])
    }

    private static var screenIsBeingCaptured: Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let flag = dict["kCGSSessionScreenIsCaptured"] as? Bool { return flag }
        if let flag = dict["kCGSSessionScreenIsCaptured"] as? Int { return flag != 0 }
        if let flag = dict["CGSSessionScreenIsCaptured"] as? Int { return flag != 0 }
        return false
    }
}