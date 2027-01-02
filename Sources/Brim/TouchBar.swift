import AppKit
import CoreAudio

// Touch Bar mode, in the style of Pock: the whole Touch Bar is ours, over
// every app. Left to right: a usage chip per service (logo, % left,
// reset time and a thin meter; tap opens the panel), what is playing when
// macOS shares it, date and time, battery, an animated play/pause button,
// volume and brightness (one icon each:
// slide on it to change, tap for a slider), and a button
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
// One-colour Gemini Neon sparkle for the menu bar and Touch Bar.
func neonMarkImage(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        let mid = CGPoint(x: size / 2, y: size / 2)
        let outer = size / 2, inner = outer * 0.32
        let path = CGMutablePath()
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4 - .pi / 2
            let radius = i.isMultiple(of: 2) ? outer : inner
            let point = CGPoint(x: mid.x + CGFloat(cos(angle)) * radius,
                                y: mid.y + CGFloat(sin(angle)) * radius)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        context.setFillColor(NSColor.black.cgColor)
        context.addPath(path)
        context.fillPath()
        return true
    }
    image.isTemplate = true
    return image
}
// Antigravity logo from Resources (SVG). color: full-colour for the Touch
// Bar; otherwise a one-colour template. Falls back to the Neon sparkle.
func antigravityImage(size: CGFloat, color: Bool) -> NSImage {
    let name = color ? "antigravity-color" : "antigravity-mono"
    let bases = [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap { $0 }.flatMap { root in
        ["Brim_Brim.bundle/Contents/Resources/Resources", "Brim_Brim.bundle/Resources"].map { root.appendingPathComponent($0) }
    }
    guard let source = bases.lazy.compactMap({ NSImage(contentsOf: $0.appendingPathComponent(name + ".svg")) }).first else {
        return neonMarkImage(size: size)
    }
    // The logo fills about 76% of its 180pt canvas; trim that margin.
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        source.draw(in: rect.insetBy(dx: -size * 0.12, dy: -size * 0.12))
        return true
    }
    image.isTemplate = !color
    return image
}
// OpenAI / Codex logo from Resources (codex-mono.png), falling back to a
// six-petal knot drawn in code. tint: explicit colour (e.g. white for the
// panel and Touch Bar); nil returns a template image for the menu bar.
func codexMarkImage(size: CGFloat, tint: NSColor? = nil) -> NSImage {
    let bases = [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap { $0 }.flatMap { root in
        ["Brim_Brim.bundle/Contents/Resources/Resources", "Brim_Brim.bundle/Resources"].map { root.appendingPathComponent($0) }
    }
    if let source = bases.lazy.compactMap({ NSImage(contentsOf: $0.appendingPathComponent("codex-mono.png")) }).first {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            source.draw(in: rect)
            if let tint {
                tint.setFill()
                rect.fill(using: .sourceIn)
            }
            return true
        }
        image.isTemplate = tint == nil
        return image
    }
    let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        let line = max(1, size * 0.105)
        let w = size * 0.42, h = size * 0.26, r = size * 0.24
        let petal = CGPath(roundedRect: CGRect(x: -w * 0.28, y: -r - h * 0.22, width: w, height: h),
                           cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
        context.setStrokeColor((tint ?? .black).cgColor)
        context.setLineWidth(line)
        for i in 0..<6 {
            context.saveGState()
            context.translateBy(x: size / 2, y: size / 2)
            context.rotate(by: CGFloat(i) * .pi / 3)
            context.addPath(petal)
            context.strokePath()
            context.restoreGState()
        }
        return true
    }
    image.isTemplate = tint == nil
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

// The physical Touch Bar stays dark even when the desktop uses Light Mode.
let touchBarInk = NSColor.white
let touchBarCyan = NSColor(red: 0.45, green: 0.86, blue: 0.98, alpha: 1)

// Use a weekday within six days, then a date to avoid ambiguous weekdays.
private func resetLabel(_ reset: Date?, now: Date) -> String {
    reset.map { date in
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(date, inSameDayAs: now) { return time }
        if date.timeIntervalSince(now) < 6 * 86400 { return date.formatted(.dateTime.weekday(.abbreviated)) + " " + time }
        return date.formatted(.dateTime.day().month(.abbreviated))
    } ?? ""
}

// Pre-rendered @2x sprite frames for idle 100% Touch Bar logos.
struct IdleSprite {
    let frames: [CGImage]
    let duration: CFTimeInterval
    let size: NSSize

    private static func render(size: NSSize, scale: CGFloat = 2, _ draw: (CGContext) -> Void) -> CGImage? {
        let w = max(1, Int((size.width * scale).rounded()))
        let h = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Match AppKit flipped (y-down) coordinates.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        draw(ctx)
        return ctx.makeImage()
    }

    // 8-frame Claude mascot idle loop: look, blink, arm wave, and leg scuttle in place.
    static func claude(height: CGFloat) -> IdleSprite {
        let unit = height / 10
        let size = NSSize(width: 16 * unit, height: height)
        let orange = CGColor(red: 0xCB / 255, green: 0x7B / 255, blue: 0x5D / 255, alpha: 1)
        struct Pose { let leftArmY: Int; let rightArmY: Int; let outerLegH: Int; let innerLegH: Int; let eyeDX: Int; let eyeY: Int; let eyeH: Int }
        let poses: [Pose] = [
            .init(leftArmY: 4, rightArmY: 4, outerLegH: 2, innerLegH: 2, eyeDX: 0, eyeY: 2, eyeH: 2),
            .init(leftArmY: 3, rightArmY: 4, outerLegH: 1, innerLegH: 2, eyeDX: 1, eyeY: 2, eyeH: 2),
            .init(leftArmY: 4, rightArmY: 4, outerLegH: 2, innerLegH: 2, eyeDX: 0, eyeY: 2, eyeH: 2),
            .init(leftArmY: 5, rightArmY: 5, outerLegH: 2, innerLegH: 2, eyeDX: 0, eyeY: 3, eyeH: 1),
            .init(leftArmY: 4, rightArmY: 4, outerLegH: 2, innerLegH: 2, eyeDX: 0, eyeY: 2, eyeH: 2),
            .init(leftArmY: 4, rightArmY: 3, outerLegH: 2, innerLegH: 1, eyeDX: -1, eyeY: 2, eyeH: 2),
            .init(leftArmY: 3, rightArmY: 3, outerLegH: 1, innerLegH: 1, eyeDX: 0, eyeY: 2, eyeH: 1),
            .init(leftArmY: 4, rightArmY: 4, outerLegH: 2, innerLegH: 2, eyeDX: 0, eyeY: 2, eyeH: 2),
        ]
        let frames = poses.compactMap { pose in
            render(size: size) { ctx in
                ctx.setFillColor(orange)
                let body: [(Int, Int, Int, Int)] = [
                    (2, 0, 12, 8),
                    (0, pose.leftArmY, 2, 2), (14, pose.rightArmY, 2, 2),
                    (3, 8, 1, pose.outerLegH), (5, 8, 1, pose.innerLegH),
                    (10, 8, 1, pose.innerLegH), (12, 8, 1, pose.outerLegH),
                ]
                for r in body {
                    ctx.fill(CGRect(x: CGFloat(r.0) * unit, y: CGFloat(r.1) * unit,
                                    width: CGFloat(r.2) * unit, height: CGFloat(r.3) * unit))
                }
                ctx.setBlendMode(.clear)
                for ex in [4 + pose.eyeDX, 11 + pose.eyeDX] {
                    ctx.fill(CGRect(x: CGFloat(ex) * unit, y: CGFloat(pose.eyeY) * unit,
                                    width: unit, height: CGFloat(pose.eyeH) * unit))
                }
            }
        }
        return IdleSprite(frames: frames, duration: 2.0, size: size)
    }

    // 8-frame Grok Bot head-turn + blink inside the rounded square.
    static func grok(size: CGFloat) -> IdleSprite {
        let box = NSSize(width: size, height: size)
        let turns: [(dx: CGFloat, blink: Bool)] = [
            (0, false), (0.055, false), (0.085, false), (0.035, true),
            (0, false), (-0.055, false), (-0.085, false), (-0.035, false),
        ]
        let colors = [CGColor(gray: 0.97, alpha: 1), CGColor(gray: 0.86, alpha: 1), CGColor(gray: 0.55, alpha: 1)] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 1])
        let eyes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0.48, 0.56, 0.31, 0.125), (0.73, 0.43, 0.25, 0.115)]
        let frames = turns.compactMap { step in
            render(size: box) { ctx in
                let square = CGRect(origin: .zero, size: box)
                ctx.addPath(CGPath(roundedRect: square, cornerWidth: size * 0.22, cornerHeight: size * 0.22, transform: nil))
                ctx.clip()
                ctx.setFillColor(CGColor(gray: 0.14, alpha: 1))
                ctx.fill(square)
                let radius = size * 0.571
                let ballX = size * (0.424 + step.dx * 0.45)
                let ball = CGRect(x: ballX - radius, y: size * 0.744 - radius, width: radius * 2, height: radius * 2)
                ctx.saveGState()
                ctx.addEllipse(in: ball)
                ctx.clip()
                if let gradient {
                    let center = CGPoint(x: size * (0.55 + step.dx * 0.6), y: size * 0.42)
                    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                           endCenter: center, endRadius: size * 0.75, options: [.drawsAfterEndLocation])
                }
                ctx.restoreGState()
                ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
                for eye in eyes {
                    let length = eye.2 * size
                    let width = (step.blink ? 0.04 : eye.3) * size
                    var transform = CGAffineTransform(translationX: (eye.0 + step.dx) * size, y: eye.1 * size)
                        .rotated(by: 56 * .pi / 180)
                    ctx.addPath(CGPath(roundedRect: CGRect(x: -length / 2, y: -width / 2, width: length, height: width),
                                       cornerWidth: width / 2, cornerHeight: width / 2, transform: &transform))
                }
                ctx.fillPath()
            }
        }
        return IdleSprite(frames: frames, duration: 2.2, size: box)
    }

    // 12-frame Gemini Neon pre-launch: idle, ignition rumble with exhaust plume, lift-off, hover, settle.
    static func geminiLaunch(logo: NSImage) -> IdleSprite {
        let icon = logo.size
        let canvas = NSSize(width: max(20, icon.width + 4), height: 26)
        guard let source = logo.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return IdleSprite(frames: [], duration: 2.2, size: canvas)
        }
        struct Frame { let dx: CGFloat; let dy: CGFloat; let flame: CGFloat; let flicker: CGFloat; let smoke: CGFloat }
        let timeline: [Frame] = [
            .init(dx: 0,    dy:  1.5, flame: 0.0, flicker: 0.0, smoke: 0.0),
            .init(dx: 0,    dy:  1.5, flame: 0.0, flicker: 0.0, smoke: 0.0),
            .init(dx: -0.6, dy:  1.8, flame: 0.4, flicker: 0.8, smoke: 0.2),
            .init(dx:  0.6, dy:  1.9, flame: 0.65, flicker: 1.0, smoke: 0.35),
            .init(dx: -0.7, dy:  2.0, flame: 0.85, flicker: 0.9, smoke: 0.5),
            .init(dx:  0.5, dy:  1.9, flame: 1.0, flicker: 1.0, smoke: 0.6),
            .init(dx: 0,    dy: -0.5, flame: 1.15, flicker: 1.0, smoke: 0.75),
            .init(dx: 0,    dy: -3.2, flame: 0.95, flicker: 0.9, smoke: 0.85),
            .init(dx: 0,    dy: -4.2, flame: 0.55, flicker: 0.7, smoke: 0.65),
            .init(dx: 0,    dy: -3.0, flame: 0.25, flicker: 0.4, smoke: 0.35),
            .init(dx: 0,    dy: -0.8, flame: 0.0, flicker: 0.0, smoke: 0.15),
            .init(dx: 0,    dy:  1.0, flame: 0.0, flicker: 0.0, smoke: 0.0),
        ]
        let frames = timeline.compactMap { step in
            render(size: canvas) { ctx in
                let cx = canvas.width / 2 + step.dx
                let cy = canvas.height / 2 + step.dy
                let bottomY = cy + icon.height * 0.32
                // Soft exhaust smoke puffs underneath during ignition/liftoff.
                if step.smoke > 0 {
                    ctx.setFillColor(CGColor(gray: 0.95, alpha: step.smoke * 0.32))
                    let spread = 2.6 + step.smoke * 2.4
                    for sx in [-spread, 0, spread] {
                        let r = (1.3 + step.smoke * 1.1) * (sx == 0 ? 1.15 : 0.85)
                        let py = bottomY + 3.2 + (sx == 0 ? 1.0 : 0.2)
                        ctx.fillEllipse(in: CGRect(x: cx + sx - r, y: py - r, width: r * 2, height: r * 2))
                    }
                }
                // Two-tone thruster flame right under the chevron arch.
                if step.flame > 0 {
                    let fh = 2.2 + step.flame * 4.4
                    let fw = 2.1 + step.flame * 1.4
                    let outer = CGMutablePath()
                    outer.move(to: CGPoint(x: cx - fw, y: bottomY))
                    outer.addLine(to: CGPoint(x: cx + fw, y: bottomY))
                    outer.addLine(to: CGPoint(x: cx + (step.dx * 0.4), y: bottomY + fh))
                    outer.closeSubpath()
                    ctx.setFillColor(CGColor(red: 1.0, green: 0.48, blue: 0.15, alpha: 0.92 * step.flicker))
                    ctx.addPath(outer)
                    ctx.fillPath()
                    let inner = CGMutablePath()
                    inner.move(to: CGPoint(x: cx - fw * 0.48, y: bottomY))
                    inner.addLine(to: CGPoint(x: cx + fw * 0.48, y: bottomY))
                    inner.addLine(to: CGPoint(x: cx, y: bottomY + fh * 0.62))
                    inner.closeSubpath()
                    ctx.setFillColor(CGColor(red: 1.0, green: 0.93, blue: 0.55, alpha: step.flicker))
                    ctx.addPath(inner)
                    ctx.fillPath()
                }
                // Draw Gemini Neon upright (flip back inside y-down context).
                ctx.saveGState()
                ctx.translateBy(x: cx, y: cy)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(source, in: CGRect(x: -icon.width / 2, y: -icon.height / 2, width: icon.width, height: icon.height))
                ctx.restoreGState()
            }
        }
        return IdleSprite(frames: frames, duration: 2.2, size: canvas)
    }

    // 36-frame Codex NFS-style wheel spin-up: slow start, hard rev-up, blazing blur peak, smooth coast down.
    // Step deltas sum to exactly 540° (9 × 60° symmetry steps) for a seamless loop.
    static func codexFlashSpin(logo: NSImage) -> IdleSprite {
        let icon = logo.size
        let canvas = NSSize(width: max(20, icon.width + 4), height: max(20, icon.height + 4))
        guard let source = logo.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return IdleSprite(frames: [], duration: 1.6, size: canvas)
        }
        let steps: [CGFloat] = [
            2, 3, 4, 6, 8, 11,
            15, 20, 25, 31, 37,
            43, 49, 54, 58, 60, 60, 60, 58, 54, 49, 43,
            37, 30, 24, 18, 13, 9, 6, 4,
            2, 2, 2, 1, 1, 1,
        ]
        // Exact sum = 900° (15 × 60° symmetry steps) for a seamless loop.
        var angleDeg: CGFloat = 0
        let frames = steps.compactMap { speed in
            let current = angleDeg
            angleDeg += speed
            // True rotational motion blur: smear actual rotated copies of the Codex knot across the frame shutter arc.
            // At slow speeds (2–6°), it stays razor sharp. At peak (60°), the 6-fold petals naturally fuse into a smooth white spinning ring.
            let arcDeg = max(0, speed - 2) * 1.05
            let samples = max(1, Int(ceil(arcDeg / 2.2)))
            return render(size: canvas) { ctx in
                let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                ctx.translateBy(x: center.x, y: center.y)
                ctx.scaleBy(x: 1, y: -1)
                let rect = CGRect(x: -icon.width / 2, y: -icon.height / 2, width: icon.width, height: icon.height)
                if samples == 1 {
                    ctx.saveGState()
                    ctx.rotate(by: -(current * .pi / 180))
                    ctx.draw(source, in: rect)
                    ctx.restoreGState()
                    return
                }
                // Composite sub-samples into an additive-like bright wheel using screen blending above low alpha.
                let baseAlpha = min(1.0, 2.2 / CGFloat(samples))
                for i in 0..<samples {
                    let t = CGFloat(i) / CGFloat(samples - 1) // 0 = trailing tail, 1 = leading edge
                    let sampleDeg = current - arcDeg * (1 - t)
                    let weight = 0.55 + 0.45 * t
                    ctx.saveGState()
                    ctx.setAlpha(baseAlpha * weight)
                    ctx.rotate(by: -(sampleDeg * .pi / 180))
                    ctx.draw(source, in: rect)
                    ctx.restoreGState()
                }
            }
        }
        return IdleSprite(frames: frames, duration: 1.6, size: canvas)
    }
}

final class UsageButton: NSButton {
    let dots = UsageDotMeter(trackAlpha: 0.22)
    private let idleLogo = CALayer()
    private let floatPhase: CFTimeInterval
    private var inset: CGFloat = 0
    private var isIdle = false
    private var idleSprite: IdleSprite?
    var presented = false { didSet { updateIdleMotion() } }

    init(floatPhase: CFTimeInterval = 0) {
        self.floatPhase = floatPhase
        super.init(frame: .zero)
        title = ""
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        wantsLayer = true
        idleLogo.opacity = 0.78
        idleLogo.contentsGravity = .resizeAspect
        idleLogo.contentsScale = 2
        idleLogo.isHidden = true
        layer?.addSublayer(idleLogo)
        addSubview(dots)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateIdleMotion),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let scale = window?.backingScaleFactor { idleLogo.contentsScale = scale }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        idleLogo.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        guard !dots.isHidden, let image else { return }
        dots.frame = NSRect(x: bounds.midX - image.size.width / 2 + inset,
                            y: bounds.midY + (isFlipped ? 7 : -10),
                            width: image.size.width - inset, height: 3)
    }

    @objc private func updateIdleMotion() {
        let key = "idleFrames"
        guard isIdle, presented, let sprite = idleSprite, sprite.frames.count > 1,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            idleLogo.removeAnimation(forKey: key)
            if let first = idleSprite?.frames.first {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                idleLogo.contents = first
                CATransaction.commit()
            }
            return
        }
        guard idleLogo.animation(forKey: key) == nil else { return }
        let anim = CAKeyframeAnimation(keyPath: "contents")
        anim.values = sprite.frames
        anim.duration = sprite.duration
        anim.calculationMode = .discrete
        anim.repeatCount = .infinity
        if floatPhase != 0 { anim.beginTime = CACurrentMediaTime() - floatPhase }
        idleLogo.add(anim, forKey: key)
    }

    // Each button owns one provider, with a fixed logo and accent per layout.
    private struct Display: Equatable {
        let remaining: Int?
        let reset: Date?
        let label: String
        let stale: Bool
        let simple: Bool
        let showDots: Bool
    }
    private var displayed: Display?

    func configure(logo: @autoclosure () -> NSImage, idleFrames: @autoclosure () -> IdleSprite? = nil,
                   window: QuotaWindow?, accent: NSColor, stale: Bool,
                   simple: Bool, showDots: Bool = true, animated: Bool, now: Date = Date()) {
        let idle = (window?.remaining ?? -1) >= 100 && !stale
        let label = (simple || idle) ? "" : resetLabel(window?.reset, now: now)
        let drawDots = showDots && !simple && !idle
        let next = Display(remaining: window?.remaining, reset: window?.reset, label: label,
                           stale: stale, simple: simple, showDots: drawDots)
        guard next != displayed else { return }
        displayed = next
        let logo = logo()
        let wasHidden = dots.isHidden
        dots.isHidden = !drawDots
        isIdle = idle
        if idle {
            let sprite = idleFrames()
            idleSprite = sprite
            // Blank image reserves the compact slot width while the sprite layer animates.
            image = NSImage(size: NSSize(width: max(20, logo.size.width), height: 30))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            idleLogo.removeAnimation(forKey: "idleFrames")
            idleLogo.contents = sprite?.frames.first ?? logo
            idleLogo.bounds = CGRect(origin: .zero, size: sprite?.size ?? logo.size)
            idleLogo.position = CGPoint(x: bounds.midX, y: bounds.midY)
            idleLogo.isHidden = false
            CATransaction.commit()
            needsLayout = true
            updateIdleMotion()
            return
        }
        idleSprite = nil
        idleLogo.isHidden = true
        updateIdleMotion()
        if simple {
            image = compactChipImage(logo: logo, window: window, stale: stale)
            return
        }
        let chip = usageChipImage(logo: logo, window: window, stale: stale, reset: label, showDots: drawDots)
        image = chip
        guard drawDots else { return }
        inset = logo.size.width + 7
        needsLayout = true
        let remaining = window?.remaining ?? 100
        let color: NSColor = remaining <= 10 ? .systemRed : remaining <= 20 ? .systemOrange : accent
        dots.alphaValue = stale ? 0.45 : 1
        dots.update(window, count: max(2, Int((chip.size.width - inset) / 5)), color: color,
                    animated: animated && !wasHidden && !stale,
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

// Keep the chip width fixed when centering the text without a meter.
private func usageChipImage(logo: NSImage, window: QuotaWindow?, stale: Bool, reset: String, showDots: Bool) -> NSImage {
    let percent = window.map { "\($0.remaining)%" } ?? "–"
    let remaining = window?.remaining ?? 100
    let ink = touchBarInk
    let tint: NSColor = remaining <= 10 ? .systemRed : remaining <= 20 ? .systemOrange : ink
    let big: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .regular), .foregroundColor: tint]
    let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .medium), .foregroundColor: ink.withAlphaComponent(0.75)]
    let percentSize = (percent as NSString).size(withAttributes: big), resetSize = (reset as NSString).size(withAttributes: small)
    let textWidth = max(44, ceil(percentSize.width + (reset.isEmpty ? 0 : 5 + resetSize.width)))
    let logoWidth = logo.size.width
    let size = NSSize(width: logoWidth + 7 + textWidth, height: 30)
    let image = NSImage(size: size, flipped: true) { _ in
        let alpha: CGFloat = stale ? 0.45 : 1
        logo.draw(in: NSRect(x: 0, y: (30 - logo.size.height) / 2, width: logoWidth, height: logo.size.height), from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        let x = logoWidth + 7
        let y: CGFloat = showDots ? 4 : (size.height - percentSize.height) / 2
        (percent as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: big.merging([.foregroundColor: tint.withAlphaComponent(alpha)]) { $1 })
        if !reset.isEmpty {
            let resetY = y + (percentSize.height - resetSize.height) / 2
            (reset as NSString).draw(at: NSPoint(x: x + percentSize.width + 5, y: resetY), withAttributes: small)
        }
        return true
    }
    return image
}

// Simple style uses a cyan gauge, amber at 20% left and red at 10%.
func compactChipImage(logo: NSImage, window: QuotaWindow?, stale: Bool) -> NSImage {
    let gauge = NSSize(width: 13, height: 25), gap: CGFloat = 8
    let size = NSSize(width: logo.size.width + gap + gauge.width, height: 30)
    return NSImage(size: size, flipped: true) { _ in
        let alpha: CGFloat = stale ? 0.45 : 1
        logo.draw(in: NSRect(x: 0, y: (30 - logo.size.height) / 2, width: logo.size.width, height: logo.size.height),
                  from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        let frame = NSRect(x: logo.size.width + gap, y: (30 - gauge.height) / 2, width: gauge.width, height: gauge.height)
        if window == nil {
            touchBarInk.setFill()
            NSBezierPath(rect: NSRect(x: frame.minX + 1, y: frame.midY - 1, width: 11, height: 2)).fill()
            return true
        }
        let outline = NSBezierPath(roundedRect: frame.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
        outline.lineWidth = 1.5
        NSColor(white: 0.6, alpha: alpha).setStroke()
        outline.stroke()
        let remaining = max(0, min(100, window?.remaining ?? 0))
        let fill: NSColor = remaining <= 10 ? .systemRed : remaining <= 20 ? .systemOrange : touchBarCyan
        let inner = frame.insetBy(dx: 3, dy: 3)
        if window != nil, remaining > 0 {
            let height = max(2, inner.height * CGFloat(remaining) / 100)
            fill.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.maxY - height, width: inner.width, height: height), xRadius: 2, yRadius: 2).fill()
        }
        return true
    }
}

private let chargingCyan = NSColor(srgbRed: 69/255, green: 202/255, blue: 1, alpha: 1)

// Match the Mac's local date order and 12/24-hour preference.
final class TouchBarClock: NSTextField {
    init() {
        super.init(frame: .zero)
        isBezeled = false
        isEditable = false
        isSelectable = false
        drawsBackground = false
        usesSingleLineMode = false
        maximumNumberOfLines = 2
        alignment = .right
        setContentCompressionResistancePriority(.required, for: .horizontal)
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(at now: Date = Date()) {
        let date = now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let time = now.formatted(date: .omitted, time: .shortened)
        guard stringValue != date + "\n" + time else { return }
        let label = NSMutableAttributedString(string: date + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 7, weight: .medium),
            .foregroundColor: touchBarInk.withAlphaComponent(0.8)
        ])
        label.append(NSAttributedString(string: time, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .semibold),
            .foregroundColor: touchBarInk
        ]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        label.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: label.length))
        attributedStringValue = label
        setAccessibilityLabel(now.formatted(date: .complete, time: .shortened))
    }
}

// One continuous ellipse with a gap at the top for the battery level.
func batteryRingImage(percent: Int, charging: Bool) -> NSImage {
    let level = min(100, max(0, percent))
    let color: NSColor
    switch (charging, level) {
    case (true, _): color = chargingCyan
    case (_, 0...20): color = NSColor(srgbRed: 1, green: 82/255, blue: 85/255, alpha: 1)
    case (_, 21...60): color = NSColor(srgbRed: 1, green: 185/255, blue: 51/255, alpha: 1)
    default: color = NSColor(srgbRed: 55/255, green: 216/255, blue: 126/255, alpha: 1)
    }
    return NSImage(size: NSSize(width: 24, height: 30), flipped: false) { _ in
        let track = (level == 0 ? color : touchBarInk).withAlphaComponent(0.32)
        let gap: CGFloat = level == 100 ? 119 : 96
        func arc(_ fraction: CGFloat, ink: NSColor) {
            guard fraction > 0 else { return }
            let start = 90 + gap / 2
            let path = NSBezierPath()
            path.appendArc(withCenter: .zero, radius: 7.5, startAngle: start,
                           endAngle: start + (360 - gap) * fraction, clockwise: false)
            // Stretch the path before stroking to keep the line weight uniform.
            var transform = AffineTransform()
            transform.translate(x: 12, y: 14)
            transform.scale(x: 8 / 7.5, y: 1)
            path.transform(using: transform)
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            ink.setStroke()
            path.stroke()
        }
        arc(1, ink: track)
        arc(CGFloat(level) / 100, ink: color)
        let label = NSAttributedString(string: String(level), attributes: [
            .font: NSFont.systemFont(ofSize: level == 100 ? 5.5 : 6, weight: .bold),
            .foregroundColor: touchBarInk
        ])
        let size = label.size()
        label.draw(at: NSPoint(x: 12 - size.width / 2, y: 21 - size.height / 2))
        return true
    }
}

// Only the bolt moves. The ring and digits stay on the button image.
final class BatteryButton: NSButton {
    private let bolt = CAShapeLayer()
    private var charging = false
    var presented = false { didSet { updateMotion() } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 40, height: 30))
        title = ""
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        wantsLayer = true
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 4.5, y: 9), CGPoint(x: 0.5, y: 4.1),
                                CGPoint(x: 2.7, y: 4.1), CGPoint(x: 1.7, y: 0.4),
                                CGPoint(x: 5.6, y: 5.5), CGPoint(x: 3.4, y: 5.5)])
        path.closeSubpath()
        bolt.path = path
        bolt.bounds = CGRect(x: 0, y: 0, width: 6, height: 10)
        bolt.fillColor = chargingCyan.cgColor
        bolt.isHidden = true
        bolt.setAffineTransform(CGAffineTransform(scaleX: 1, y: isFlipped ? -1 : 1))
        layer?.addSublayer(bolt)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateMotion),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bolt.position = CGPoint(x: bounds.midX, y: bounds.midY + (isFlipped ? 1 : -1))
        CATransaction.commit()
    }

    func setCharging(_ active: Bool) {
        charging = active
        bolt.isHidden = !active
        updateMotion()
    }

    @objc private func updateMotion() {
        setPulse(charging && presented && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func setPulse(_ enabled: Bool) {
        let key = "chargingPulse"
        guard enabled else { bolt.removeAnimation(forKey: key); return }
        guard bolt.animation(forKey: key) == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.42
        pulse.duration = 0.7
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        bolt.add(pulse, forKey: key)
    }
}

final class MeterView: NSView {
    var value: Float = 0 { didSet { needsDisplay = true } }
    var onChange: (Float) -> Void = { _ in }
    var onTouch: () -> Void = {}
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
        let ink = touchBarInk
        ink.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
        let fill = NSRect(x: track.minX, y: track.minY, width: max(3, track.width * CGFloat(max(0, min(1, value)))), height: 3)
        ink.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
        // A small knob at the current level.
        NSBezierPath(ovalIn: NSRect(x: fill.maxX - 4, y: bounds.midY - 4, width: 8, height: 8)).fill()
    }
    private func set(_ touch: NSTouch) {
        let x = touch.location(in: self).x
        onChange(Float(max(0, min(1, (x - 2) / (bounds.width - 4)))))
        onTouch()
    }
    override func touchesBegan(with event: NSEvent) { event.touches(matching: .began, in: self).first.map(set) }
    override func touchesMoved(with event: NSEvent) { event.touches(matching: .moved, in: self).first.map(set) }
}

// Level indicator shown while brightness or volume changes from the Touch
// Bar. It drops out of the notch as a black tab (icon and bar), the wider of
// 235pt and the notch, plus the ears, and slides back up a moment after the
// last change. Screens without a notch get the same tab hanging from the
// top edge.
final class LevelHUD {
    static let shared = LevelHUD()
    private static let width: CGFloat = 235, drop: CGFloat = 30, ear: CGFloat = 6
    private let panel: NotchPanel
    private let shape = NotchShape()
    private let icon = NSImageView()
    private let bar = HUDBar()
    private let title = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?
    private var notchHeight: CGFloat = 0
    private var generation = 0
    private init() {
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.contentTintColor = .white
        icon.imageScaling = .scaleProportionallyDown
        bar.track = NSColor.white.withAlphaComponent(0.22)
        bar.fill = .white
        title.font = .systemFont(ofSize: 11, weight: .medium)
        title.textColor = .white
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.setContentHuggingPriority(.required, for: .horizontal)
        for view in [icon, title, bar] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            shape.addSubview(view)
        }
        // Pinned to the bottom so the content rides down with the tab.
        let mid = Self.drop / 2
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: shape.leadingAnchor, constant: Self.ear + 14),
            icon.centerYAnchor.constraint(equalTo: shape.bottomAnchor, constant: -mid),
            icon.widthAnchor.constraint(equalToConstant: 20),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.centerYAnchor.constraint(equalTo: shape.bottomAnchor, constant: -mid),
            // Short slider on the right, like the system one; the space
            // left between it and the title is the gap (at least 24pt).
            bar.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 24),
            bar.widthAnchor.constraint(equalToConstant: 72),
            bar.trailingAnchor.constraint(equalTo: shape.trailingAnchor, constant: -(Self.ear + 16)),
            bar.centerYAnchor.constraint(equalTo: shape.bottomAnchor, constant: -mid),
            bar.heightAnchor.constraint(equalToConstant: 5),
        ])
        panel.contentView = shape
        CaptureStealth.shared.track(panel)
    }
    private static var island: Bool { UserDefaults.standard.string(forKey: QuotaModel.styleKey) == "island" }
    // Panel frame with its top on the screen's top edge, `open` or tucked into the notch.
    // In island style it is a floating pill a little below the top edge that
    // grows from a short pill.
    private func frame(on screen: NSScreen, open: Bool) -> NSRect {
        if Self.island {
            let width = open ? Self.width + Self.ear * 2 : 120, height = QuotaModel.islandGap + Self.drop
            return NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height)
        }
        var notchWidth: CGFloat = 0
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notchWidth = screen.frame.width - left.width - right.width
        }
        let width = max(Self.width, notchWidth) + Self.ear * 2
        let height = notchHeight + (open ? Self.drop : 0)
        return NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: max(height, 1))
    }
    func show(title text: String, symbol: String, value: Float) {
        guard BrimFeatures.enabled(.volumeBrightness) else { return }
        title.stringValue = text
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        bar.value = CGFloat(max(0, min(1, value)))
        guard let screen = NSScreen.main else { return }
        hideWork?.cancel()
        generation += 1
        let shown = generation
        let open = frame(on: screen, open: true)
        if !panel.isVisible || panel.frame.height < open.height {
            notchHeight = screen.safeAreaInsets.top
            if !panel.isVisible { panel.setFrame(frame(on: screen, open: false), display: false) }
            if !panel.isVisible && Self.island { panel.alphaValue = 0 } else { panel.alphaValue = 1 }
            shape.island = Self.island
            shape.needsDisplay = true
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame(on: screen, open: true), display: true)
                panel.animator().alphaValue = 1
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let screen = self.panel.screen ?? NSScreen.main else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.panel.animator().setFrame(self.frame(on: screen, open: false), display: true)
                // Without a notch there is nothing to hide behind, so fade too.
                if self.notchHeight == 0 || Self.island { self.panel.animator().alphaValue = 0 }
            }) {
                // Skip if a newer change reopened the tab meanwhile.
                if self.generation == shown { self.panel.orderOut(nil) }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }
}
// Lets the panel sit over the menu bar and notch instead of being pushed below them.
private final class NotchPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
// Black tab: flat top with small outward curves (ears) where it meets the
// screen edge, like the notch itself, and rounded bottom corners.
private final class NotchShape: NSView {
    var island = false
    override func draw(_ dirtyRect: NSRect) {
        if island {
            // Floating pill along the bottom; the space above is the gap.
            let pill = NSRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, 30)).insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2)
            NSColor.black.setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.1).setStroke()
            path.lineWidth = 1
            path.stroke()
            return
        }
        // True circular arcs, so the corners stay round instead of pinched.
        let ear = min(6, bounds.height / 2), radius = min(14, bounds.height / 2)
        let left = bounds.minX + ear, right = bounds.maxX - ear, top = bounds.maxY, bottom = bounds.minY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: bounds.minX, y: top))
        path.appendArc(from: NSPoint(x: left, y: top), to: NSPoint(x: left, y: bottom), radius: ear)
        path.appendArc(from: NSPoint(x: left, y: bottom), to: NSPoint(x: right, y: bottom), radius: radius)
        path.appendArc(from: NSPoint(x: right, y: bottom), to: NSPoint(x: right, y: top), radius: radius)
        path.appendArc(from: NSPoint(x: right, y: top), to: NSPoint(x: bounds.maxX, y: top), radius: ear)
        path.line(to: NSPoint(x: bounds.maxX, y: top))
        path.close()
        NSColor.black.setFill()
        path.fill()
    }
}
private final class HUDBar: NSView {
    var value: CGFloat = 0 { didSet { needsDisplay = true } }
    var track = NSColor.labelColor.withAlphaComponent(0.2), fill = NSColor.labelColor
    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        track.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        guard value > 0 else { return }
        fill.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(bounds.height, bounds.width * value), height: bounds.height), xRadius: radius, yRadius: radius).fill()
    }
}

// Brightness or volume in the Touch Bar. By default only one icon; touch it
// and slide left or right to change the level (a full slide of the bar's
// width covers about half the range). A tap without sliding opens the
// slider beside the icon; it closes 4 seconds after the last touch.
final class LevelControl: NSView {
    var onChange: (Float) -> Void = { _ in }
    var value: Float = 0 { didSet { if oldValue != value { meter.value = value; updateIcon() } } }
    var tint: NSColor = .white { didSet { icon.contentTintColor = tint; meter.needsDisplay = true } }
    private let symbol: (Float) -> String
    private let icon = NSImageView()
    private let meter = MeterView(width: 90)
    private var expanded = false
    private var collapseWork: DispatchWorkItem?
    private var start: (x: CGFloat, value: Float)?
    private var slid = false
    private static let iconWidth: CGFloat = 40

    private let title: String

    init(label: String, title: String, symbol: @escaping (Float) -> String) {
        self.symbol = symbol
        self.title = title
        super.init(frame: NSRect(x: 0, y: 0, width: Self.iconWidth, height: 30))
        allowedTouchTypes = [.direct]
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        meter.translatesAutoresizingMaskIntoConstraints = false
        meter.isHidden = true
        addSubview(icon)
        addSubview(meter)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: leadingAnchor, constant: Self.iconWidth / 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            meter.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.iconWidth),
            meter.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        meter.onChange = { [weak self] in self?.apply($0) }
        meter.onTouch = { [weak self] in self?.scheduleCollapse() }
        setAccessibilityRole(.slider)
        setAccessibilityLabel(label)
        updateIcon()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.iconWidth + (expanded ? meter.intrinsicContentSize.width + 6 : 0), height: 30)
    }
    private func updateIcon() {
        icon.image = NSImage(systemSymbolName: symbol(value), accessibilityDescription: nil)
        setAccessibilityValue(Int((value * 100).rounded()))
    }
    private func apply(_ newValue: Float) {
        value = max(0, min(1, newValue))
        onChange(value)
        LevelHUD.shared.show(title: title, symbol: symbol(value), value: value)
    }
    private func setExpanded(_ on: Bool) {
        guard on != expanded else { return }
        expanded = on
        meter.isHidden = !on
        invalidateIntrinsicContentSize()
    }
    private func scheduleCollapse() {
        collapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.setExpanded(false) }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
    override func touchesBegan(with event: NSEvent) {
        guard let touch = event.touches(matching: .began, in: self).first else { return }
        start = (touch.location(in: self).x, value)
        slid = false
        icon.alphaValue = 0.6
        collapseWork?.cancel()
    }
    override func touchesMoved(with event: NSEvent) {
        guard let start, let touch = event.touches(matching: .moved, in: self).first else { return }
        let dx = touch.location(in: self).x - start.x
        if !slid, abs(dx) < 4 { return }
        slid = true
        apply(start.value + Float(dx / 160))
    }
    override func touchesEnded(with event: NSEvent) {
        icon.alphaValue = 1
        if !slid {
            setExpanded(!expanded)
            LevelHUD.shared.show(title: title, symbol: symbol(value), value: value)
        }
        start = nil
        if expanded { scheduleCollapse() }
    }
    override func touchesCancelled(with event: NSEvent) {
        icon.alphaValue = 1
        start = nil
        if expanded { scheduleCollapse() }
    }
}

// Play/pause button that morphs between the two symbols: a pause icon while
// playing, a play icon while paused. Tapping it swaps the icon right away.
final class PlayPauseView: NSView {
    var onTap: () -> Void = {}
    private(set) var playing = false
    private let symbol = NSImageView()
    var tint: NSColor = .white { didSet { symbol.contentTintColor = tint } }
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
    private static let trayID = id("tray"), claudeID = id("claude"), grokID = id("grok"), neonID = id("neon"), codexID = id("codex")
    private static let dateTimeID = id("dateTime")
    private static let batteryID = id("battery")
    private static let playingID = id("playing"), mediaID = id("media"), brightnessID = id("brightness"), volumeID = id("volume")
    private static let handBackID = id("handback")
    private static let claudeOrange = NSColor(red: 0xCB / 255, green: 0x7B / 255, blue: 0x5D / 255, alpha: 1)
    private static let neonBlue = NSColor(red: 0x4A / 255, green: 0x86 / 255, blue: 0xE8 / 255, alpha: 1)
    private static let grokGreen = NSColor(red: 0x3F / 255, green: 0xCC / 255, blue: 0x9E / 255, alpha: 1)
    private let open: () -> Void
    private let bar = NSTouchBar()
    private var tray: NSCustomTouchBarItem?
    private let claudeButton = UsageButton(floatPhase: 0)
    private let grokButton = UsageButton(floatPhase: 0.6)
    private let neonButton = UsageButton(floatPhase: 1.2)
    private let codexButton = UsageButton(floatPhase: 1.8)
    private var usageButtons: [UsageButton] { [claudeButton, grokButton, neonButton, codexButton] }
    private let dateTime = TouchBarClock()
    private let battery = BatteryButton()
    private let batteryMenu = BatteryMenu()
    private let playingLabel = NSTextField(labelWithString: "")
    private let brightness = LevelControl(label: "Brightness", title: "Display") { _ in "sun.max.fill" }
    private let volume = LevelControl(label: "Volume", title: "Volume") { level in
        level <= 0 ? "speaker.slash.fill" : level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
    private let playPause = PlayPauseView()
    private var clock: Timer?
    private(set) var isShown = false
    private var minimized = false {
        didSet {
            let visible = isShown && !minimized
            battery.presented = visible
            for button in usageButtons { button.presented = visible }
        }
    }
    private var last: (claude: QuotaWindow?, claudeStale: Bool, grok: QuotaWindow?, grokStale: Bool, gemini: QuotaWindow?, geminiStale: Bool, codex: QuotaWindow?, codexStale: Bool) = (nil, true, nil, true, nil, true, nil, true)

    init(open: @escaping () -> Void) {
        self.open = open
        super.init()
        for button in [claudeButton, grokButton, neonButton, codexButton] {
            button.target = self
            button.action = #selector(openPanel)
        }
        for label in [playingLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            label.lineBreakMode = .byTruncatingTail
        }
        battery.isHidden = true
        // Match the 40-point play and volume slots without stretching the ring.
        battery.target = batteryMenu
        battery.action = #selector(BatteryMenu.toggle)
        battery.setAccessibilityHelp("Show battery status and settings")
        battery.widthAnchor.constraint(equalToConstant: 40).isActive = true
        playingLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        battery.setContentCompressionResistancePriority(.required, for: .horizontal)
        playingLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
        brightness.onChange = { SystemControls.brightness = $0 }
        // Send play or pause to match the icon just shown.
        playPause.onTap = { [weak self] in
            guard let self else { return }
            SystemControls.send(self.playPause.playing ? .play : .pause)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.tick() }
        }
        volume.onChange = { SystemControls.volume = $0 }
        playingLabel.textColor = touchBarInk.withAlphaComponent(0.85)
        playPause.tint = touchBarInk
        for control in [brightness, volume] { control.tint = touchBarInk }
        redrawChips()
        bar.delegate = self
        bar.defaultItemIdentifiers = [Self.claudeID, .fixedSpaceSmall,
                                      Self.grokID, .fixedSpaceSmall, Self.neonID, .fixedSpaceSmall, Self.codexID, .flexibleSpace,
                                      Self.playingID, .fixedSpaceSmall, Self.dateTimeID, .fixedSpaceSmall, Self.batteryID, .fixedSpaceSmall, Self.mediaID, .fixedSpaceSmall, Self.volumeID, .fixedSpaceSmall, Self.brightnessID, .fixedSpaceSmall, Self.handBackID]
    }
    func updateBattery(_ state: PowerWatch.State?) {
        batteryMenu.update(state)
        battery.setCharging(state?.charging == true)
        battery.isHidden = state == nil
        guard let state else { return }
        battery.image = batteryRingImage(percent: state.percent, charging: state.charging)
        let status = state.charging ? ", charging" : ""
        battery.setAccessibilityLabel("Battery, \(state.percent) percent\(status)")
    }

    // Claude, Grok Bot, Neon and Codex; a nil service hides its chip.
    // Simple style: logo and gauge only, no % or reset time.
    var showDots = true { didSet { if showDots != oldValue && !simple { redrawChips() } } }
    var simple = false { didSet { if simple != oldValue { redrawChips() } } }
    func update(claude: QuotaWindow?, claudeStale: Bool, grok: QuotaWindow?, grokStale: Bool,
                gemini: QuotaWindow? = nil, geminiStale: Bool = true,
                codex: QuotaWindow? = nil, codexStale: Bool = true) {
        last = (claude, claudeStale, grok, grokStale, gemini, geminiStale, codex, codexStale)
        redrawChips()
    }
    private var spriteCache: [String: IdleSprite] = [:]
    private func cachedSprite(_ key: String, build: () -> IdleSprite) -> IdleSprite {
        if let existing = spriteCache[key] { return existing }
        let built = build()
        spriteCache[key] = built
        return built
    }
    private func redrawChips() {
        let animate = isShown && !minimized
        let iconSize: CGFloat = simple ? 15 : 14
        let claudeHeight: CGFloat = simple ? 13 : 12
        let neonLogo = antigravityImage(size: iconSize, color: true)
        let codexLogo = codexMarkImage(size: iconSize, tint: .white)
        let mode = simple ? "simple" : "std"
        claudeButton.configure(logo: claudeMascotImage(height: claudeHeight),
                               idleFrames: self.cachedSprite("claude-\(mode)") { IdleSprite.claude(height: claudeHeight) },
                               window: last.claude, accent: Self.claudeOrange, stale: last.claudeStale, simple: simple, showDots: showDots, animated: animate)
        claudeButton.setAccessibilityLabel(last.claude.map { "Claude, \($0.remaining) percent left in 5 hours" } ?? "Claude usage")
        grokButton.configure(logo: grokAppIconImage(size: iconSize),
                             idleFrames: self.cachedSprite("grok-\(mode)") { IdleSprite.grok(size: iconSize) },
                             window: last.grok, accent: Self.grokGreen, stale: last.grokStale, simple: simple, showDots: showDots, animated: animate)
        grokButton.setAccessibilityLabel(last.grok.map { "Grok Bot, \($0.remaining) percent left this week" } ?? "Grok Bot usage unavailable")
        neonButton.isHidden = last.gemini == nil
        neonButton.configure(logo: neonLogo,
                             idleFrames: self.cachedSprite("neon-\(mode)") { IdleSprite.geminiLaunch(logo: neonLogo) },
                             window: last.gemini, accent: Self.neonBlue, stale: last.geminiStale, simple: simple, showDots: showDots, animated: animate)
        neonButton.setAccessibilityLabel(last.gemini.map { "Neon, \($0.remaining) percent left" } ?? "Neon usage")
        codexButton.isHidden = last.codex == nil
        codexButton.configure(logo: codexLogo,
                              idleFrames: self.cachedSprite("codex-\(mode)") { IdleSprite.codexFlashSpin(logo: codexLogo) },
                              window: last.codex, accent: touchBarInk, stale: last.codexStale, simple: simple, showDots: showDots, animated: animate)
        codexButton.setAccessibilityLabel(last.codex.map { "Codex, \($0.remaining) percent left" } ?? "Codex usage")
    }
    // Meters and what is playing, every 5 seconds while shown.
    private var lastMinute: DateInterval?
    private func tick() {
        guard isShown && !minimized else { return }
        let now = Date()
        let minute = Calendar.current.dateInterval(of: .minute, for: now)
        if lastMinute != minute {
            lastMinute = minute
            dateTime.update(at: now)
            redrawChips()
        }
        if let value = SystemControls.brightness { brightness.value = value }
        if let value = SystemControls.volume { volume.value = SystemControls.muted ? 0 : value }
        SystemControls.nowPlaying { [weak self] title, playing in
            guard let self, self.isShown && !self.minimized else { return }
            let text = title ?? ""
            if self.playingLabel.stringValue != text { self.playingLabel.stringValue = text }
            self.playingLabel.isHidden = title == nil
            // Only when macOS shares the player; otherwise the icon follows taps.
            if let playing { self.playPause.set(playing: playing) }
        }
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
        resumeControls()
    }
    // Re-presents the modal Touch Bar after sleep/wake, unlock, or re-opening
    // Brim, unless the user explicitly handed it back to the front app.
    func ensurePresented() {
        guard isShown, !minimized, PrivateTouchBar.isAvailable else { return }
        show()
    }
    private func resumeControls() {
        minimized = false
        lastMinute = nil
        tick()
        clock?.invalidate()
        // Align the existing five-second tick with minute boundaries.
        let next = (floor(Date().timeIntervalSince1970 / 5) + 1) * 5
        let timer = Timer(fire: Date(timeIntervalSince1970: next), interval: 5, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }
    func hide() {
        guard isShown else { return }
        battery.presented = false
        for button in usageButtons { button.presented = false }
        batteryMenu.dismiss()
        clock?.invalidate()
        PrivateTouchBar.call("dismissSystemModalTouchBar:", bar)
        PrivateTouchBar.setPresence?(Self.trayID.rawValue as CFString, false)
        isShown = false
    }
    // Hands the Touch Bar back to the front app; the Control Strip's mascot
    // button brings this bar back.
    @objc private func handBack() { PrivateTouchBar.call("minimizeSystemModalTouchBar:", bar); minimized = true; clock?.invalidate() }
    @objc private func bringBack() { PrivateTouchBar.present(bar, trayID: Self.trayID); resumeControls() }
    @objc private func openPanel() { open() }
    // Borderless icon button in the bar's ink colour, so nothing has a grey bezel.
    private func icon(_ symbol: String, _ action: Selector, label: String, size: CGFloat = 15) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))!
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.contentTintColor = touchBarInk
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        // Full Touch Bar height with the symbol centred, so nothing is clipped.
        button.widthAnchor.constraint(equalToConstant: 40).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return button
    }
    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: identifier)
        switch identifier {
        case Self.claudeID: item.view = claudeButton
        case Self.grokID: item.view = grokButton
        case Self.neonID: item.view = neonButton
        case Self.codexID: item.view = codexButton
        case Self.playingID: item.view = playingLabel
        case Self.dateTimeID:
            // Match the visible inset of the centered Play glyph in its 40pt slot.
            let slot = NSStackView(views: [dateTime])
            slot.alignment = .centerY
            slot.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 12)
            item.view = slot
        case Self.batteryID: item.view = battery
        case Self.mediaID:
            item.view = playPause
        case Self.brightnessID:
            item.view = brightness
        case Self.volumeID:
            item.view = volume
        case Self.handBackID:
            item.view = icon("chevron.compact.right", #selector(handBack), label: "Show the app's Touch Bar")
        default: return nil
        }
        item.view.appearance = NSAppearance(named: .darkAqua)
        return item
    }
}
