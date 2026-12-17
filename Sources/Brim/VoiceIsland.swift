import AppKit
import AVFoundation
import Speech
import SwiftUI

final class VoiceModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case preparing(String)
        case listening(since: Date)
        case cleaning
        case preview(text: String, send: Bool)
        case failed(String)
        case sent(String)
    }
    @Published var phase: Phase = .idle
    @Published var live = ""
    @Published var level: Float = 0
    @Published var open = false
    // AI cleanup and translation (slower); otherwise the instant cleanup.
    @Published var useAI = UserDefaults.standard.bool(forKey: VoiceTyping.aiKey)
    // Speech engine: "whisper" (most accurate, offline), "device" (Apple on
    // this Mac) or "server" (Apple's servers, online).
    @Published var engine = VoiceModel.storedEngine
    var useServer: Bool { engine == "server" }
    static var storedEngine: String {
        if let saved = UserDefaults.standard.string(forKey: VoiceTyping.engineKey) { return saved }
        return Whisper.available ? "whisper" : "device"
    }
}

// The notch while voice typing: grows like the Dynamic Island and shows
// what's happening, so you always know it's still listening.
private struct VoiceHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct VoiceIslandView: View {
    @ObservedObject var voice: VoiceModel
    @ObservedObject var model: QuotaModel
    // The shape follows the content's real height, with even space above
    // and below it.
    @State private var contentHeight: CGFloat = 52
    static let width: CGFloat = 440
    var body: some View {
        let open = voice.open
        ZStack(alignment: .top) {
            BrimShape(model: model, width: open ? Self.width : model.restWidth,
                      height: open ? model.headroom + contentHeight : model.pillHeight, card: open)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: contentHeight)
            content
                .padding(.horizontal, 24).padding(.vertical, 14)
                .frame(width: Self.width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { Color.clear.preference(key: VoiceHeightKey.self, value: $0.size.height) })
                .onPreferenceChange(VoiceHeightKey.self) { height in if height > 0 { contentHeight = max(ceil(height), 52) } }
                .padding(.top, model.shapeTop + model.headroom)
                .opacity(open ? 1 : 0)
                .animation(open ? .easeOut(duration: 0.18).delay(0.08) : .easeIn(duration: 0.08), value: open)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch voice.phase {
        case .idle: EmptyView()
        case .preparing(let message):
            row(symbol: "waveform", tint: .white, title: message, detail: nil, busy: true)
        case .listening(let since):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    PulsingDot()
                    LevelBars(level: voice.level)
                    Text("Listening").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(timeText(context.date.timeIntervalSince(since))).font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Text("🌐🌐 done · esc cancel").font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                }
                Text(voice.live.isEmpty ? "Talk in Indonesian or English…" : String(voice.live.suffix(140)))
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(voice.live.isEmpty ? 0.35 : 0.75))
                    .lineLimit(2).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .cleaning:
            row(symbol: voice.useAI ? "sparkles" : "waveform", tint: voice.useAI ? .yellow : .white,
                title: voice.useAI ? "Cleaning up and translating…" : "Finishing…", detail: String(voice.live.suffix(70)), busy: true)
        case .preview(let text, let send):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Color.yellow)
                    Text("Ready").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    key("↩", send ? "Insert & send" : "Insert")
                    key("esc", "Cancel")
                }
                Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            }
        case .sent(let text):
            row(symbol: "checkmark.circle.fill", tint: .green, title: "Sent", detail: text, busy: false)
        case .failed(let message):
            row(symbol: "exclamationmark.triangle.fill", tint: .orange, title: message, detail: nil, busy: false)
        }
    }
    private func row(symbol: String, tint: Color, title: String, detail: String?, busy: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(tint)
                .symbolEffect(.pulse, isActive: busy)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).lineLimit(1).truncationMode(.head)
                }
            }
            Spacer(minLength: 0)
        }
    }
    private func key(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.system(size: 10, weight: .semibold)).padding(.horizontal, 5).frame(height: 16)
                .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
            Text(label).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
        }.foregroundStyle(.white)
    }
}

private struct PulsingDot: View {
    @State private var on = false
    var body: some View {
        Circle().fill(Color.red).frame(width: 8, height: 8)
            .opacity(on ? 1 : 0.35)
            .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

// Bars that follow how loud you talk.
private struct LevelBars: View {
    var level: Float
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    let wobble = (sin(t * (7 + Double(index) * 2.3) + Double(index)) + 1) / 2
                    Capsule().fill(Color.white.opacity(0.85))
                        .frame(width: 2.5, height: 3 + CGFloat(level) * 13 * CGFloat(0.4 + 0.6 * wobble))
                }
            }.frame(height: 16).animation(.linear(duration: 0.08), value: level)
        }
    }
}

// Runs voice typing: keys, listening, cleanup, preview, typing.
final class VoiceTyping {
    let voice = VoiceModel()
    private let model: QuotaModel
    private let keys = VoiceKeys()
    private let panel: VoicePanel
    private var listener: VoiceSource?
    private var trustTimer: Timer?
    private var limitWork: DispatchWorkItem?
    private var sendWork: DispatchWorkItem?
    // For "kirim" as a command: when the last new word (other than
    // kirim) came in, and whether this kirim had a pause before it.
    private var lastWordAt = Date(), lastWordCount = 0
    private var sendArmed: Bool?
    static let pauseBeforeSend: TimeInterval = 0.5, quietAfterSend: TimeInterval = 1.2
    var willShow: () -> Void = {}
    var didHide: () -> Void = {}
    // Recording starts (true) or stops (false): music pauses meanwhile, so
    // the microphone doesn't pick it up.
    var recording: (Bool) -> Void = { _ in }

    static let enabledKey = "voiceTyping", aiKey = "voiceAI", engineKey = "voiceEngine"
    // --test-voice-dry: log what was heard instead of typing it (for testing).
    static let dryRun = CommandLine.arguments.contains("--test-voice-dry")
    // `defaults write id.septian.brim voiceDebug -bool true`: also log the
    // words heard (on this Mac only), to find dropped words. Off by default.
    static var debugWords: Bool { dryRun || UserDefaults.standard.bool(forKey: "voiceDebug") }
    // Apple voice processing on the mic (noise and echo removal), for noisy rooms.
    static var isolation: Bool { OfficeNetwork.isolationOn }
    // `defaults write id.septian.brim voiceBenchmark -bool true`: keep every
    // recording in ~/Library/Logs/Brim/bench/ with a line in bench.csv.
    static var benchmark: Bool { UserDefaults.standard.bool(forKey: "voiceBenchmark") }
    static var supported: Bool { if #available(macOS 26.0, *) { return true } else { return false } }
    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }
    var active: Bool { voice.phase != .idle }

    init(model: QuotaModel) {
        self.model = model
        panel = VoicePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: VoiceIslandView(voice: voice, model: model))
        host.sizingOptions = []
        panel.contentView = host
        CaptureStealth.shared.track(panel)
        keys.onDoubleFn = { [weak self] in self?.toggle() }
        keys.onKey = { [weak self] code in self?.key(code) ?? false }
    }

    func setEngine(_ engine: String) {
        UserDefaults.standard.set(engine, forKey: Self.engineKey)
        voice.engine = engine
        if engine == "server", SFSpeechRecognizer.authorizationStatus() == .notDetermined { SFSpeechRecognizer.requestAuthorization { _ in } }
        if engine != "whisper" {
            if #available(macOS 26.0, *), listener is WhisperListener { cancel() }
            WhisperServer.stop()
        }
    }

    func setAI(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.aiKey)
        voice.useAI = on
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start(); return }
        trustTimer?.invalidate()
        trustTimer = nil
        keys.stop()
        if active { cancel() }
        WhisperServer.stop()
    }

    // Turns on the 🌐🌐 shortcut. Asks for Accessibility once, then waits
    // until it is allowed.
    func start() {
        guard enabled, Self.supported else { return }
        if keys.start() { return }
        VoiceKeys.askForTrust()
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if self.keys.start() { timer.invalidate() }
        }
    }

    func toggle() {
        guard enabled else { return }
        taskLog("voice toggle phase=\(voice.phase)")
        switch voice.phase {
        case .idle, .failed: begin()
        case .listening: finish(send: false)
        case .preview: insert()
        default: break
        }
    }

    // Esc cancels; Return inserts the preview. Other keys go through, and
    // typing something else closes the preview.
    private func key(_ code: Int64) -> Bool {
        switch voice.phase {
        case .listening, .preparing, .cleaning:
            if code == 53 { cancel(); return true }
        case .preview:
            if code == 36 || code == 76 { DispatchQueue.main.async { self.insert() }; return true }
            if code == 53 { DispatchQueue.main.async { self.close() }; return true }
            DispatchQueue.main.async { self.close() }
        default: break
        }
        return false
    }

    private func begin() {
        guard #available(macOS 26.0, *) else { return }
        show(.preparing("Getting ready…"))
        Task { @MainActor in
            let mic = await AVCaptureDevice.requestAccess(for: .audio)
            taskLog("voice mic=\(mic)")
            guard enabled, case .preparing = voice.phase else { return }
            guard mic else {
                fail("Allow Microphone for Brim in System Settings → Privacy & Security.")
                return
            }
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { _ in done.resume() } }
            }
            guard enabled, case .preparing = voice.phase else { return }
            if voice.useAI { VoiceCleaner.prewarm() }
            // Apple server (more accurate, online) or on this Mac.
            let engine = voice.engine == "whisper" && !Whisper.available ? "device" : voice.engine
            if engine == "whisper" { WhisperServer.ensure() }
            let listener: VoiceSource
            switch engine {
            case "server": listener = ServerListener()
            case "whisper": listener = WhisperListener()
            default: listener = VoiceListener()
            }
            self.listener = listener
            taskLog("voice engine=\(engine)")
            listener.onStatus = { [weak self] message in DispatchQueue.main.async { self?.voice.phase = .preparing(message) } }
            listener.onLevel = { [weak self] level in DispatchQueue.main.async { self?.voice.level = level } }
            lastWordAt = Date(); lastWordCount = 0; sendArmed = nil
            listener.onText = { [weak self] text in
                guard let self else { return }
                self.voice.live = text
                // "kirim" / "send" works as a command, not a word in a sentence:
                // it counts only after a short pause before it, and sends only
                // after 1.2 s of quiet after it. Talking on ("kirim ke Budi")
                // keeps recording.
                self.sendWork?.cancel()
                let now = Date()
                guard Self.endsWithSend(text) else {
                    let count = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count
                    if count != self.lastWordCount { self.lastWordCount = count; self.lastWordAt = now }
                    self.sendArmed = nil
                    return
                }
                if self.sendArmed == nil { self.sendArmed = now.timeIntervalSince(self.lastWordAt) >= Self.pauseBeforeSend }
                guard self.sendArmed == true else { return }
                let work = DispatchWorkItem { [weak self] in self?.finish(send: true) }
                self.sendWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.quietAfterSend, execute: work)
            }
            // Show "Listening" as soon as the mic records, before the model is ready.
            listener.onMicLive = { [weak self] in
                DispatchQueue.main.async {
                    guard let self, case .preparing = self.voice.phase else { return }
                    taskLog("voice listening")
                    NSSound(named: "Tink")?.play()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { self.voice.phase = .listening(since: Date()) }
                }
            }
            listener.onFinalWord = { [weak self] text in
                // Ending with "kirim" or "send" stops and sends after inserting.
                if Self.debugWords { taskLog("voice dry final=\(text)") }
                if Self.endsWithSend(text) { self?.finish(send: true) }
            }
            do {
                voice.live = ""
                try await listener.start(locale: Locale(identifier: "id-ID"))
                guard self.listener === listener else { listener.cancel(); return }
                switch voice.phase {
                case .listening, .cleaning: break
                default: listener.cancel(); return
                }
                // Stop on its own after 3 minutes (55 seconds with Apple's
                // server, which allows about a minute per recording).
                let work = DispatchWorkItem { [weak self] in self?.finish(send: false) }
                limitWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + (voice.useServer ? 55 : 180), execute: work)
            } catch {
                taskLog("voice start error=\(error)")
                guard self.listener === listener else { return }
                listener.cancel()
                self.listener = nil
                WhisperServer.scheduleIdleStop()
                fail(error.localizedDescription)
            }
        }
    }

    private func finish(send wanted: Bool) {
        var send = wanted
        guard case .listening = voice.phase, let listener else { return }
        limitWork?.cancel()
        sendWork?.cancel()
        NSSound(named: "Pop")?.play()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { voice.phase = .cleaning }
        Task { @MainActor in
            // Keep recording a moment, so the last word isn't cut off.
            try? await Task.sleep(nanoseconds: wanted ? 150_000_000 : 600_000_000)
            guard self.listener === listener else { return }
            var heard = await listener.stop()
            guard self.listener === listener else { return }
            WhisperServer.scheduleIdleStop()
            if Self.debugWords { taskLog("voice dry heard=\(heard)") }
            VoiceDebug.logTake(heard: heard, send: wanted || Self.endsWithSend(heard))
            self.listener = nil
            // Ending with "kirim" / "send" means send, however it was stopped.
            if Self.endsWithSend(heard) { heard = Self.dropSendWord(heard); send = true }
            // Stopped by saying "kirim": anything said after it (in the short
            // extra recording) is not part of the message.
            else if wanted, let cut = Self.beforeLastSendWord(heard) { heard = cut }
            guard !heard.trimmingCharacters(in: .whitespaces).isEmpty else { close(); return }
            voice.live = heard
            var clean = QuickCleaner.clean(heard)
            if voice.useAI, #available(macOS 26.0, *) { clean = await VoiceCleaner.clean(QuickCleaner.fixNames(heard)) }
            guard enabled, voice.phase == .cleaning else { return }
            taskLog("voice done send=\(send)")
            // Said "kirim": no preview, type it and press Return right away.
            if Self.debugWords { taskLog("voice dry typed=\(clean)") }
            if send {
                // Type and send now; the notch shows what was sent for a moment.
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { voice.phase = .sent(clean) }
                if !Self.dryRun { VoiceKeys.type(clean, thenReturn: true) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                    if case .sent = self?.voice.phase { self?.close() }
                }
                return
            }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { voice.phase = .preview(text: clean, send: false) }
        }
    }

    private func insert() {
        guard case .preview(let text, let send) = voice.phase else { return }
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { VoiceKeys.type(text, thenReturn: send) }
    }

    private func cancel() {
        limitWork?.cancel()
        sendWork?.cancel()
        listener?.cancel()
        listener = nil
        WhisperServer.scheduleIdleStop()
        close()
    }

    private func fail(_ message: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { voice.phase = .failed(message) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if case .failed = self?.voice.phase { self?.close() }
        }
    }

    private func show(_ phase: VoiceModel.Phase) {
        taskLog("voice show")
        willShow()
        recording(true)
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let width = VoiceIslandView.width + 24, height = max(model.topInset, 24) + 150
        panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height), display: false)
        var instant = Transaction(); instant.disablesAnimations = true
        withTransaction(instant) { voice.phase = phase; voice.open = false; voice.level = 0 }
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) { self?.voice.open = true }
        }
    }

    private func close() {
        withAnimation(.spring(response: 0.3, dampingFraction: 1)) { voice.open = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.voice.open else { return }
            self.voice.phase = .idle
            self.voice.live = ""
            self.panel.orderOut(nil)
            self.recording(false)
            self.didHide()
        }
    }

    static func endsWithSend(_ text: String) -> Bool {
        let last = text.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init)
        return last == "kirim" || last == "send"
    }
    static func beforeLastSendWord(_ text: String) -> String? {
        let pattern = #"(?i)[^\p{L}\p{N}]*\b(kirim|send)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let range = Range(match.range, in: text) else { return nil }
        return dropSendWord(String(text[..<range.lowerBound]))
    }
    static func dropSendWord(_ text: String) -> String {
        // "kirim" / "send" at the end (said or heard more than once too), with
        // any punctuation or symbols around it.
        guard let range = text.range(of: #"(?i)(?:[^\p{L}\p{N}]*\b(?:kirim|send)\b)+[^\p{L}\p{N}]*$"#, options: .regularExpression) else { return text }
        return String(text[..<range.lowerBound])
    }
}

private final class VoicePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
