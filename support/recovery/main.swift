import Foundation
import Darwin

// One launchd job per running instance. The kernel wakes us only on exit.
func waitForExit(_ pid: pid_t) throws -> Int {
    let queue = kqueue()
    guard queue >= 0 else { throw POSIXError(.EIO) }
    defer { close(queue) }
    var request = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC),
                         flags: UInt16(EV_ADD | EV_ONESHOT),
                         fflags: UInt32(NOTE_EXIT) | UInt32(NOTE_EXITSTATUS),
                         data: 0, udata: nil)
    var result = kevent()
    guard kevent(queue, &request, 1, &result, 1, nil) == 1,
          result.flags & UInt16(EV_ERROR) == 0,
          result.fflags & UInt32(NOTE_EXITSTATUS) != 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    return result.data
}

func monitor(pid: pid_t, app: URL, directory: URL) throws {
    let log = directory.appendingPathComponent("recovery.log")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    func record(_ message: String) throws {
        var history = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        if history.utf8.count > 65536 { history = "" }
        history += "\(Date().ISO8601Format()) pid=\(pid) \(message)\n"
        try Data(history.utf8).write(to: log, options: .atomic)
    }

    let status: Int
    do { status = try waitForExit(pid) }
    catch {
        try record("monitor failed code=\((error as NSError).code)")
        return
    }
    guard status != 0 else { return }
    let signal = status & 0x7f
    try record(signal == 0 ? "exit=\(status >> 8)" : "signal=\(signal)")

    let state = directory.appendingPathComponent("recovery-attempts.json")
    let now = Date().timeIntervalSince1970
    var attempts = [Double]()
    if FileManager.default.fileExists(atPath: state.path) {
        attempts = try JSONDecoder().decode([Double].self, from: Data(contentsOf: state))
    }
    attempts.removeAll { $0 <= now - 300 || $0 > now }
    guard attempts.count < 3 else {
        try record("restart limit reached")
        return
    }
    guard FileManager.default.fileExists(atPath: app.path) else { return }
    attempts.append(now)
    try JSONEncoder().encode(attempts).write(to: state, options: .atomic)
    try record("restart attempt=\(attempts.count)")
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", app.path]
    try open.run()
    open.waitUntilExit()
    if open.terminationStatus != 0 { try record("open failed status=\(open.terminationStatus)") }
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let pid = pid_t(arguments[1]), pid > 1 else { exit(1) }
let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Brim")
do {
    try monitor(pid: pid, app: URL(fileURLWithPath: arguments[2]), directory: directory)
} catch {
    exit(1)
}
