#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
test_file="$(mktemp /tmp/brim-touchbar.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import AppKit' > "$test_file"
sed -n '/^struct QuotaWindow /,/^}/p' Sources/Brim/main.swift >> "$test_file"
sed -n '/^let touchBarInk /,/^final class MeterView/{ /^final class MeterView/!p; }' Sources/Brim/TouchBar.swift >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let app = NSApplication.shared
let logo = NSImage(size: NSSize(width: 14, height: 14))
let quota = QuotaWindow(seconds: 18000, used: 42, reset: Date())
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
for mode in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
    app.appearance = NSAppearance(named: mode)
    app.appearance!.performAsCurrentDrawingAppearance {
        let chip = usageChipImage(logo: logo, window: quota, accent: .white, stale: false)
        assert(peak(chip, from: 21, to: 42) > 0.7, "Percentage too dark")
        assert(peak(chip, from: 50, to: Int(chip.size.width)) > 0.48, "Reset time too dark")
        // At 58% the first dots should be bright and the last dots dim.
        for vertical in [false, true] {
            let image = vertical ? compactChipImage(logo: logo, window: quota, stale: false) : chip
            let pixels = NSBitmapImageRep(data: image.tiffRepresentation!)!
            let scale = pixels.pixelsHigh / 30
            func alpha(_ x: Double, _ y: Double) -> CGFloat {
                pixels.colorAt(x: Int(x * Double(scale)), y: Int(y * Double(scale)))!.alphaComponent
            }
            let first = vertical ? alpha(28.5, 21) : alpha(22.5, 23.5)
            let last = vertical ? alpha(28.5, 8) : alpha(image.size.width - 1.5, 23.5)
            if vertical {
                assert(first > 0.8 && last < 0.1 && alpha(28.5, 17) > 0.8, "Continuous gauge fill")
            } else {
                assert(first > 0.8 && last > 0.1 && last < 0.3 && alpha(25, 23.5) < 0.1, "Dot contrast or spacing")
            }
        }
        print("Passed: standard dots and simple vertical gauge")
        let compact = compactChipImage(logo: logo, window: nil, stale: true)
        assert(peak(compact, from: 22, to: 35) > 0.7, "Missing usage dash too dark")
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
            if charging {
                assert(arc.blueComponent > arc.greenComponent && arc.greenComponent > arc.redComponent)
                assert(center.alphaComponent > 0.5 && center.blueComponent > center.redComponent, "Missing charging bolt")
            } else {
                assert(center.alphaComponent < 0.1, "Unexpected charging bolt")
                if level <= 20 { assert(arc.redComponent > 0.9 && arc.greenComponent < 0.5) }
                else if level <= 60 { assert(arc.redComponent > 0.9 && arc.greenComponent > 0.6) }
                else { assert(arc.greenComponent > 0.7 && arc.redComponent < 0.4) }
            }
        }
        print("Passed: red, amber and green thresholds, charging override and bolt")
        print("Passed: percentage, reset and compact dash", mode.rawValue)
    }
}
SWIFT
swift "$test_file"
