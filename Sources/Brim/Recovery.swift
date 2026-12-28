import Foundation
import OSLog

enum Recovery {
    static func start() {
        let app = Bundle.main.bundleURL
        let helper = app.appendingPathComponent("Contents/Helpers/BrimRecovery")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            let label = "id.septian.brim.recovery"
            let domain = "gui/\(getuid())"
            // This job watches one PID. Never register it as a login item.
            let job: [String: Any] = [
                "Label": label,
                "ProgramArguments": [helper.path, String(pid), app.path],
                "RunAtLoad": true
            ]
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("brim-\(UUID().uuidString).plist")
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
                try data.write(to: file, options: .atomic)
                defer { try? FileManager.default.removeItem(at: file) }
                // Remove the previous completed job before arming the new one.
                _ = try launchctl(["bootout", "\(domain)/\(label)"])
                let status = try launchctl(["bootstrap", domain, file.path])
                if status != 0 { throw NSError(domain: "launchctl", code: Int(status)) }
            } catch {
                Logger(subsystem: "id.septian.brim", category: "Recovery")
                    .error("Could not start exit monitor: \(error.localizedDescription)")
            }
        }
    }

    private static func launchctl(_ arguments: [String]) throws -> Int32 {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        command.arguments = arguments
        command.standardError = FileHandle.nullDevice
        try command.run()
        command.waitUntilExit()
        return command.terminationStatus
    }
}
