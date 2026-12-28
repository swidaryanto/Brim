import AppKit
import OSLog

// What is playing on the Mac (any app or browser tab that reports to macOS
// Now Playing, e.g. music.youtube.com in Chrome). Recent macOS hides these
// details from apps like Brim, so a small helper bundled in the app reads
// them through /usr/bin/perl and streams one JSON line per change; play,
// pause, next, previous and seeking go back to it on stdin. See
// support/nowplaying/NowPlayingHelper.m.
final class NowPlaying: ObservableObject {
    @Published private(set) var title: String?
    @Published private(set) var artist: String?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = false
    // Position at `stamp`; elapsed(at:) moves it forward while playing.
    private var position: Double = 0
    private var stamp = Date()
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var restarts = 0

    var hasTrack: Bool { title != nil }
    func elapsed(at date: Date = Date()) -> Double {
        let value = position + (playing ? date.timeIntervalSince(stamp) : 0)
        return duration > 0 ? min(max(value, 0), duration) : max(value, 0)
    }

    func start() {
        guard process == nil, let resources = Bundle.main.resourceURL else { return }
        let script = resources.appendingPathComponent("nowplaying.pl"), library = resources.appendingPathComponent("libBrimNowPlaying.dylib")
        guard FileManager.default.fileExists(atPath: library.path) else { return }
        let process = Process(), output = Pipe(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script.path, library.path]
        process.standardOutput = output
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { self?.receive(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.process = nil
                self.input = nil
                self.buffer.removeAll()
                // Restart a few times if the helper stops unexpectedly.
                if self.restarts < 3 {
                    self.restarts += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.start() }
                }
            }
        }
        do { try process.run() } catch { return }
        self.process = process
        self.input = input.fileHandleForWriting
    }

    func togglePlayPause() {
        // Show the change at once; the helper confirms it shortly after.
        position = elapsed(); stamp = Date(); playing.toggle()
        send("toggle")
    }
    func next() { send("next") }
    func previous() { send("previous") }
    func seek(to seconds: Double) {
        position = seconds; stamp = Date()
        objectWillChange.send()
        send("seek \(seconds)")
    }
    private func send(_ command: String) {
        guard let input else { return }
        do {
            try input.write(contentsOf: Data((command + "\n").utf8))
        } catch {
            self.input = nil
            Logger(subsystem: "id.septian.brim", category: "NowPlaying").error("Music helper write failed")
        }
    }

    private func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<end]
            buffer.removeSubrange(buffer.startIndex...end)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { apply(object) }
        }
    }
    private func apply(_ info: [String: Any]) {
        guard let newTitle = info["title"] as? String else {
            title = nil; artist = nil; artwork = nil; playing = false; duration = 0
            return
        }
        if newTitle != title { artwork = nil }
        title = newTitle
        artist = info["artist"] as? String
        duration = (info["duration"] as? NSNumber)?.doubleValue ?? 0
        playing = ((info["rate"] as? NSNumber)?.doubleValue ?? 0) > 0
        position = (info["elapsed"] as? NSNumber)?.doubleValue ?? 0
        stamp = (info["timestamp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
        if let art = (info["artwork"] as? String).flatMap({ Data(base64Encoded: $0) }).flatMap(NSImage.init(data:)) { artwork = art }
    }
}

func timeText(_ seconds: Double) -> String {
    // A clock that steps backward, or a remaining time just below zero,
    // must not print "0:-1". Floor at the start of the track.
    let total = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", total / 60, total % 60)
}
