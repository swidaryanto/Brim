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
        let compact = compactChipImage(logo: logo, window: nil, stale: true)
        assert(peak(compact, from: 22, to: 35) > 0.7, "Missing usage dash too dark")
        for (level, charging) in [(0, false), (16, false), (50, false), (75, true), (100, false)] {
            let ring = batteryRingImage(percent: level, charging: charging)
            assert(ring.size == NSSize(width: 24, height: 30))
            assert(peak(ring, from: 8, to: 16) > 0.7, "Battery number too dark")
            let pixels = NSBitmapImageRep(data: ring.tiffRepresentation!)!
            let scale = pixels.pixelsHigh / 30
            let bottom = pixels.colorAt(x: 12 * scale, y: 23 * scale)!
            assert(bottom.alphaComponent > 0.2, "Ellipse must be continuous at the bottom")
            let arc = pixels.colorAt(x: 4 * scale, y: 14 * scale)!.usingColorSpace(.sRGB)!
            if charging { assert(arc.greenComponent > arc.redComponent) }
            else if level == 16 { assert(arc.redComponent > arc.greenComponent) }
            else if level == 0 { assert(arc.alphaComponent < 0.5) }
            else { assert(arc.alphaComponent > 0.7) }
        }
        print("Passed: battery ring at 0, 16, 50, charging and 100")
        print("Passed: percentage, reset and compact dash", mode.rawValue)
    }
}
SWIFT
swift "$test_file"
