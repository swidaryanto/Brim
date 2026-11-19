import AppKit
import Carbon.HIToolbox
import CoreAudio

// Touch Bar mode, in the style of Pock: the whole Touch Bar is ours, over
// every app. Left to right: esc, a usage chip per service (logo, % left,
// reset time and a thin meter; tap opens the panel), what is playing when
// macOS shares it, an animated play/pause button, brightness and volume meters, and a button
// that hands the Touch Bar back to the front app (a
// mascot button in the Control Strip brings this bar back).
//
// macOS has no public way to show a Touch Bar for an app that is not in
// front, so this uses the private calls that Pock and MTMR use (DFRFoundation
// and NSTouchBar's system modal methods). If they are missing, as on Macs
// without a Touch Bar, isAvailable is false and the setting is hidden.

enum PrivateTouchBar {
    typealias SetPresence = @convention(c) (CFString, Bool) -> Void
    typealias SetCloseBox = @convention(c) (Bool) -> Void
    typealias Present = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
    typealias Single = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
    private static let framework = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)
    static let setPresence: SetPresence? = framework.flatMap { dlsym($0, "DFRElementSetControlStripPresenceForIdentifier") }.map { unsafeBitCast($0, to: SetPresence.self) }
    static let setCloseBox: SetCloseBox? = framework.flatMap { dlsym($0, "DFRSystemModalShowsCloseBoxWhenFrontMost") }.map { unsafeBitCast($0, to: SetCloseBox.self) }
    private static func classMethod(_ name: String, of type: AnyClass) -> IMP? {
        let selector = NSSelectorFromString(name)
        guard (type as AnyObject).responds(to: selector), let method = class_getClassMethod(type, selector) else { return nil }
        return method_getImplementation(method)
    }
    static var isAvailable: Bool {
        setPresence != nil && classMethod("addSystemTrayItem:", of: NSTouchBarItem.self) != nil
            && classMethod("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:", of: NSTouchBar.self) != nil
    }
    static func addTrayItem(_ item: NSTouchBarItem) {
        _ = (NSTouchBarItem.self as AnyObject).perform(NSSelectorFromString("addSystemTrayItem:"), with: item)
    }
    static func removeTrayItem(_ item: NSTouchBarItem) {
        _ = (NSTouchBarItem.self as AnyObject).perform(NSSelectorFromString("removeSystemTrayItem:"), with: item)
    }
    // Placement 1 takes the whole width, like Pock, with no close button;
    // this bar brings its own brightness, volume and media controls.
    static func present(_ bar: NSTouchBar, trayID: NSTouchBarItem.Identifier) {
        let name = "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"
        guard let imp = classMethod(name, of: NSTouchBar.self) else { return }
        unsafeBitCast(imp, to: Present.self)(NSTouchBar.self, NSSelectorFromString(name), bar, 1, trayID.rawValue as NSString)
    }
    static func call(_ name: String, _ bar: NSTouchBar) {
        guard let imp = classMethod(name, of: NSTouchBar.self) else { return }
        unsafeBitCast(imp, to: Single.self)(NSTouchBar.self, NSSelectorFromString(name), bar)
    }
}

// Logos, drawn in code. The Claude mascot matches the panel's. With
// template set, it is one colour with the eyes cut out, for the menu bar.
func claudeMascotImage(height: CGFloat, template: Bool = false) -> NSImage {
    let unit = height / 10
    let image = NSImage(size: NSSize(width: 16 * unit, height: height), flipped: true) { _ in
        let orange = NSColor(red: 0xCB / 255, green: 0x7B / 255, blue: 0x5D / 255, alpha: 1)
        (template ? NSColor.black : orange).setFill()
        for r in [(2, 0, 12, 8), (0, 4, 2, 2), (14, 4, 2, 2), (3, 8, 1, 2), (5, 8, 1, 2), (10, 8, 1, 2), (12, 8, 1, 2)] {
            NSRect(x: CGFloat(r.0) * unit, y: CGFloat(r.1) * unit, width: CGFloat(r.2) * unit, height: CGFloat(r.3) * unit).fill()
        }
        NSColor.black.setFill()
        for r in [(4, 2, 1, 2), (11, 2, 1, 2)] {
            NSRect(x: CGFloat(r.0) * unit, y: CGFloat(r.1) * unit, width: CGFloat(r.2) * unit, height: CGFloat(r.3) * unit)
                .fill(using: template ? .clear : .copy)
        }
        return true
    }
    image.isTemplate = template
    return image
}
// One-colour Grok Bot mark for the menu bar: a circle with the eyes cut out.
func grokMarkImage(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        context.setFillColor(NSColor.black.cgColor)
        context.fillEllipse(in: rect)
        context.setBlendMode(.clear)
        for eye in grokEyes { context.addPath(grokEyePath(eye, in: rect)) }
        context.fillPath()
        return true
    }
    image.isTemplate = true
    return image
}
// Two slanted eyes, as in the Grok Bot mark. Positions are fractions of the
// mark's size: centre x, centre y, length, width (y down).
let grokEyes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0.55, 0.335, 0.27, 0.115), (0.775, 0.225, 0.27, 0.115)]
func grokEyePath(_ eye: (CGFloat, CGFloat, CGFloat, CGFloat), in rect: CGRect) -> CGPath {
    let length = eye.2 * rect.width, width = eye.3 * rect.width
    var transform = CGAffineTransform(translationX: rect.minX + eye.0 * rect.width, y: rect.minY + eye.1 * rect.height)
        .rotated(by: 57 * .pi / 180)
    return CGPath(roundedRect: CGRect(x: -length / 2, y: -width / 2, width: length, height: width),
                  cornerWidth: width / 2, cornerHeight: width / 2, transform: &transform)
}
// Touch Bar Grok Bot icon: a dark rounded square filled from below by a big
// white ball (peaking left of centre, sloping down to the right), brightest
// in the middle,
// with two large slanted black eyes. Fractions of the icon size, y down.
let grokIconEyes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0.48, 0.56, 0.31, 0.125), (0.73, 0.43, 0.25, 0.115)]
func grokAppIconImage(size: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        let square = CGRect(x: 0, y: 0, width: size, height: size)
        context.addPath(CGPath(roundedRect: square, cornerWidth: size * 0.22, cornerHeight: size * 0.22, transform: nil))
        context.clip()
        context.setFillColor(NSColor(white: 0.14, alpha: 1).cgColor)
        context.fill(square)
        // Measured from the Grok Bot app icon: centre (0.424, 0.744), radius 0.571.
        let radius = size * 0.571
        let ball = CGRect(x: size * 0.424 - radius, y: size * 0.744 - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        context.addEllipse(in: ball)
        context.clip()
        let colors = [NSColor(white: 0.97, alpha: 1).cgColor, NSColor(white: 0.86, alpha: 1).cgColor, NSColor(white: 0.55, alpha: 1).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 1]) {
            context.drawRadialGradient(gradient, startCenter: CGPoint(x: size * 0.55, y: size * 0.42), startRadius: 0,
                                       endCenter: CGPoint(x: size * 0.55, y: size * 0.42), endRadius: size * 0.75, options: [.drawsAfterEndLocation])
        }
        context.restoreGState()
        context.setFillColor(NSColor(white: 0.08, alpha: 1).cgColor)
        for eye in grokIconEyes {
            let length = eye.2 * size, width = eye.3 * size
            var transform = CGAffineTransform(translationX: eye.0 * size, y: eye.1 * size).rotated(by: 56 * .pi / 180)
            context.addPath(CGPath(roundedRect: CGRect(x: -length / 2, y: -width / 2, width: length, height: width),
                                   cornerWidth: width / 2, cornerHeight: width / 2, transform: &transform))
        }
        context.fillPath()
        return true
    }
}

// Brightness, volume and media for the Touch Bar's own controls.
// Brightness and media use private frameworks (DisplayServices, MediaRemote);
// volume uses public CoreAudio calls. Every call fails
// quietly when unavailable.
enum SystemControls {
    private static let display = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let media = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private typealias GetBrightness = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (UInt32, Float) -> Int32
    private typealias SendCommand = @convention(c) (Int32, CFDictionary?) -> Bool
    private typealias NowPlaying = @convention(c) (DispatchQueue, @escaping ([String: Any]?) -> Void) -> Void
    static var brightness: Float? {
        get {
            guard let symbol = display.flatMap({ dlsym($0, "DisplayServicesGetBrightness") }) else { return nil }
            var value: Float = 0
            return unsafeBitCast(symbol, to: GetBrightness.self)(CGMainDisplayID(), &value) == 0 ? value : nil
        }
        set {
            guard let newValue, let symbol = display.flatMap({ dlsym($0, "DisplayServicesSetBrightness") }) else { return }
            _ = unsafeBitCast(symbol, to: SetBrightness.self)(CGMainDisplayID(), max(0, min(1, newValue)))
        }
    }
    private static func outputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr ? device : nil
    }
    // The device's overall volume ('vmvc', virtual main volume), 0-1.
    private static var volumeAddress = AudioObjectPropertyAddress(mSelector: 0x766D7663, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static var muteAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    static var volume: Float? {
        get {
            guard let device = outputDevice() else { return nil }
            var value = Float32(0), size = UInt32(4)
            return AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &value) == noErr ? value : nil
        }
        set {
            guard var value = newValue.map({ Float32(max(0, min(1, $0))) }), let device = outputDevice() else { return }
            AudioObjectSetPropertyData(device, &volumeAddress, 0, nil, 4, &value)
            var muted = UInt32(value == 0 ? 1 : 0)
            AudioObjectSetPropertyData(device, &muteAddress, 0, nil, 4, &muted)
        }
    }
    static var muted: Bool {
        guard let device = outputDevice() else { return false }
        var value = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &value) == noErr && value != 0
    }
    enum MediaCommand: Int32 { case play = 0, pause = 1, togglePlayPause = 2 }
    static func send(_ command: MediaCommand) {
        guard let symbol = media.flatMap({ dlsym($0, "MRMediaRemoteSendCommand") }) else { return }
        _ = unsafeBitCast(symbol, to: SendCommand.self)(command.rawValue, nil)
    }
    // Title, artist and whether it is playing, when macOS shares them;
    // recent macOS often does not, and then title is nil.
    static func nowPlaying(_ done: @escaping (_ title: String?, _ playing: Bool?) -> Void) {
        guard let symbol = media.flatMap({ dlsym($0, "MRMediaRemoteGetNowPlayingInfo") }) else { return done(nil, nil) }
        unsafeBitCast(symbol, to: NowPlaying.self)(.main) { info in
            let title = info?["kMRMediaRemoteNowPlayingInfoTitle"] as? String
            let artist = info?["kMRMediaRemoteNowPlayingInfoArtist"] as? String
            let rate = (info?["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue
            done(title.map { t in artist.map { "\(t) · \($0)" } ?? t }, rate.map { $0 > 0 })
        }
    }
}

// A usage chip: logo, then "83%" with the reset time beside it and a thin
// meter below in the service's colour. The % turns amber at 20% left and
// red at 10%.
func usageChipImage(logo: NSImage, window: QuotaWindow?, accent: NSColor, stale: Bool, now: Date = Date()) -> NSImage {
    let percent = window.map { "\($0.remaining)%" } ?? "–"
    // "14.09" today, "Wed 11.53" within 6 days, "26 Nov" further out (a
    // weekday a week away would read as today).
    let reset = window?.reset.map { date in
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(date, inSameDayAs: now) { return time }
        if date.timeIntervalSince(now) < 6 * 86400 { return date.formatted(.dateTime.weekday(.abbreviated)) + " " + time }
        return date.formatted(.dateTime.day().month(.abbreviated))
    } ?? ""
    let remaining = window?.remaining ?? 100
    let tint: NSColor = remaining <= 10 ? .systemRed : remaining <= 20 ? .systemOrange : .white
    let big: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: tint]
    let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.55)]
    let percentSize = (percent as NSString).size(withAttributes: big), resetSize = (reset as NSString).size(withAttributes: small)
    let textWidth = max(44, ceil(percentSize.width + (reset.isEmpty ? 0 : 5 + resetSize.width)))
    let logoWidth = logo.size.width
    let size = NSSize(width: logoWidth + 7 + textWidth, height: 30)
    let image = NSImage(size: size, flipped: true) { _ in
        let alpha: CGFloat = stale ? 0.45 : 1
        logo.draw(in: NSRect(x: 0, y: (30 - logo.size.height) / 2, width: logoWidth, height: logo.size.height), from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        let x = logoWidth + 7
        (percent as NSString).draw(at: NSPoint(x: x, y: 4), withAttributes: big.merging([.foregroundColor: tint.withAlphaComponent(alpha)]) { $1 })
        if !reset.isEmpty {
            (reset as NSString).draw(at: NSPoint(x: x + percentSize.width + 5, y: 4 + percentSize.height - resetSize.height - 1), withAttributes: small)
        }
        let track = NSRect(x: x, y: 22, width: textWidth, height: 3)
        NSColor.white.withAlphaComponent(0.18 * alpha).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
        let fraction = CGFloat(max(0, min(100, remaining))) / 100
        if fraction > 0, window != nil {
            (remaining <= 20 ? tint : accent).withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 22, width: max(3, textWidth * fraction), height: 3), xRadius: 1.5, yRadius: 1.5).fill()
        }
        return true
    }
    return image
}

// A thin level meter in the usage chips' style, with no bezel. Sliding a
// finger along it sets the level (0-1).
// Simple style: the logo and a vertical gauge, like a battery standing up.
// Grey outline, cyan fill for the % left; amber at 20% left, red at 10%.
func compactChipImage(logo: NSImage, window: QuotaWindow?, stale: Bool) -> NSImage {
    let gauge = NSSize(width: 13, height: 25), gap: CGFloat = 8
    let size = NSSize(width: logo.size.width + gap + gauge.width, height: 30)
    return NSImage(size: size, flipped: true) { _ in
        let alpha: CGFloat = stale ? 0.45 : 1
        logo.draw(in: NSRect(x: 0, y: (30 - logo.size.height) / 2, width: logo.size.width, height: logo.size.height),
                  from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        let frame = NSRect(x: logo.size.width + gap, y: (30 - gauge.height) / 2, width: gauge.width, height: gauge.height)
        let outline = NSBezierPath(roundedRect: frame.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
        outline.lineWidth = 1.5
        NSColor(white: 0.6, alpha: alpha).setStroke()
        outline.stroke()
        let remaining = max(0, min(100, window?.remaining ?? 0))
        let fill: NSColor = remaining <= 10 ? .systemRed : remaining <= 20 ? .systemOrange : NSColor(red: 0.45, green: 0.86, blue: 0.98, alpha: 1)
        let inner = frame.insetBy(dx: 3, dy: 3)
        if window != nil, remaining > 0 {
            let height = max(2, inner.height * CGFloat(remaining) / 100)
            fill.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.maxY - height, width: inner.width, height: height), xRadius: 2, yRadius: 2).fill()
        }
        return true
    }
}

final class MeterView: NSView {
    var value: Float = 0 { didSet { needsDisplay = true } }
    var onChange: (Float) -> Void = { _ in }
    private let width: CGFloat
    init(width: CGFloat) {
        self.width = width
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        allowedTouchTypes = [.direct]
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: width, height: 30) }
    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: 2, y: bounds.midY - 1.5, width: bounds.width - 4, height: 3)
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
        let fill = NSRect(x: track.minX, y: track.minY, width: max(3, track.width * CGFloat(max(0, min(1, value)))), height: 3)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
        // A small knob at the current level.
        NSBezierPath(ovalIn: NSRect(x: fill.maxX - 4, y: bounds.midY - 4, width: 8, height: 8)).fill()
    }
    private func set(_ touch: NSTouch) {
        let x = touch.location(in: self).x
        value = Float(max(0, min(1, (x - 2) / (bounds.width - 4))))
        onChange(value)
    }
    override func touchesBegan(with event: NSEvent) { event.touches(matching: .began, in: self).first.map(set) }
    override func touchesMoved(with event: NSEvent) { event.touches(matching: .moved, in: self).first.map(set) }
}

// Play/pause button that morphs between the two symbols: a pause icon while
// playing, a play icon while paused. Tapping it swaps the icon right away.
final class PlayPauseView: NSView {
    var onTap: () -> Void = {}
    private(set) var playing = false
    private let symbol = NSImageView()
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 40, height: 30))
        allowedTouchTypes = [.direct]
        symbol.contentTintColor = .white
        symbol.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        symbol.image = Self.image(playing: false)
        symbol.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbol)
        NSLayoutConstraint.activate([symbol.centerXAnchor.constraint(equalTo: centerXAnchor), symbol.centerYAnchor.constraint(equalTo: centerYAnchor)])
        setAccessibilityRole(.button)
        setAccessibilityLabel("Play or pause")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 40, height: 30) }
    private static func image(playing: Bool) -> NSImage {
        NSImage(systemSymbolName: playing ? "pause.fill" : "play.fill", accessibilityDescription: playing ? "Pause" : "Play")!
    }
    func set(playing: Bool, animated: Bool = true) {
        guard playing != self.playing else { return }
        self.playing = playing
        if animated { symbol.setSymbolImage(Self.image(playing: playing), contentTransition: .replace.downUp) }
        else { symbol.image = Self.image(playing: playing) }
    }
    override func touchesBegan(with event: NSEvent) { symbol.alphaValue = 0.5 }
    override func touchesCancelled(with event: NSEvent) { symbol.alphaValue = 1 }
    override func touchesEnded(with event: NSEvent) {
        symbol.alphaValue = 1
        set(playing: !playing)
        onTap()
    }
}

final class UsageTouchBar: NSObject, NSTouchBarDelegate {
    private static func id(_ name: String) -> NSTouchBarItem.Identifier { .init("id.septian.brim.\(name)") }
    private static let trayID = id("tray"), escID = id("esc"), claudeID = id("claude"), grokID = id("grok")
    private static let playingID = id("playing"), mediaID = id("media"), brightnessID = id("brightness"), volumeID = id("volume")
    private static let handBackID = id("handback")
    private static let claudeOrange = NSColor(red: 0xCB / 255, green: 0x7B / 255, blue: 0x5D / 255, alpha: 1)
    private let open: () -> Void
    private let bar = NSTouchBar()
    private var tray: NSCustomTouchBarItem?
    private let claudeButton = UsageTouchBar.plainButton()
    private let grokButton = UsageTouchBar.plainButton()
    private let playingLabel = NSTextField(labelWithString: "")
    private let brightnessMeter = MeterView(width: 64)
    private let volumeMeter = MeterView(width: 64)
    private let playPause = PlayPauseView()
    private var clock: Timer?
    private(set) var isShown = false
    private var minimized = false
    private var last: (claude: QuotaWindow?, claudeStale: Bool, grok: QuotaWindow?, grokStale: Bool) = (nil, true, nil, true)

    init(open: @escaping () -> Void) {
        self.open = open
        super.init()
        for button in [claudeButton, grokButton] {
            button.target = self
            button.action = #selector(openPanel)
        }
        for label in [playingLabel] {
            label.textColor = NSColor.white.withAlphaComponent(0.7)
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            label.lineBreakMode = .byTruncatingTail
        }
        playingLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
        brightnessMeter.onChange = { SystemControls.brightness = $0 }
        // Send play or pause to match the icon just shown.
        playPause.onTap = { [weak self] in
            guard let self else { return }
            SystemControls.send(self.playPause.playing ? .play : .pause)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.tick() }
        }
        volumeMeter.onChange = { SystemControls.volume = $0 }
        bar.delegate = self
        bar.defaultItemIdentifiers = [Self.escID, .fixedSpaceSmall, Self.claudeID, Self.grokID, .flexibleSpace,
                                      Self.playingID, Self.mediaID, .fixedSpaceLarge, Self.brightnessID, .fixedSpaceSmall, Self.volumeID, .fixedSpaceSmall, Self.handBackID]
    }
    private static func plainButton() -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        return button
    }
    // Claude's 5-hour window and Grok Bot's week; a nil Grok Bot hides its chip.
    // Simple style: logo and gauge only, no % or reset time.
    var simple = false { didSet { if simple != oldValue { redrawChips() } } }
    func update(claude: QuotaWindow?, claudeStale: Bool, grok: QuotaWindow?, grokStale: Bool) {
        last = (claude, claudeStale, grok, grokStale)
        redrawChips()
    }
    private func redrawChips() {
        claudeButton.image = simple
            ? compactChipImage(logo: claudeMascotImage(height: 13), window: last.claude, stale: last.claudeStale)
            : usageChipImage(logo: claudeMascotImage(height: 12), window: last.claude, accent: Self.claudeOrange, stale: last.claudeStale)
        claudeButton.setAccessibilityLabel(last.claude.map { "Claude, \($0.remaining) percent left in 5 hours" } ?? "Claude usage")
        grokButton.isHidden = last.grok == nil
        grokButton.image = simple
            ? compactChipImage(logo: grokAppIconImage(size: 21), window: last.grok, stale: last.grokStale)
            : usageChipImage(logo: grokAppIconImage(size: 20), window: last.grok, accent: .white, stale: last.grokStale)
        grokButton.setAccessibilityLabel(last.grok.map { "Grok Bot, \($0.remaining) percent left this week" } ?? "Grok Bot usage")
    }
    // Meters and what is playing, every 5 seconds while shown.
    private func tick() {
        if let value = SystemControls.brightness { brightnessMeter.value = value }
        if let value = SystemControls.volume { volumeMeter.value = SystemControls.muted ? 0 : value }
        SystemControls.nowPlaying { [weak self] title, playing in
            self?.playingLabel.stringValue = title ?? ""
            self?.playingLabel.isHidden = title == nil
            // Only when macOS shares the player; otherwise the icon follows taps.
            if let playing { self?.playPause.set(playing: playing) }
        }
        redrawChips()   // reset times move from "14.09" to "Thu 14.09" at midnight
    }
    func show() {
        guard PrivateTouchBar.isAvailable else { return }
        if tray == nil {
            let item = NSCustomTouchBarItem(identifier: Self.trayID)
            let button = NSButton(image: claudeMascotImage(height: 10), target: self, action: #selector(bringBack))
            button.isBordered = false
            button.setAccessibilityLabel("Show usage Touch Bar")
            item.view = button
            tray = item
            PrivateTouchBar.addTrayItem(item)
        }
        PrivateTouchBar.setPresence?(Self.trayID.rawValue as CFString, true)
        PrivateTouchBar.setCloseBox?(false)
        PrivateTouchBar.present(bar, trayID: Self.trayID)
        isShown = true
        minimized = false
        tick()
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
    }
    func hide() {
        guard isShown else { return }
        clock?.invalidate()
        PrivateTouchBar.call("dismissSystemModalTouchBar:", bar)
        PrivateTouchBar.setPresence?(Self.trayID.rawValue as CFString, false)
        isShown = false
    }
    // Hands the Touch Bar back to the front app; the Control Strip's mascot
    // button brings this bar back.
    @objc private func handBack() { PrivateTouchBar.call("minimizeSystemModalTouchBar:", bar); minimized = true }
    @objc private func bringBack() { PrivateTouchBar.present(bar, trayID: Self.trayID); minimized = false; tick() }
    @objc private func openPanel() { open() }
    // The icons beside each meter step it by a sixteenth, like the keyboard keys.
    @objc private func brightnessDown() { step(brightnessMeter, by: -1 / 16) { SystemControls.brightness = $0 } }
    @objc private func brightnessUp() { step(brightnessMeter, by: 1 / 16) { SystemControls.brightness = $0 } }
    @objc private func volumeDown() { step(volumeMeter, by: -1 / 16) { SystemControls.volume = $0 } }
    @objc private func volumeUp() { step(volumeMeter, by: 1 / 16) { SystemControls.volume = $0 } }
    private func step(_ meter: MeterView, by amount: Float, apply: (Float) -> Void) {
        meter.value = max(0, min(1, meter.value + amount))
        apply(meter.value)
    }
    // Borderless white icon button, so nothing in the bar has a grey bezel.
    private func icon(_ symbol: String, _ action: Selector, label: String, size: CGFloat = 15) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))!
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.contentTintColor = .white
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        // Full Touch Bar height with the symbol centred, so nothing is clipped.
        button.widthAnchor.constraint(equalToConstant: 34).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return button
    }
    private func group(_ views: [NSView], spacing: CGFloat = 0) -> NSView {
        let stack = NSStackView(views: views)
        stack.spacing = spacing
        return stack
    }
    // esc sends a real Escape key press, which needs Accessibility access.
    @objc private func escape() {
        guard AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)?.post(tap: .cghidEventTap)
        }
    }
    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: identifier)
        switch identifier {
        case Self.escID:
            let button = NSButton(title: "esc", target: self, action: #selector(escape))
            button.widthAnchor.constraint(equalToConstant: 56).isActive = true
            item.view = button
        case Self.claudeID: item.view = claudeButton
        case Self.grokID: item.view = grokButton
        case Self.playingID: item.view = playingLabel
        case Self.mediaID:
            item.view = playPause
        case Self.brightnessID:
            item.view = group([icon("sun.min", #selector(brightnessDown), label: "Brightness down", size: 13), brightnessMeter,
                               icon("sun.max", #selector(brightnessUp), label: "Brightness up", size: 13)])
        case Self.volumeID:
            item.view = group([icon("speaker.fill", #selector(volumeDown), label: "Volume down", size: 13), volumeMeter,
                               icon("speaker.wave.3.fill", #selector(volumeUp), label: "Volume up", size: 13)])
        case Self.handBackID:
            item.view = icon("chevron.compact.right", #selector(handBack), label: "Show the app's Touch Bar")
        default: return nil
        }
        return item
    }
}
