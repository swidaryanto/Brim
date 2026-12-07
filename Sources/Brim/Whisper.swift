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
    // The live pass in flight, stopped when the final pass starts.
    private static var liveProcess: Process?
    private static let liveLock = NSLock()
    static func stopLivePass() {
        liveLock.lock(); defer { liveLock.unlock() }
        if let process = liveProcess, process.isRunning { process.terminate() }
        liveProcess = nil
    }

    static func transcribe(_ file: URL, live: Bool = false) async -> String? {
        // The warm server first (about a second); the command line otherwise.
        if let raw = await WhisperServer.transcribe(file) { return clean(raw) }
        guard let binary else { return nil }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe()
                process.executableURL = binary
                process.arguments = ["-m", model.path, "-l", "auto", "-nt", "-np", "-t", "4", "-f", file.path]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { done.resume(returning: nil); return }
                if live { liveLock.lock(); liveProcess = process; liveLock.unlock() }
                let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timeout.cancel()
                guard process.terminationStatus == 0, let raw = String(data: data, encoding: .utf8) else { done.resume(returning: nil); return }
                done.resume(returning: clean(raw))
            }
        }
    }

    // Drop markers like [BLANK_AUDIO] or (music), join the lines.
    static func clean(_ raw: String) -> String? {
        let text = raw.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty ? nil : sentenceCase(text)
    }

    // Indonesian and English only use Latin letters.
    static func looksLatin(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.isASCII || (0x00C0...0x024F).contains($0.value) || CharacterSet.punctuationCharacters.contains($0) || CharacterSet.whitespaces.contains($0) }
    }

    // Whisper sometimes answers in capitals on short clips; make that a
    // normal sentence. Mixed-case text is left alone. A fully shouted line
    // used to be lowercased in one pass, which also lowercased acronyms
    // ("CHECK THE API" → "Check the api", "OK THANKS" → "Ok thanks").
    static let acronyms: Set<String> = ["API", "PR", "BRI", "BCA", "AI", "UI", "UX", "URL", "HUD", "OK", "CEO", "HR", "QA", "PDF", "USB", "WIB", "MAC"]
    static func sentenceCase(_ text: String) -> String {
        let letters = text.filter(\.isLetter)
        let shouted = letters.count > 3 && letters == letters.uppercased()
        // Single shouted words ("TES ke tiga") and a fully shouted line share
        // one path so API, OK, PR and the rest stay capitals.
        var first = true
        return text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            defer { first = false }
            let core = String(word.filter(\.isLetter))
            if acronyms.contains(core) { return String(word) }
            let longShout = core.count >= 3 && core == core.uppercased()
            let shortShout = shouted && !core.isEmpty && core == core.uppercased()
            guard longShout || shortShout else { return String(word) }
            let lower = word.lowercased()
            return first ? lower.prefix(1).uppercased() + lower.dropFirst() : String(lower)
        }.joined(separator: " ")
    }

    // The very first run sets up the graphics shaders (~10 s); do it early
    // with half a second of silence so the first real use is fast.
    static func prewarm() {
        guard available else { return }
        WhisperServer.ensure()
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
    // Audio so far (16 kHz mono), re-read by Whisper every ~2 s so the notch
    // shows the same accurate words that will be typed.
    private var samples: [Float] = []
    private var refresh: Timer?
    private var busy = false
    private var whisperText: String?
    private var stopped = false
    private var textHandler: (String) -> Void = { _ in }
    private var appleText = ""

    // Whisper's words, then only the words Apple has heard beyond them (the
    // newest ones, not yet re-read by Whisper), so nothing shows twice.
    private func showLive() {
        if VoiceTyping.debugWords { taskLog("voice live apple=[\(appleText)] whisper=[\(whisperText ?? "-")]") }
        guard let whisper = whisperText else { textHandler(appleText); return }
        let covered = whisper.split(whereSeparator: \.isWhitespace).count
        let newer = appleText.split(whereSeparator: \.isWhitespace).dropFirst(covered)
        textHandler(newer.isEmpty ? whisper : whisper + " " + newer.joined(separator: " "))
    }
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    var onText: (String) -> Void { get { textHandler } set { textHandler = newValue } }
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
        samples = []; whisperText = nil; busy = false; stopped = false
        // Apple's words show instantly until Whisper's first pass is in;
        // after that, Whisper's text plus Apple's newest words in progress.
        live.onText = { [weak self] apple in
            guard let self else { return }
            self.appleText = apple
            self.showLive()
        }
        try await live.start(locale: locale)
        DispatchQueue.main.async {
            self.refresh = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.liveRefresh() }
        }
    }

    private func liveRefresh() {
        guard !busy, !stopped else { return }
        lock.lock(); let snapshot = samples; lock.unlock()
        guard snapshot.count > 24000 else { return }   // under 1.5 s: too short to read well
        busy = true
        let url = Whisper.recording.deletingLastPathComponent().appendingPathComponent("voice-live.wav")
        DispatchQueue.global(qos: .userInitiated).async {
            Self.write(snapshot, to: url)
            Task { @MainActor [weak self] in
                let text = await Whisper.transcribe(url, live: true)
                guard let self else { return }
                self.busy = false
                // A very short clip can be mistaken for another language and
                // come back in another script; keep the last good text then.
                guard !self.stopped, let text, Whisper.looksLatin(text) else { return }
                self.whisperText = text
                self.showLive()
            }
        }
    }

    private static func write(_ samples: [Float], to url: URL) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count) }
        try? FileManager.default.removeItem(at: url)
        guard let file = try? AVAudioFile(forWriting: url, settings: Whisper.wavSettings, commonFormat: .pcmFormatFloat32, interleaved: false) else { return }
        try? file.write(from: buffer)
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
        if error == nil, out.frameLength > 0 {
            try? file.write(from: out)
            if let data = out.floatChannelData?[0] { samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(out.frameLength))) }
        }
    }

    func stop() async -> String {
        stopped = true
        refresh?.invalidate()
        Whisper.stopLivePass()
        // Stop recording, then let Whisper read it while Apple's recognizer
        // winds down in parallel (its text is only the fallback).
        live.stopRecording()
        lock.lock(); file = nil; converter = nil; lock.unlock()
        let started = Date()
        async let appleText = live.stop()
        let whisper = await Whisper.transcribe(Whisper.recording)
        let apple = await appleText
        if let text = whisper, Whisper.looksLatin(text) {
            taskLog("voice whisper \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            if VoiceTyping.debugWords { taskLog("voice dry apple=\(apple) whisper=\(text)") }
            await MainActor.run { textHandler(text) }
            return text
        }
        taskLog("voice whisper failed, using Apple text")
        return apple
    }

    func cancel() {
        stopped = true
        refresh?.invalidate()
        Whisper.stopLivePass()
        live.cancel()
        lock.lock(); file = nil; converter = nil; lock.unlock()
    }
}
