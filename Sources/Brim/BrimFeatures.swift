import Foundation

extension Notification.Name {
    static let brimModulesChanged = Notification.Name("brimModulesChanged")
    static let brimCaptureStealthChanged = Notification.Name("brimCaptureStealthChanged")
    static let brimScreenCaptureChanged = Notification.Name("brimScreenCaptureChanged")
    /// Posted when a second Brim process starts so the one already running can open the panel.
    static let brimFocusRequest = Notification.Name("id.septian.brim.focus")
}

// Which Brim areas stay on. All default to on.
enum BrimFeatures {
    enum Module: String, CaseIterable {
        case menuBarUsage, music, tasks, systemMoments, meetings, volumeBrightness
    }

    private static let modulePrefix = "module."
    static let hideFromCaptureKey = "stealthHideFromCapture"
    static let hideWhileSharedKey = "stealthHideWhileShared"
    static let hideMenuBarWhileSharedKey = "stealthHideMenuBarWhileShared"
    static let compactMusicKey = "compactMusicIsland"

    static func enabled(_ module: Module) -> Bool {
        if UserDefaults.standard.object(forKey: modulePrefix + module.rawValue) == nil { return true }
        return UserDefaults.standard.bool(forKey: modulePrefix + module.rawValue)
    }

    static func setEnabled(_ module: Module, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: modulePrefix + module.rawValue)
        NotificationCenter.default.post(name: .brimModulesChanged, object: nil)
    }

    static var hideFromCapture: Bool {
        get { UserDefaults.standard.object(forKey: hideFromCaptureKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: hideFromCaptureKey)
            NotificationCenter.default.post(name: .brimCaptureStealthChanged, object: nil)
        }
    }

    static var hideWhileShared: Bool {
        get { UserDefaults.standard.object(forKey: hideWhileSharedKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: hideWhileSharedKey)
            NotificationCenter.default.post(name: .brimCaptureStealthChanged, object: nil)
        }
    }

    static var hideMenuBarWhileShared: Bool {
        get { UserDefaults.standard.object(forKey: hideMenuBarWhileSharedKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: hideMenuBarWhileSharedKey)
            NotificationCenter.default.post(name: .brimCaptureStealthChanged, object: nil)
        }
    }

    static var showCompactMusic: Bool {
        get { UserDefaults.standard.object(forKey: compactMusicKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: compactMusicKey)
            NotificationCenter.default.post(name: .brimModulesChanged, object: nil)
        }
    }

    static func menuTitle(_ module: Module) -> String {
        switch module {
        case .menuBarUsage: return "Usage pills in menu bar"
        case .music: return "Music"
        case .tasks: return "Tasks & due alerts"
        case .systemMoments: return "Battery, charging & Claude back"
        case .meetings: return "Calendar meetings"
        case .volumeBrightness: return "Volume & brightness tab"
        }
    }

    static func settingsHint(_ module: Module) -> String? {
        switch module {
        case .menuBarUsage: return nil
        case .music: return "Now Playing tab and compact strip"
        case .tasks: return "Tasks tab and due-time alerts"
        case .systemMoments: return "Charging, low battery, Claude countdown"
        case .meetings: return "Meetings tab and soon/start alerts"
        case .volumeBrightness: return "Replaces the large system HUD"
        }
    }
}