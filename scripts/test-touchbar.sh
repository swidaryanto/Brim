#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
# Standard and Simple share this item order. No leading spacer or Escape key.
grep -Eq 'bar[.]defaultItemIdentifiers = \[Self[.]claudeID,' Sources/Brim/TouchBar.swift || {
    print -u2 'Expected Claude at the left edge of the Touch Bar'
    exit 1
}
test_file="$(mktemp /tmp/brim-touchbar.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import AppKit' > "$test_file"
sed -n '/^struct QuotaWindow /,/^}/p' Sources/Brim/main.swift >> "$test_file"
cat Sources/Brim/UsageDots.swift >> "$test_file"
sed -n '/^let touchBarInk /,/^final class MeterView/{ /^final class MeterView/!p; }' Sources/Brim/TouchBar.swift >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let app = NSApplication.shared
let dateTime = TouchBarClock()
let midnight = Calendar.current.startOfDay(for: Date())
let before = midnight.addingTimeInterval(-60)
dateTime.update(at: before)
let previous = dateTime.stringValue
assert(previous.hasSuffix(before.formatted(date: .omitted, time: .shortened)))
dateTime.update(at: midnight)
let today = midnight.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
assert(previous != dateTime.stringValue && dateTime.stringValue.hasPrefix(today))
assert(dateTime.stringValue == today + "\n" + midnight.formatted(date: .omitted, time: .shortened))
assert(dateTime.alignment == .right && dateTime.intrinsicContentSize.height >= 18)
assert(dateTime.intrinsicContentSize.height <= 30 && dateTime.intrinsicContentSize.width > 0)
print("Passed: Touch Bar date and time at midnight", dateTime.stringValue, dateTime.intrinsicContentSize)
let logo = NSImage(size: NSSize(width: 14, height: 14))
let quota = QuotaWindow(seconds: 18000, used: 42, reset: Date())
let cached = UsageButton()
var logoLoads = 0
func makeLogo() -> NSImage { logoLoads += 1; return logo }
func refreshChip(_ now: Date, stale: Bool = false) {
    let reading = QuotaWindow(seconds: 18000, used: 42, reset: midnight.addingTimeInterval(3600))
    cached.configure(logo: makeLogo(), window: reading, accent: .white, stale: stale, simple: false, animated: false, now: now)
}
refreshChip(before)
let original = cached.image
refreshChip(before.addingTimeInterval(5))
assert(logoLoads == 1 && cached.image === original)
refreshChip(midnight)
assert(logoLoads == 2 && cached.image !== original)
refreshChip(midnight, stale: true)
assert(logoLoads == 3)
print("Passed: unchanged chips reuse the image and midnight and stale changes refresh it")
// Sample only the lettering above the horizontal gauge. Multiply by alpha
// to measure the brightness that reaches the black Touch Bar surface.
func peak(_ image: NSImage, from: Int, to: Int) -> CGFloat {
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    let scale = rep.pixelsHigh / 30
    var brightest: CGFloat = 0
    for x in (from * scale)..<min(to * scale, rep.pixelsWide) {
        for y in (4 * scale)..<(20 * scale) {
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            brightest = max(brightest, c.greenComponent * c.alphaComponent)
        }
    }
    return brightest
}
func textCenter(_ image: NSImage, from: Int, to: Int) -> CGFloat {
    let pixels = NSBitmapImageRep(data: image.tiffRepresentation!)!
    let scale = pixels.pixelsHigh / 30
    let rows = (0..<pixels.pixelsHigh).filter { y in
        (from * scale..<to * scale).contains { x in pixels.colorAt(x: x, y: y)!.alphaComponent > 0.15 }
    }
    assert(!rows.isEmpty)
    return CGFloat(rows.first! + rows.last! + 1) / CGFloat(2 * scale)
}
func checkMotion(count: Int) {
    let meter = UsageDotMeter(trackAlpha: 0.16)
    meter.frame.size = NSSize(width: 118, height: 6)
    func show(_ percent: Int?, reduced: Bool = false, animate: Bool = true) {
        let reading = percent.map { QuotaWindow(seconds: 18000, used: 100 - $0, reset: nil) }
        meter.update(reading, count: count, color: .white, animated: animate, reduceMotion: reduced)
        meter.layoutSubtreeIfNeeded()
    }
    func fades() -> [CABasicAnimation] {
        meter.layer!.sublayers!.compactMap { $0.sublayers![0].animation(forKey: "quota") as? CABasicAnimation }
    }
    show(80)
    assert(fades().isEmpty)
    show(20)
    let drain = fades()
    assert(drain.count == count * 3 / 5 && drain.first!.beginTime > drain.last!.beginTime)
    assert(abs(drain.first!.beginTime - drain.last!.beginTime + drain.last!.duration - 0.16) < 0.001)
    show(20)
    assert(fades().first!.beginTime == drain.first!.beginTime, "Refresh restarted motion")
    show(100)
    let refill = fades()
    assert(refill.first!.beginTime < refill.last!.beginTime)
    assert(abs(refill.last!.beginTime - refill.first!.beginTime + refill.last!.duration - 0.25) < 0.001)
    show(0, reduced: true)
    assert(fades().count == count && fades().allSatisfy { $0.duration == 0.10 && $0.beginTime == fades().first!.beginTime })
    show(nil)
    show(60)
    assert(fades().isEmpty)
    show(30, animate: false)
    assert(fades().isEmpty)
}
checkMotion(count: 15)
checkMotion(count: 10)
print("Passed: drain, interruption, refill, unchanged refresh, missing data and Reduce Motion")
for mode in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
    app.appearance = NSAppearance(named: mode)
    app.appearance!.performAsCurrentDrawingAppearance {
        let usage = UsageButton()
        usage.configure(logo: logo, window: quota, accent: .white, stale: false, simple: false, animated: true)
        let chip = usage.image!
        usage.frame.size = chip.size
        usage.layoutSubtreeIfNeeded()
        assert(usage.dots.frame.width == chip.size.width - 21 && usage.dots.frame.height == 3)
        assert(usage.dots.hitTest(.zero) == nil)
        let tracks = usage.dots.layer!.sublayers!
        assert(tracks.first!.sublayers![0].opacity == 1 && tracks.last!.sublayers![0].opacity == 0)
        assert(tracks[1].frame.minX > tracks[0].frame.maxX)
        assert(peak(chip, from: 21, to: 42) > 0.7, "Percentage too dark")
        assert(peak(chip, from: 50, to: Int(chip.size.width)) > 0.48, "Reset time too dark")
        func standard(_ reading: QuotaWindow, dots: Bool) {
            usage.configure(logo: logo, window: reading, accent: .white, stale: false,
                            simple: false, showDots: dots, animated: true)
        }
        standard(quota, dots: false)
        let centered = usage.image!
        assert(usage.dots.isHidden && centered !== chip && centered.size == chip.size)
        assert(abs(textCenter(centered, from: 21, to: 42) - 15) < 2)
        assert(abs(textCenter(centered, from: 50, to: Int(chip.size.width)) - 15) < 2)
        for image in [chip, centered] {
            let percentage = textCenter(image, from: 21, to: 42)
            let reset = textCenter(image, from: 46, to: Int(image.size.width))
            assert(abs(percentage - reset) <= 0.5, "Misaligned labels: \(percentage), \(reset)")
        }
        standard(quota, dots: false)
        assert(usage.image === centered)
        let changed = QuotaWindow(seconds: 18000, used: 69, reset: quota.reset)
        standard(changed, dots: false)
        standard(changed, dots: true)
        assert(!usage.dots.isHidden && usage.image!.size == chip.size)
        assert(usage.dots.layer!.sublayers!.allSatisfy { $0.sublayers![0].animation(forKey: "quota") == nil })
        standard(quota, dots: false)
        usage.configure(logo: logo, window: quota, accent: .white, stale: false, simple: true, showDots: false, animated: true)
        print("Passed: text-only centering, cache, restoring dots without replay and switching to Simple")
        assert(usage.dots.isHidden)
        let gauge = NSBitmapImageRep(data: usage.image!.tiffRepresentation!)!
        let gaugeScale = gauge.pixelsHigh / 30
        func alpha(_ y: Int) -> CGFloat {
            gauge.colorAt(x: 28 * gaugeScale, y: y * gaugeScale)!.alphaComponent
        }
        assert(alpha(21) > 0.8 && alpha(8) < 0.1 && alpha(17) > 0.8, "Continuous gauge fill")
        print("Passed: standard dots and simple vertical gauge")
        let compact = compactChipImage(logo: logo, window: nil, stale: true)
        assert(peak(compact, from: 22, to: 35) > 0.7, "Missing usage dash too dark")
        let button = BatteryButton()
        button.presented = true
        for (level, charging) in [(0, false), (16, false), (20, false), (21, false), (60, false), (61, false), (100, false), (0, true), (20, true), (45, true), (85, true), (100, true)] {
            let ring = batteryRingImage(percent: level, charging: charging)
            assert(ring.size == NSSize(width: 24, height: 30))
            assert(peak(ring, from: 8, to: 16) > 0.7, "Battery number too dark")
            let pixels = NSBitmapImageRep(data: ring.tiffRepresentation!)!
            let scale = pixels.pixelsHigh / 30
            let bottom = pixels.colorAt(x: 12 * scale, y: 23 * scale)!
            assert(bottom.alphaComponent > 0.2, "Ellipse must be continuous at the bottom")
            let arc = pixels.colorAt(x: 4 * scale, y: 14 * scale)!.usingColorSpace(.sRGB)!
            let center = pixels.colorAt(x: 12 * scale, y: 16 * scale)!.usingColorSpace(.sRGB)!
            button.image = ring
            button.setCharging(charging)
            button.layoutSubtreeIfNeeded()
            let bolt = button.layer!.sublayers!.compactMap { $0 as? CAShapeLayer }.first!
            assert(center.alphaComponent < 0.1, "Bolt must be separate from the static image")
            assert(bolt.isHidden == !charging)
            let animating = bolt.animation(forKey: "chargingPulse") != nil
            assert(animating == (charging && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
            if charging {
                assert(arc.blueComponent > arc.greenComponent && arc.greenComponent > arc.redComponent)
                assert(bolt.path!.contains(CGPoint(x: 3, y: 5)))
            } else {
                if level <= 20 { assert(arc.redComponent > 0.9 && arc.greenComponent < 0.5) }
                else if level <= 60 { assert(arc.redComponent > 0.9 && arc.greenComponent > 0.6) }
                else { assert(arc.greenComponent > 0.7 && arc.redComponent < 0.4) }
            }
        }
        button.presented = false
        let bolt = button.layer!.sublayers!.compactMap { $0 as? CAShapeLayer }.first!
        assert(bolt.animation(forKey: "chargingPulse") == nil)
        button.presented = true
        button.setCharging(false)
        assert(bolt.isHidden && bolt.animation(forKey: "chargingPulse") == nil)
        print("Passed: battery colors, charging pulse, hiding and unplugging")
        print("Passed: percentage, reset and compact dash", mode.rawValue)
    }
}
let idleButton = UsageButton(floatPhase: 0.6)
idleButton.presented = true
var idleLoads = 0
func makeIdleLogo() -> NSImage { idleLoads += 1; return logo }
let claudeSprite = IdleSprite.claude(height: 12)
let grokSprite = IdleSprite.grok(size: 14)
let drawnLogo = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
    NSColor.white.setFill(); NSBezierPath(ovalIn: rect).fill(); return true
}
let neonSprite = IdleSprite.geminiLaunch(logo: drawnLogo)
let codexSprite = IdleSprite.codexFlashSpin(logo: drawnLogo)
assert(claudeSprite.frames.count == 8 && grokSprite.frames.count == 8)
assert(neonSprite.frames.count == 12 && codexSprite.frames.count == 36)
let full = QuotaWindow(seconds: 18000, used: 0, reset: midnight.addingTimeInterval(3600))
idleButton.configure(logo: makeIdleLogo(), idleFrames: claudeSprite, window: full, accent: .white, stale: false, simple: false, showDots: true, animated: true, now: before)
let idleChip = idleButton.image!
assert(idleButton.dots.isHidden && idleChip.size == NSSize(width: 20, height: 30))
let idleLayer = idleButton.layer!.sublayers!.first { $0.contents != nil }!
assert(!idleLayer.isHidden && abs(idleLayer.opacity - 0.78) < 0.01)
let spriteAnim = idleLayer.animation(forKey: "idleFrames") as? CAKeyframeAnimation
if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
    assert(spriteAnim != nil && spriteAnim!.keyPath == "contents")
    assert(spriteAnim!.calculationMode == .discrete && spriteAnim!.values?.count == 8)
    assert(spriteAnim!.duration == claudeSprite.duration && spriteAnim!.repeatCount == .infinity)
} else {
    assert(spriteAnim == nil)
}
idleButton.configure(logo: makeIdleLogo(), idleFrames: claudeSprite, window: full, accent: .white, stale: false, simple: false, showDots: true, animated: true, now: midnight)
assert(idleLoads == 1 && idleButton.image === idleChip, "Idle chip should stay cached across minute ticks")
idleButton.presented = false
assert(idleLayer.animation(forKey: "idleFrames") == nil, "Idle sprite must stop when Touch Bar is hidden")
idleButton.presented = true
idleButton.configure(logo: makeIdleLogo(), idleFrames: claudeSprite, window: full, accent: .white, stale: false, simple: true, showDots: false, animated: true, now: midnight)
assert(idleButton.dots.isHidden && idleButton.image!.size == NSSize(width: 20, height: 30), "Idle chip should also collapse in Simple mode")
idleButton.configure(logo: makeIdleLogo(), idleFrames: claudeSprite, window: full, accent: .white, stale: false, simple: false, showDots: true, animated: true, now: midnight)
assert(idleButton.dots.isHidden && idleButton.image!.size == NSSize(width: 20, height: 30))
idleButton.configure(logo: makeIdleLogo(), idleFrames: claudeSprite, window: quota, accent: .white, stale: false, simple: false, showDots: true, animated: true, now: midnight)
idleButton.frame.size = idleButton.image!.size
idleButton.layoutSubtreeIfNeeded()
assert(idleLayer.isHidden && idleLayer.animation(forKey: "idleFrames") == nil)
assert(!idleButton.dots.isHidden && idleButton.image!.size.width > 20, "Active chip should expand back")
assert(idleButton.dots.layer!.sublayers!.allSatisfy { $0.sublayers![0].animation(forKey: "quota") == nil })
idleButton.configure(logo: makeIdleLogo(), idleFrames: claudeSprite, window: full, accent: .white, stale: true, simple: false, showDots: true, animated: true, now: midnight)
assert(idleLayer.isHidden && !idleButton.dots.isHidden && idleButton.image!.size.width > 20, "Stale 100% chip should stay expanded")
print("Passed: idle 100% frame-by-frame sprite collapse, cache, Simple mode, expand without replay and stale preservation")
SWIFT
swift "$test_file"
