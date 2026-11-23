import CoreLocation
import CoreWLAN
import Foundation

// Office mode (Apple voice isolation) can be Off, On, or At office: on only
// while the Mac is on the Wi-Fi saved as the office. macOS shows Wi-Fi names
// only to apps allowed Location; Brim asks once, when you save the office
// Wi-Fi, and never reads where you are.
enum OfficeNetwork {
    static let modeKey = "voiceIsolationMode"   // "off", "on", "auto"
    static let wifiKey = "officeWiFi"
    static let changed = Notification.Name("officeNetworkChanged")

    static var mode: String { UserDefaults.standard.string(forKey: modeKey) ?? "off" }
    static var saved: String? { UserDefaults.standard.string(forKey: wifiKey) }
    static var current: String? { CWWiFiClient.shared().interface()?.ssid() }
    static var atOffice: Bool { saved != nil && current == saved }
    static var isolationOn: Bool { mode == "on" || (mode == "auto" && atOffice) }

    static var allowed: Bool {
        switch CLLocationManager().authorizationStatus {
        case .notDetermined, .denied, .restricted: return false
        default: return true
        }
    }
    static var denied: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .denied || status == .restricted
    }

    // Saves the Wi-Fi the Mac is on now as the office (asks for Location first).
    static func saveCurrent() {
        if allowed { store(); return }
        Asker.shared.ask { store() }
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: wifiKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private static func store() {
        if let name = current { UserDefaults.standard.set(name, forKey: wifiKey) }
        taskLog("office wifi saved=\(current != nil)")
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private final class Asker: NSObject, CLLocationManagerDelegate {
        static let shared = Asker()
        private let manager = CLLocationManager()
        private var then: (() -> Void)?

        func ask(then: @escaping () -> Void) {
            self.then = then
            manager.delegate = self
            manager.requestWhenInUseAuthorization()
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            guard manager.authorizationStatus != .notDetermined else { return }
            DispatchQueue.main.async {
                if OfficeNetwork.allowed { self.then?() }
                self.then = nil
                NotificationCenter.default.post(name: OfficeNetwork.changed, object: nil)
            }
        }
    }
}
