import Foundation

// Keeps Whisper loaded in the background (whisper-server, on this Mac only,
// listening on 127.0.0.1), so a recording is read in about a second instead
// of loading the model each time. Starts when voice typing is used, stops
// after two idle minutes and when Brim quits. Falls back to whisper-cli.
enum WhisperServer {
    // State is read under a lock and never waits on startup, so reading a
    // recording can always fall back right away.
    private static let lock = NSLock()
    private static var process: Process?
    private static var port = 0
    private static var ready = false
    private static var starting = false
    private static var generation = 0
    private static var idleWork: DispatchWorkItem?
    private static let queue = DispatchQueue(label: "brim.whisper.server")
    private static let pidFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/Brim/whisper-server.pid")

    static var binary: URL? {
        Bundle.main.resourceURL.map { $0.appendingPathComponent("whisper-server") }
            .flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
    }

    // Starts the server if it isn't running; returns at once.
    static func ensure() {
        lock.lock()
        idleWork?.cancel()
        idleWork = nil
        if starting || (process?.isRunning ?? false) { lock.unlock(); return }
        let session = generation
        starting = true
        lock.unlock()
        queue.async {
            defer { lock.lock(); if generation == session { starting = false }; lock.unlock() }
            guard let binary, FileManager.default.fileExists(atPath: Whisper.model.path) else { return }
            let newPort = Int.random(in: 18100...18999)
            let process = Process()
            process.executableURL = binary
            process.arguments = ["-m", Whisper.model.path, "-l", "auto", "-t", "4", "--host", "127.0.0.1", "--port", String(newPort), "-nt"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            lock.lock()
            guard generation == session else {
                lock.unlock()
                if process.isRunning { process.terminate() }
                return
            }
            self.process = process; port = newPort; ready = false
            try? String(process.processIdentifier).write(to: pidFile, atomically: true, encoding: .utf8)
            lock.unlock()
            taskLog("whisper server starting")
            // Wait until it answers (model loaded), up to 30 s.
            for _ in 0..<60 {
                Thread.sleep(forTimeInterval: 0.5)
                if ping(newPort) {
                    lock.lock()
                    if self.process === process { ready = true }
                    lock.unlock()
                    return
                }
                if !process.isRunning { return }
            }
        }
    }

    static func stop() {
        lock.lock()
        stopLocked()
        lock.unlock()
    }

    private static func stopLocked() {
        generation += 1
        starting = false
        idleWork?.cancel()
        idleWork = nil
        let running = process
        process = nil
        ready = false
        if let running {
            if running.isRunning { running.terminate() }
            // Process.terminate() can miss a helper started on the server
            // queue. SIGTERM still stops that pid.
            let pid = running.processIdentifier
            if pid > 1 {
                kill(pid, SIGTERM)
                #if os(Linux)
                // A helper started off the main thread can inherit a blocked
                // signal mask, so SIGTERM never arrives. SIGKILL still does.
                if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
                #endif
            }
            running.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: pidFile)
    }

    // Reads a WAV file; nil when the server isn't ready (caller falls back).
    static func transcribe(_ file: URL) async -> String? {
        let activePort = lock.withLock { ready && process?.isRunning == true ? port : nil }
        guard let port = activePort, let audio = try? Data(contentsOf: file) else { return nil }
        let boundary = "brim-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("response_format", "text")
        field("language", "auto")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/inference")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    private static func ping(_ port: Int) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        let done = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: request) { _, response, _ in
            ok = (response as? HTTPURLResponse) != nil
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 1.5)
        return ok
    }

    // Only count idle time after the recording and final transcription end.
    static func scheduleIdleStop() {
        lock.lock(); defer { lock.unlock() }
        guard starting || process != nil else { return }
        idleWork?.cancel()
        let work = DispatchWorkItem { stop() }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: work)
    }

    // A forced quit (including an upgrade) skips applicationWillTerminate.
    // Run once before enabling shortcuts, even if voice typing is disabled.
    static func cleanUpOrphan() {
        guard let binary else { return }
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8), let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/ps")
        check.arguments = ["-p", String(pid), "-o", "ppid=,comm="]
        let out = Pipe()
        check.standardOutput = out
        guard (try? check.run()) != nil else { return }
        check.waitUntilExit()
        guard let result = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) else { return }
        let fields = result.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 1)
        guard fields.count == 2, fields[0] == "1",
              fields[1].trimmingCharacters(in: .whitespaces) == binary.path else { return }
        if kill(pid, SIGTERM) == 0 { try? FileManager.default.removeItem(at: pidFile) }
    }
}
