import AVFoundation
import Foundation
import Speech

// Debug only (voiceDebug on): keeps the last recording on this Mac and can
// run it through every recognizer, to see which one hears it right.
// ~/Library/Logs/Brim/last-voice.caf
enum VoiceDebug {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Brim/last-voice.caf")
    private static var file: AVAudioFile?
    private static let lock = NSLock()

    static let benchDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Brim/bench")
    private static var take: URL?

    static func begin(format: AVAudioFormat) {
        let bench = VoiceTyping.benchmark
        guard VoiceTyping.debugWords || bench else { return }
        lock.lock(); defer { lock.unlock() }
        var target = url
        if bench {
            try? FileManager.default.createDirectory(at: benchDir, withIntermediateDirectories: true)
            let count = (try? FileManager.default.contentsOfDirectory(atPath: benchDir.path))?.filter { $0.hasSuffix(".caf") }.count ?? 0
            target = benchDir.appendingPathComponent(String(format: "%02d-%@.caf", count + 1, VoiceTyping.isolation ? "isolation" : "raw"))
            take = target
        }
        try? FileManager.default.removeItem(at: target)
        file = try? AVAudioFile(forWriting: target, settings: format.settings)
    }

    // Benchmark: one line per take in bench.csv (file, time, mode, kirim caught, text).
    static func logTake(heard: String, send: Bool) {
        lock.lock(); let current = take; take = nil; lock.unlock()
        guard VoiceTyping.benchmark, let current else { return }
        let csv = benchDir.appendingPathComponent("bench.csv")
        if !FileManager.default.fileExists(atPath: csv.path) {
            try? "file,time,mode,kirim,heard\n".write(to: csv, atomically: true, encoding: .utf8)
        }
        let mode = current.lastPathComponent.contains("isolation") ? "isolation" : "raw"
        let text = heard.replacingOccurrences(of: "\"", with: "'")
        let line = "\(current.lastPathComponent),\(ISO8601DateFormatter().string(from: Date())),\(mode),\(send),\"\(text)\"\n"
        if let handle = try? FileHandle(forWritingTo: csv) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        }
    }
    static func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        try? file?.write(from: buffer)
    }
    static func end() {
        lock.lock(); defer { lock.unlock() }
        file = nil
    }

    // `--analyze-voice [path]`: logs what each recognizer hears.
    static func analyze(_ path: String?) {
        let target = path.map { URL(fileURLWithPath: $0) } ?? url
        Task {
            if SFSpeechRecognizer.authorizationStatus() != .authorized {
                await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { _ in done.resume() } }
            }
            for (name, hint, words) in [("server dictation", SFSpeechRecognitionTaskHint.dictation, [String]()),
                                        ("server search", .search, []),
                                        ("server confirmation", .confirmation, []),
                                        ("server + words", .dictation, ["ketiga", "kedua", "pertama", "keempat"])] {
                taskLog("analyze \(name): \(await server(target, hint: hint, words: words))")
            }
            if #available(macOS 26.0, *), let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "id-ID")) {
                for (name, preset) in [("device short", DictationTranscriber.Preset.shortDictation), ("device long", .longDictation)] {
                    guard let file = try? AVAudioFile(forReading: target) else { continue }
                    let transcriber = DictationTranscriber(locale: locale, preset: preset)
                    guard let analyzer = try? await SpeechAnalyzer(inputAudioFile: file, modules: [transcriber], finishAfterFile: true) else { continue }
                    _ = analyzer
                    var out: [String] = []
                    do {
                        for try await result in transcriber.results where result.isFinal {
                            out.append(String(result.text.characters) + " {" + result.alternatives.prefix(4).map { String($0.characters) }.joined(separator: " | ") + "}")
                        }
                    } catch {}
                    taskLog("analyze \(name): \(out.joined(separator: " + "))")
                }
            }
            taskLog("analyze done")
        }
    }

    private static func server(_ url: URL, hint: SFSpeechRecognitionTaskHint, words: [String]) async -> String {
        await withCheckedContinuation { done in
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "id-ID")) else { done.resume(returning: "no recognizer"); return }
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.taskHint = hint
            request.contextualStrings = words
            request.addsPunctuation = true
            var answered = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !answered else { return }
                if let result, result.isFinal {
                    answered = true
                    done.resume(returning: result.transcriptions.prefix(5).map(\.formattedString).joined(separator: " | "))
                } else if let error {
                    answered = true
                    done.resume(returning: "error \(error.localizedDescription)")
                }
            }
        }
    }
}
