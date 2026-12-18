import AppKit
import SwiftUI

// One independently updated meter per service. Animate the fill layers only,
// so labels, tap targets and unchanging dots stay put during a quota update.
final class UsageDotMeter: NSView {
    private var fills: [CALayer] = []
    private var previous: QuotaWindow?
    private let trackAlpha: CGFloat

    init(trackAlpha: CGFloat) {
        self.trackAlpha = trackAlpha
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard fills.count > 1 else { return }
        let diameter = min(5, bounds.height, bounds.width / CGFloat(fills.count) * 0.65)
        let step = (bounds.width - diameter) / CGFloat(fills.count - 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, fill) in fills.enumerated() {
            let rect = CGRect(x: CGFloat(index) * step, y: (bounds.height - diameter) / 2,
                              width: diameter, height: diameter)
            fill.superlayer?.frame = rect
            fill.frame = CGRect(origin: .zero, size: rect.size)
            fill.superlayer?.cornerRadius = diameter / 2
            fill.cornerRadius = diameter / 2
        }
        CATransaction.commit()
    }

    func update(_ reading: QuotaWindow?, count: Int, color: NSColor, animated: Bool, reduceMotion: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let old = previous
        previous = reading
        let resized = fills.count != count
        if resized {
            for fill in fills { fill.superlayer?.removeFromSuperlayer() }
            fills = (0..<count).map { _ in
                let track = CALayer()
                track.backgroundColor = NSColor.white.withAlphaComponent(trackAlpha).cgColor
                let fill = CALayer()
                track.addSublayer(fill)
                layer?.addSublayer(track)
                return fill
            }
            needsLayout = true
        }
        let before = Float(old?.remaining ?? 0) * Float(count) / 100
        let after = Float(reading?.remaining ?? 0) * Float(count) / 100
        let canAnimate = animated && old != nil && reading != nil && old?.seconds == reading?.seconds
        // A small upward correction in the same period should not look like a reset.
        let rolledOver: Bool
        if let previousReset = old?.reset, let nextReset = reading?.reset {
            rolledOver = previousReset <= Date() && nextReset > previousReset
        } else {
            rolledOver = false
        }
        let refill = after > before && (reading?.remaining == 100 || rolledOver)
        let first = Int(min(before, after).rounded(.down))
        let last = Int(max(before, after).rounded(.up)) - 1
        // Stagger just the changed dots within a fixed total duration.
        let cascade = !reduceMotion && first < last && (refill || after < before)
        let spread = cascade ? (refill ? 0.11 : 0.04) : 0
        let now = CACurrentMediaTime()
        for (index, fill) in fills.enumerated() {
            fill.backgroundColor = color.cgColor
            let from = min(1, max(0, before - Float(index)))
            let to = min(1, max(0, after - Float(index)))
            if resized || !canAnimate { fill.opacity = to; fill.removeAllAnimations() }
            guard canAnimate, from != to else { continue }
            let current = resized ? from : (fill.presentation()?.opacity ?? fill.opacity)
            fill.opacity = to
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = current
            fade.toValue = to
            let order = refill ? index - first : last - index
            fade.beginTime = now + spread * Double(order) / Double(max(1, last - first))
            fade.duration = (reduceMotion ? 0.10 : refill ? 0.25 : 0.16) - spread
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            fade.fillMode = .backwards
            fill.add(fade, forKey: "quota")
        }
    }
}

struct UsageDots: NSViewRepresentable {
    let reading: QuotaWindow
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> UsageDotMeter { UsageDotMeter(trackAlpha: 0.16) }
    func updateNSView(_ meter: UsageDotMeter, context: Context) {
        meter.update(reading, count: 15, color: NSColor(color),
                     animated: meter.window?.isVisible == true, reduceMotion: reduceMotion)
    }
}
