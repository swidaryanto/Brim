import AppKit
import SwiftUI

enum PanelTab { case usage, music, tasks }

// Round icon tabs at the top of the panel: usage, music and tasks.
struct PanelTabs: View {
    @Binding var selection: PanelTab
    var musicPlaying: Bool
    var tasksOverdue = false
    var body: some View {
        HStack(spacing: 6) {
            tab(.usage, symbol: "gauge.with.dots.needle.50percent", help: "Usage")
            tab(.music, symbol: "music.note", help: "Now Playing")
            tab(.tasks, symbol: "checklist", help: "Todoist")
            Spacer()
        }
    }
    private func tab(_ value: PanelTab, symbol: String, help: String) -> some View {
        let selected = selection == value
        return Button(action: { withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { selection = value } }) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                .frame(width: 34, height: 20)
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.85))
                .background(selected ? Color.white.opacity(0.92) : Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.14), lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    // A dot on the music tab while something plays.
                    if value == .music && musicPlaying && !selected {
                        Circle().fill(Color.green).frame(width: 4, height: 4).offset(x: -5, y: 3)
                    }
                    // A red dot on the tasks tab while something is overdue.
                    if value == .tasks && tasksOverdue && !selected {
                        Circle().fill(Color.red).frame(width: 4, height: 4).offset(x: -5, y: 3)
                    }
                }
        }.buttonStyle(.plain).help(help)
    }
}

// Album art with a soft corner, or a note when there is none.
struct ArtworkView: View {
    var image: NSImage?
    var size: CGFloat
    var corner: CGFloat
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else {
                ZStack { Color.white.opacity(0.1); Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.secondary) }
            }
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

// Little sound-wave bars that move while music plays.
struct WaveBars: View {
    var playing: Bool
    var color: Color = .white
    var bars = 4
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<bars, id: \.self) { index in
                    let wave = (sin(t * (5 + Double(index) * 1.7) + Double(index) * 1.3) + 1) / 2
                    Capsule().fill(color).frame(width: 2.5).frame(height: playing ? 4 + 10 * wave : 3)
                }
            }.frame(height: 14)
        }
    }
}

// Thin progress bar you can click or drag to jump in the song.
struct SeekBar: View {
    var progress: Double
    var seek: (Double) -> Void
    @State private var dragging: Double?
    var body: some View {
        GeometryReader { geometry in
            let value = min(max(dragging ?? progress, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Color.white.opacity(0.85)).frame(width: max(4, geometry.size.width * value))
            }
            .frame(height: dragging == nil ? 4 : 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragging = min(max($0.location.x / geometry.size.width, 0), 1) }
                .onEnded { _ in if let dragging { seek(dragging) }; dragging = nil })
        }.frame(height: 14)
    }
}

// Now Playing tab, two rows: art, title and artist with the controls on
// the right; then progress with times.
struct MusicPlayerView: View {
    @ObservedObject var player: NowPlaying
    var body: some View {
        if player.hasTrack {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    ArtworkView(image: player.artwork, size: 44, corner: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.title ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(player.artist ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        control("backward.fill", size: 13, help: "Previous", action: player.previous)
                        control(player.playing ? "pause.fill" : "play.fill", size: 18, help: player.playing ? "Pause" : "Play", action: player.togglePlayPause)
                        control("forward.fill", size: 13, help: "Next", action: player.next)
                    }
                }
                if player.duration > 0 {
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        let elapsed = player.elapsed(at: context.date)
                        HStack(spacing: 10) {
                            Text(timeText(elapsed)).frame(width: 30, alignment: .leading)
                            SeekBar(progress: elapsed / player.duration) { player.seek(to: $0 * player.duration) }
                            Text("-" + timeText(max(player.duration - elapsed, 0))).frame(width: 34, alignment: .trailing)
                        }.font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }.padding(.bottom, 4)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(.secondary)
                Text("Nothing playing").font(.system(size: 13, weight: .semibold))
                Text("Play music in any app or browser tab, like YouTube Music in Chrome.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 18)
        }
    }
    private func control(_ symbol: String, size: CGFloat, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 30, height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.white).help(help)
    }
}

// Small tab around the notch while music plays and the panel is closed:
// album art on the left of the notch, moving sound-wave bars on the right.
// It widens out of the notch with a spring; click it to open the player.
struct CompactNowPlayingView: View {
    @ObservedObject var model: QuotaModel
    @ObservedObject var player: NowPlaying
    static let side: CGFloat = 30
    // A real notch hides the middle, so only art and bars show beside it.
    // Without one, the tab matches the brightness/volume tab: 235pt wide
    // with the song title next to the art.
    static func hasNotch(_ model: QuotaModel) -> Bool { model.notchWidth >= 100 }
    static func width(_ model: QuotaModel) -> CGFloat {
        (hasNotch(model) ? model.notchWidth + side * 2 : 235) + 12
    }
    var body: some View {
        let shown = model.compactShown
        let height = max(model.topInset, 24)
        HStack(spacing: 8) {
            ArtworkView(image: player.artwork, size: min(height - 8, 18), corner: 4)
            if !Self.hasNotch(model) {
                Text(player.title ?? "").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 4)
            WaveBars(playing: player.playing, color: .white.opacity(0.85), bars: 4).scaleEffect(0.8)
        }
        // Clear of the curved ears, with room on both sides.
        .padding(.horizontal, 16)
        .opacity(shown ? 1 : 0)
        .animation(shown ? .easeOut(duration: 0.2).delay(0.1) : .easeIn(duration: 0.1), value: shown)
        .frame(width: shown ? Self.width(model) : model.notchWidth + 12, height: height)
        .background(Color.black, in: NotchPanelShape(ear: 6, radius: 10))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

// Window for the compact tab, sitting over the menu bar at the notch.
final class NowPlayingCompact {
    private let model: QuotaModel
    private let panel: CompactPanel
    private var hideWork: DispatchWorkItem?
    init(model: QuotaModel, player: NowPlaying, open: @escaping () -> Void) {
        self.model = model
        panel = CompactPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.onClick = open
        let host = NSHostingView(rootView: CompactNowPlayingView(model: model, player: player))
        host.sizingOptions = []
        panel.contentView = host
    }
    func set(shown: Bool, on screen: NSScreen?) {
        guard shown != model.compactShown || (shown && !panel.isVisible) else { return }
        hideWork?.cancel()
        if shown, let screen {
            let width = CompactNowPlayingView.width(model)
            let height = max(model.topInset, 24)
            panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height), display: false)
            var instant = Transaction(); instant.disablesAnimations = true
            withTransaction(instant) { model.compactShown = false }
            panel.orderFrontRegardless()
            DispatchQueue.main.async { [weak self] in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { self?.model.compactShown = true }
            }
        } else if !shown {
            withAnimation(.spring(response: 0.3, dampingFraction: 1)) { model.compactShown = false }
            let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }
}

private final class CompactPanel: NSPanel {
    var onClick: () -> Void = {}
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseUp { onClick() }
        super.sendEvent(event)
    }
}
