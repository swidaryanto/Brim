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
        print("Passed: percentage, reset and compact dash", mode.rawValue)
    }
}
SWIFT
swift "$test_file"
