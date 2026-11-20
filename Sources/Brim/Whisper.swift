import AVFoundation
import Foundation

// Whisper speech recognition (whisper.cpp, runs on this Mac, offline). It is
// the most accurate for Indonesian and mixed Indonesian/English: Apple's
// engines turn "ketiga" into "tiga", Whisper doesn't. Apple's on-device
// recognizer still shows the words live and spots "kirim"; when you stop,
// Whisper writes the final text from the same recording (~1 second).
enum Whisper {
    static var binary: URL? {
        Bundle.main.resourceURL.map { $0.appendingPathComponent("whisper-cli") }
            .flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
    }
    static let model = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Brim/ggml-small.bin")
    static var available: Bool { binary != nil && FileManager.default.fileExists(atPath: model.path) }
    static let recording = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/Brim/voice.wav")

    // Runs Whisper on a 16 kHz WAV file. Language is detected per recording,
    // so English stays English and Indonesian stays Indonesian.
    static func transcribe(_ file: URL) async -> String? {
        guard let binary else { return nil }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe()
                process.executableURL = binary
                process.arguments = ["-m", model.path, "-l", "auto", "-nt", "-np", "-t", "4", "-f", file.path]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { done.resume(returning: nil); return }
                let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timeout.cancel()
                guard process.terminationStatus == 0, let raw = String(data: data, encoding: .utf8) else { done.resume(returning: nil); return }
                // Drop markers like [BLANK_AUDIO] or (music), join the lines.
                let text = raw.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)"#, with: " ", options: .regularExpression)
                    .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.joined(separator: " ")
                done.resume(returning: text.isEmpty ? nil : text)
            }
        }
    }

    // The very first run sets up the graphics shaders (~10 s); do it early
    // with half a second of silence so the first real use is fast.
    static func prewarm() {
        guard available else { return }
        DispatchQueue.global(qos: .utility).async {
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Brim/warm.wav")
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000),
                  let file = try? AVAudioFile(forWriting: url, settings: wavSettings) else { return }
            buffer.frameLength = 8000
            try? file.write(from: buffer)
            Task { _ = await transcribe(url) }
        }
    }

    static let wavSettings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                                             AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                             AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
}

// Records 16 kHz mono audio for Whisper while Apple's recognizer listens.
@available(macOS 26.0, *)
final class WhisperListener: VoiceSource {
    private let live = VoiceListener()
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    var onText: (String) -> Void { get { live.onText } set { live.onText = newValue } }
    var onFinalWord: (String) -> Void { get { live.onFinalWord } set { live.onFinalWord = newValue } }
    var onLevel: (Float) -> Void { get { live.onLevel } set { live.onLevel = newValue } }
    var onStatus: (String) -> Void { get { live.onStatus } set { live.onStatus = newValue } }
    var onMicLive: () -> Void { get { live.onMicLive } set { live.onMicLive = newValue } }

    func start(locale: Locale) async throws {
        try? FileManager.default.createDirectory(at: Whisper.recording.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: Whisper.recording)
        file = try AVAudioFile(forWriting: Whisper.recording, settings: Whisper.wavSettings,
                               commonFormat: .pcmFormatFloat32, interleaved: false)
        live.onBuffer = { [weak self] buffer in self?.record(buffer) }
        try await live.start(locale: locale)
    }

    private func record(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let file else { return }
        if converter == nil { converter = AVAudioConverter(from: buffer.format, to: target) }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 { try? file.write(from: out) }
    }

    func stop() async -> String {
        let apple = await live.stop()
        lock.lock(); file = nil; converter = nil; lock.unlock()
        let started = Date()
        if let text = await Whisper.transcribe(Whisper.recording) {
            taskLog("voice whisper \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            if VoiceTyping.debugWords { taskLog("voice dry apple=\(apple) whisper=\(text)") }
            return text
        }
        taskLog("voice whisper failed, using Apple text")
        return apple
    }

    func cancel() {
        live.cancel()
        lock.lock(); file = nil; converter = nil; lock.unlock()
    }
}
