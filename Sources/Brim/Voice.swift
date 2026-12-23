import AppKit
import AVFoundation
import ApplicationServices
import FoundationModels
import Speech

// Voice typing: double-press 🌐 (fn) anywhere, talk in Indonesian, English
// or a mix, then double-press 🌐 again. Fillers and repeated words are
// removed immediately. Optional on-device AI also fixes self-corrections
// and translates to English. The second 🌐 shows a preview; Return types
// it. Ending with "kirim" or "send" types the text and presses Return,
// with no preview. The final text stays on this Mac with Whisper or
// On Mac; Speech set to Server sends the recording to Apple.

// Listens to the microphone and turns speech into text with Apple's
// on-device dictation model (the same one macOS Dictation uses).
@available(macOS 26.0, *)
final class VoiceListener {
    var onText: (String) -> Void = { _ in }       // finalized + in-progress text
    var onFinalWord: (String) -> Void = { _ in }  // finalized text so far
    var onLevel: (Float) -> Void = { _ in }       // 0...1 loudness
    var onStatus: (String) -> Void = { _ in }

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var finalText = ""
    private(set) var volatileText = ""

    // Names and English words the Indonesian model might not expect.
    static let words = ["Brim", "Claude", "Claude Code", "Todoist", "Figma", "Grok", "T3", "Orca", "notch", "tab", "API", "token",
                        "commit", "merge", "main", "PR", "Wispr Flow", "Wispr", "Mac", "macOS", "MacBook", "Dictation", "Chrome",
                        "YouTube", "YouTube Music", "Jira", "Reminders", "iPhone", "Dynamic Island", "Touch Bar", "Google Chat",
                        "Google Calendar", "padding", "layout", "button", "slider", "deploy", "review", "design"]

    // Called once the microphone is recording; talking can start then.
    var onMicLive: () -> Void = {}
    // Every microphone buffer as recorded (Whisper keeps a copy).
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?

    // The microphone starts first and its audio waits in the stream, so
    // nothing said while the speech model gets ready is lost.
    func start(locale wanted: Locale) async throws {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw VoiceError("This language isn't available for dictation on this Mac.")
        }
        let transcriber = DictationTranscriber(locale: locale, contentHints: [],
                                               transcriptionOptions: [.punctuation],
                                               reportingOptions: [.volatileResults, .frequentFinalization],
                                               attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onStatus("Downloading the speech model…")
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw VoiceError("No audio format for the speech model.")
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        finalText = ""; volatileText = ""

        // 1. Microphone on right away.
        VoiceMic.prepare(engine)
        let node = engine.inputNode
        let tapFormat = node.outputFormat(forBus: 0)
        let micFormat = VoiceMic.monoFormat(tapFormat)
        guard micFormat.sampleRate > 0, let converter = AVAudioConverter(from: micFormat, to: format) else {
            throw VoiceError("No microphone found.")
        }
        VoiceDebug.begin(format: micFormat)
        node.installTap(onBus: 0, bufferSize: 2048, format: tapFormat) { [weak self] raw, _ in
            guard let self, let buffer = VoiceMic.mono(raw, micFormat) else { return }
            VoiceDebug.write(buffer)
            self.onBuffer?(buffer)
            self.onLevel(Self.level(buffer))
            let ratio = format.sampleRate / micFormat.sampleRate
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, out.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: out)) }
        }
        engine.prepare()
        try engine.start()
        onMicLive()

        // 2. Speech model; it catches up on the audio recorded meanwhile.
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        let context = AnalysisContext()
        context.contextualStrings[.general] = Self.words
        try? await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)
        results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    await MainActor.run {
                        guard let self else { return }
                        if result.isFinal {
                            self.finalText = Self.join(self.finalText, text)
                            self.volatileText = ""
                            self.onFinalWord(self.finalText)
                        } else {
                            self.volatileText = text
                        }
                        self.onText(Self.join(self.finalText, self.volatileText))
                    }
                }
            } catch {}
        }
        try await analyzer.start(inputSequence: stream)
    }

    // Stops listening and returns everything heard.
    func stop() async -> String {
        stopAudio()
        input?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        _ = await results?.value
        analyzer = nil
        return Self.join(finalText, volatileText)
    }

    func cancel() {
        stopAudio()
        input?.finish()
        results?.cancel()
        let analyzer = self.analyzer
        self.analyzer = nil
        Task { await analyzer?.cancelAndFinishNow() }
    }

    // Stops the microphone only (stop() then finishes the text).
    func stopRecording() { stopAudio() }

    private func stopAudio() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        VoiceDebug.end()
    }

    private static func join(_ a: String, _ b: String) -> String {
        [a, b].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += data[index] * data[index] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        return min(max((20 * log10(max(rms, 0.000_01)) + 50) / 40, 0), 1)
    }
}

struct VoiceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Instant cleanup without AI, in the language spoken: drops fillers
// (eh, em, hmm) and words or short phrases said twice in a row
// ("is it is it" → "is it").
enum QuickCleaner {
    static let fillers: Set<String> = ["eh", "ehm", "em", "emm", "hmm", "hm", "uh", "uhm", "um", "umm", "erm", "anu"]
    // Names the speech model often hears wrong, fixed after the fact
    // (pattern, case-insensitive → right spelling).
    static let fixes: [(String, String)] = [
        (#"\b(wiser|wisper|wispr|whisper|wispa|wisp|weser)( wes| was| wis)? (flow|flo|plow)\b"#, "Wispr Flow"),
        (#"\btodo ?ist\b|\bto do ist\b|\bto doist\b"#, "Todoist"),
        (#"\bfig ?ma\b"#, "Figma"),
        (#"\bclaud(e)? code\b|\bcloud code\b"#, "Claude Code"),
        (#"\bmac ?book\b"#, "MacBook"),
        (#"\bmac ?os\b"#, "macOS"),
        (#"\bios\b"#, "iOS"),
        (#"\biphone\b"#, "iPhone"),
        (#"\bipad\b"#, "iPad"),
        (#"\bdari mek\b|\bdari mac\b"#, "dari Mac"),
        // The speech model hears "Brim" as "dream". Only when the words
        // around it point to the app does it become Brim; "my dream" stays.
        (#"\b(brim|bream|breem|brem)\b"#, "Brim"),
        (#"\b(from|dari|di|ke|pakai|pake|buka|open|use|using|in|on|test|tes|aplikasi|app|about|tentang) (dream|dreams|bram)\b"#, "$1 Brim"),
        (#"\b(dream|dreams|bram)(?=( ?nya\b| app\b| panel\b| notch\b| tab\b| island\b| settings\b| sudah\b| udah\b| bisa\b| works?\b| is (working|good|great)\b))"#, "Brim"),
    ]
    static func fixNames(_ text: String) -> String {
        fixes.reduce(text) { result, fix in
            result.replacingOccurrences(of: fix.0, with: fix.1, options: [.regularExpression, .caseInsensitive])
        }
    }
    static func clean(_ text: String) -> String {
        func key(_ word: Substring) -> String { word.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        let text = fixNames(text)
        var words = text.split(whereSeparator: \.isWhitespace).filter { !fillers.contains(key($0)) }
        var changed = true
        while changed {
            changed = false
            for n in stride(from: 4, through: 1, by: -1) {
                var index = 0
                while index + 2 * n <= words.count {
                    let first = words[index..<index + n].map(key), second = words[index + n..<index + 2 * n].map(key)
                    if first == second && !first.allSatisfy(\.isEmpty) {
                        // Keep the second copy, which carries any closing punctuation.
                        words.removeSubrange(index..<index + n)
                        changed = true
                    } else { index += 1 }
                }
            }
        }
        var result = words.joined(separator: " ")
            .replacingOccurrences(of: #"\s+([,.!?])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"^[,.\s]+"#, with: "", options: .regularExpression)
        // Capitalize a normal first word ("hello" → "Hello"). A leading
        // camelCase name already has the spelling we want: raising its
        // first letter turns "macOS" into "MacOS" and "iOS" into "IOS".
        if let first = result.first, first.isLowercase {
            let firstWord = result.prefix { !$0.isWhitespace }
            if firstWord.filter(\.isLetter).allSatisfy(\.isLowercase) {
                result = first.uppercased() + result.dropFirst()
            }
        }
        return result
    }
}

// Turns messy speech into one clean English message with Apple's
// on-device model.
@available(macOS 26.0, *)
enum VoiceCleaner {
    static let instructions = """
    You clean up dictated speech. The speaker talks Indonesian, English or a mix. Output one clean English message.
    Rules:
    - Translate everything to natural English.
    - Drop repeated words, stutters and fillers (eh, em, hmm, apa ya, gitu, kayak, ya).
    - When the speaker corrects themselves ("eh bukan", "bukan bukan", "maksudnya", "I mean", "no wait"), keep ONLY the corrected version.
    - Keep every request, name and detail; never add new ones. Do not answer the message or comment on it.
    Examples:
    Input: jam tiga eh bukan jam empat ketemu di kantor
    Output: Meet at the office at four.
    Input: tolong cek cek file nya terus kirim ke ke Andi eh maksudnya ke Budi
    Output: Please check the file and send it to Budi.
    Reply with the output only.
    """
    static var available: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }
    static func prewarm() {
        guard available else { return }
        LanguageModelSession(instructions: instructions).prewarm()
    }
    static func clean(_ text: String) async -> String {
        guard available else { return text }
        let session = LanguageModelSession(instructions: instructions)
        guard let reply = try? await session.respond(to: text, options: GenerationOptions(temperature: 0)) else { return text }
        let cleaned = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
        return cleaned.isEmpty ? text : cleaned
    }
}

// Watches the keyboard (needs Accessibility): a double press of 🌐/fn, and
// Return / Esc while the preview is showing (those are kept from the app
// underneath). Also types the text into the focused app.
final class VoiceKeys {
    var onDoubleFn: () -> Void = {}
    // Return true to keep the key from the app underneath.
    var onKey: (_ code: Int64) -> Bool = { _ in false }
    private var tap: CFMachPort?
    private var fnDownAt: Date?
    private var otherKeyWhileFn = false
    private var lastFnTap: Date?

    static var trusted: Bool { AXIsProcessTrusted() }
    static func askForTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    var running: Bool { tap != nil }

    func start() -> Bool {
        if tap == nil { taskLog("voice keys trusted=\(Self.trusted)") }
        guard tap == nil, Self.trusted else { return tap != nil }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask), callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let keys = Unmanaged<VoiceKeys>.fromOpaque(refcon).takeUnretainedValue()
            return keys.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: refcon) else { taskLog("voice keys tap=failed"); return false }
        taskLog("voice keys tap=ok")
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        fnDownAt = nil
        lastFnTap = nil
        otherKeyWhileFn = false
    }

    // Returns true to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyDown {
            // macOS sends its own Globe key event (179) after each 🌐 press;
            // that's part of the press, not another key.
            if code == 179 || code == 63 { return false }
            if fnDownAt != nil { otherKeyWhileFn = true }
            lastFnTap = nil
            if event.getIntegerValueField(.eventSourceUserData) == Self.ownEvent { return false }
            return onKey(code)
        }
        // fn / 🌐 is key code 63; its flag says whether it went down or up.
        guard type == .flagsChanged, code == 63 else { return false }
        let now = Date()
        if event.flags.contains(.maskSecondaryFn) {
            fnDownAt = now
            otherKeyWhileFn = false
        } else if let down = fnDownAt {
            fnDownAt = nil
            guard !otherKeyWhileFn, now.timeIntervalSince(down) < 0.5 else { lastFnTap = nil; return false }
            if let last = lastFnTap, now.timeIntervalSince(last) < 0.6 {
                lastFnTap = nil
                DispatchQueue.main.async { self.onDoubleFn() }
            } else {
                lastFnTap = now
            }
        }
        return false
    }

    // Marks key presses Brim sends itself, so the tap lets them through.
    static let ownEvent: Int64 = 0x4252_494D

    // Types text by pasting it, then puts the clipboard back.
    static func type(_ text: String, thenReturn: Bool) {
        let board = NSPasteboard.general
        let saved = board.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        } ?? []
        board.clearContents()
        board.setString(text, forType: .string)
        press(9, flags: .maskCommand)                       // ⌘V
        if thenReturn {
            // Return a moment later, once apps like T3 and Orca have taken
            // the paste in; sent the plain way, which they accept as "send".
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pressReturn() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
        }
    }
    private static func pressReturn() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: down) else { continue }
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: ownEvent)
            event.post(tap: .cghidEventTap)
        }
    }
    // Presses a key like a hand would: with ⌘, the ⌘ key really goes down
    // first and up last (some apps, like Notes, ignore a bare ⌘ flag).
    private static func press(_ key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: ownEvent)
            event.post(tap: .cghidEventTap)
        }
        let command = flags.contains(.maskCommand)
        if command { post(55, true, .maskCommand) }
        post(key, true, flags)
        post(key, false, flags)
        if command { post(55, false, []) }
    }
}

// What VoiceTyping needs from a listener, on-device or Apple server.
protocol VoiceSource: AnyObject {
    var onText: (String) -> Void { get set }
    var onFinalWord: (String) -> Void { get set }
    var onLevel: (Float) -> Void { get set }
    var onStatus: (String) -> Void { get set }
    var onMicLive: () -> Void { get set }
    func start(locale: Locale) async throws
    func stop() async -> String
    func cancel()
}

@available(macOS 26.0, *)
extension VoiceListener: VoiceSource {}

// Apple's server speech recognition (the older Speech engine, like Mac
// Dictation for Indonesian): usually more accurate, needs internet, and the
// audio goes to Apple. One recording is limited to about a minute.
final class ServerListener: VoiceSource {
    var onText: (String) -> Void = { _ in }
    var onFinalWord: (String) -> Void = { _ in }
    var onLevel: (Float) -> Void = { _ in }
    var onStatus: (String) -> Void = { _ in }
    var onMicLive: () -> Void = {}

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var finished: CheckedContinuation<Void, Never>?
    private var done = false
    private var settle: DispatchWorkItem?

    func start(locale: Locale) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw VoiceError("Apple speech recognition isn't reachable. Check your internet connection.")
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw VoiceError("Allow Speech Recognition for Brim in System Settings → Privacy & Security.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = false
        request.addsPunctuation = true
        request.contextualStrings = VoiceListenerWords.all
        request.taskHint = .dictation
        self.request = request
        text = ""; done = false
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let result {
                    self.text = result.bestTranscription.formattedString
                    self.onText(self.text)
                    // Server results are the whole text so far and keep
                    // changing; treat it as settled after a short quiet spell.
                    self.settle?.cancel()
                    let snapshot = self.text
                    let work = DispatchWorkItem { [weak self] in self?.onFinalWord(snapshot) }
                    self.settle = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
                }
                if result?.isFinal == true || error != nil { self.finish() }
            }
        }
        VoiceMic.prepare(engine)
        let node = engine.inputNode
        let tapFormat = node.outputFormat(forBus: 0)
        let format = VoiceMic.monoFormat(tapFormat)
        guard format.sampleRate > 0 else { throw VoiceError("No microphone found.") }
        VoiceDebug.begin(format: format)
        node.installTap(onBus: 0, bufferSize: 2048, format: tapFormat) { [weak self] raw, _ in
            guard let buffer = VoiceMic.mono(raw, format) else { return }
            VoiceDebug.write(buffer)
            self?.request?.append(buffer)
            self?.onLevel(VoiceListenerWords.level(buffer))
        }
        engine.prepare()
        try engine.start()
        onMicLive()
    }

    func stop() async -> String {
        settle?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        VoiceDebug.end()
        request?.endAudio()
        if !done {
            // Wait for the final text, at most 3 seconds.
            await withCheckedContinuation { continuation in
                finished = continuation
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.finish() }
            }
        }
        task = nil; request = nil
        return text
    }

    func cancel() {
        settle?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        task?.cancel()
        task = nil; request = nil
        finish()
    }

    private func finish() {
        done = true
        settle?.cancel()
        finished?.resume()
        finished = nil
    }
}

// Shared bits for both listeners.
enum VoiceListenerWords {
    static var all: [String] {
        if #available(macOS 26.0, *) { return VoiceListener.words }
        return []
    }
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += data[index] * data[index] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        return min(max((20 * log10(max(rms, 0.000_01)) + 50) / 40, 0), 1)
    }
}

// Turns Apple voice processing (Voice Isolation) on or off before recording.
enum VoiceMic {
    static func prepare(_ engine: AVAudioEngine) {
        let node = engine.inputNode
        let on = VoiceTyping.isolation
        guard node.isVoiceProcessingEnabled != on else { return }
        do {
            try node.setVoiceProcessingEnabled(on)
            if on {
                // Keep other audio at normal volume while recording.
                node.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
            }
            taskLog("voice isolation=\(on) format=\(node.outputFormat(forBus: 0))")
        } catch {
            taskLog("voice isolation error=\(error)")
        }
    }

    // With voice processing on, the Mac mic reports several channels that all
    // carry the same cleaned voice; keep channel 0 so everything gets mono.
    static func monoFormat(_ format: AVAudioFormat) -> AVAudioFormat {
        guard format.channelCount > 1 else { return format }
        return AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1) ?? format
    }

    static func mono(_ buffer: AVAudioPCMBuffer, _ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard buffer.format.channelCount > 1 else { return buffer }
        guard let src = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let dst = out.floatChannelData else { return nil }
        out.frameLength = buffer.frameLength
        dst[0].update(from: src[0], count: Int(buffer.frameLength))
        return out
    }
}
