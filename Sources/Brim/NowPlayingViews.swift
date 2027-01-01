import AppKit
import Combine
import SwiftUI

enum PanelTab { case usage, music, tasks, meetings }

// Segmented section bar: words in Notch style, compact icons in Island style.
struct PanelTabs: View {
    @Binding var selection: PanelTab
    var musicPlaying: Bool
    var tasksOverdue = false
    var showMusic = true
    var showTasks = true
    var showMeetings = true
    var compact: Bool = false
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.86)
    var body: some View {
        let inset: CGFloat = compact ? 2 : 3
        return HStack(spacing: 0) {
            HStack(spacing: compact ? 1 : 2) {
                if compact {
                    iconSegment(.usage, symbol: "sparkles", help: "AI Usage")
                    if showMusic {
                        iconSegment(.music, symbol: "music.note", help: "Now Playing", dot: musicPlaying ? .green : nil)
                    }
                    if showTasks {
                        iconSegment(.tasks, symbol: "checklist", help: "Tasks", dot: tasksOverdue ? .red : nil)
                    }
                    if showMeetings {
                        iconSegment(.meetings, symbol: "calendar", help: "Meetings")
                    }
                } else {
                    labelSegment(.usage, title: "Usage", help: "Usage limits")
                    if showMusic {
                        labelSegment(.music, title: "Music", help: "Now Playing", dot: musicPlaying ? .green : nil)
                    }
                    if showTasks {
                        labelSegment(.tasks, title: "Tasks", help: "Todoist and Reminders", dot: tasksOverdue ? .red : nil)
                    }
                    if showMeetings {
                        labelSegment(.meetings, title: "Meetings", help: "Today's meetings")
                    }
                }
            }
            .padding(inset)
            .background(Color.white.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            Spacer(minLength: 0)
        }
    }
    private func labelSegment(_ value: PanelTab, title: String, help: String, dot: Color? = nil) -> some View {
        segmentButton(value, help: help) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 11, weight: selection == value ? .semibold : .medium))
                if let dot, selection != value {
                    Circle().fill(dot).frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 4)
        }
    }
    private func iconSegment(_ value: PanelTab, symbol: String, help: String, dot: Color? = nil) -> some View {
        segmentButton(value, help: help) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                .frame(width: 30, height: 18)
                .overlay(alignment: .topTrailing) {
                    if let dot, selection != value {
                        Circle().fill(dot).frame(width: 4, height: 4).offset(x: -4, y: 2)
                    }
                }
        }
    }
    private func segmentButton<Label: View>(_ value: PanelTab, help: String, @ViewBuilder label: () -> Label) -> some View {
        let selected = selection == value
        return Button(action: { withAnimation(spring) { selection = value } }) {
            label()
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.88))
                .background(selected ? Color.white.opacity(0.92) : Color.clear, in: Capsule())
                .contentShape(Capsule())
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

// Keep the last frame in the layout during fades without scheduling hidden updates.
private struct PlaybackSchedule: TimelineSchedule {
    let interval: TimeInterval
    let running: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        guard running else { return AnySequence([startDate]) }
        return AnySequence(PeriodicTimelineSchedule(from: startDate, by: interval).entries(from: startDate, mode: mode))
    }
}

// Enough room for the track's full minute count (including 3–4 digits)
// so elapsed and remaining labels never wrap or jitter the seek bar.
private func timeLabelWidth(for duration: Double, signed: Bool) -> CGFloat {
    let minutes = max(0, Int((duration / 60).rounded(.down)))
    let minDigits = max(2, String(minutes).count)
    let base: CGFloat = minDigits <= 2 ? 30 : CGFloat(30 + (minDigits - 2) * 8)
    return signed ? base + 5 : base
}

// Now Playing tab, two rows: art, title and artist with the controls on
// the right; then progress with times.
struct MusicPlayerView: View {
    let visible: Bool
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
                    TimelineView(PlaybackSchedule(interval: 0.5, running: visible && player.playing)) { context in
                        let elapsed = player.elapsed(at: context.date)
                        HStack(spacing: 10) {
                            Text(timeText(elapsed))
                                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                .frame(minWidth: timeLabelWidth(for: player.duration, signed: false), alignment: .leading)
                            SeekBar(progress: elapsed / player.duration) { player.seek(to: $0 * player.duration) }
                            Text("-" + timeText(max(player.duration - elapsed, 0)))
                                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                .frame(minWidth: timeLabelWidth(for: player.duration, signed: true), alignment: .trailing)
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
// Like the iPhone's Dynamic Island, hovering grows it in place into a small
// player (art, title, controls, progress); moving away shrinks it back.
// Clicking the art or title opens the full panel on the music tab.
struct CompactNowPlayingView: View {
    @ObservedObject var model: QuotaModel
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: Lyrics
    var open: () -> Void = {}
    static let side: CGFloat = 30
    static let expandedWidth: CGFloat = 380, expandedHeight: CGFloat = 92, lyricHeight: CGFloat = 14
    // Height of the hovered player's shape (from where the shape starts).
    static func expandedShape(_ model: QuotaModel) -> CGFloat {
        (model.islandStyle ? 84 : model.pillHeight + 76) + model.lyricExtra
    }
    // A real notch hides the middle, so only art and bars show beside it.
    // Without one, the tab matches the brightness/volume tab: 235pt wide
    // with the song title next to the art.
    static func hasNotch(_ model: QuotaModel) -> Bool { model.notchWidth >= 100 }
    static func width(_ model: QuotaModel) -> CGFloat {
        (hasNotch(model) ? model.notchWidth + side * 2 : 235) + 12
    }
    // What the pill shows for lyrics: a line (or half of a long one), a key
    // that changes when it does, and the pill width that fits it.
    struct Cue: Equatable { var text: String; var key: Int; var width: CGFloat }
    static let maxPillWidth: CGFloat = 420
    // Space around the text: 16 left, 8 + bars + 16 right.
    static let pillChrome: CGFloat = 16 + 8 + 18 + 16
    // Last width drawn, for the hover area.
    static var currentWidth: CGFloat = 247
    static let lyricFont = NSFont.systemFont(ofSize: 11, weight: .regular)
    static func textWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: lyricFont]).width) + 2
    }

    // E: the pill stretches to fit the line; a line still too long at the
    // widest pill is shown as two halves, the second from halfway through.
    private func cue(at date: Date) -> Cue? {
        guard model.lyricsShown, !Self.hasNotch(model), model.claudeBack == nil else { return nil }
        let elapsed = player.elapsed(at: date)
        guard let index = lyrics.index(at: elapsed) else { return nil }
        let line = lyrics.lines[index]
        guard !line.text.isEmpty else { return nil }
        let room = Self.maxPillWidth - Self.pillChrome
        let full = Self.textWidth(line.text)
        if full <= room {
            return Cue(text: line.text, key: index * 2, width: max(Self.width(model), full + Self.pillChrome))
        }
        let halves = Self.split(line.text)
        let next = index + 1 < lyrics.lines.count ? lyrics.lines[index + 1].time : line.time + 6
        let second = elapsed >= line.time + (next - line.time) / 2
        let widest = max(Self.textWidth(halves.0), Self.textWidth(halves.1))
        return Cue(text: second ? halves.1 : halves.0, key: index * 2 + (second ? 1 : 0),
                   width: min(Self.maxPillWidth, max(Self.width(model), widest + Self.pillChrome)))
    }
    // Splits at the space nearest the middle.
    static func split(_ text: String) -> (String, String) {
        let words = text.split(separator: " ")
        guard words.count > 1 else { return (text, "") }
        var best = 1, bestGap = Int.max
        for cut in 1..<words.count {
            let left = words[..<cut].joined(separator: " ").count, right = words[cut...].joined(separator: " ").count
            if abs(left - right) < bestGap { bestGap = abs(left - right); best = cut }
        }
        return (words[..<best].joined(separator: " "), words[best...].joined(separator: " "))
    }

    var body: some View {
        let followLyrics = model.compactShown && !model.compactExpanded && player.playing
            && model.lyricsShown && !Self.hasNotch(model) && model.claudeBack == nil
        TimelineView(PlaybackSchedule(interval: 0.25, running: followLyrics)) { context in
            content(cue: cue(at: context.date))
        }
    }
    private func content(cue: Cue?) -> some View {
        let shown = model.compactShown, expanded = shown && model.compactExpanded
        let height = model.pillHeight, extra = model.lyricExtra
        let pillWidth = cue?.width ?? Self.width(model)
        Self.currentWidth = pillWidth
        return ZStack(alignment: .top) {
            BrimShape(model: model, width: expanded ? Self.expandedWidth : (shown ? pillWidth : model.restWidth),
                      height: expanded ? Self.expandedShape(model) : height, card: expanded)
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: extra)
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: pillWidth)
            compact(height: height, cue: cue)
                .frame(width: pillWidth, height: height)
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: pillWidth)
                .padding(.top, model.shapeTop)
                .opacity(shown && !expanded ? 1 : 0)
                .animation(shown && !expanded ? .easeOut(duration: 0.2).delay(0.1) : .easeIn(duration: 0.1), value: shown && !expanded)
            expandedPlayer
                .frame(width: Self.expandedWidth)
                .padding(.top, model.islandStyle ? model.shapeTop + 12 : height + 4)
                .opacity(expanded ? 1 : 0)
                .scaleEffect(expanded ? 1 : 0.92, anchor: .top)
                .animation(expanded ? .easeOut(duration: 0.16).delay(0.05) : .easeIn(duration: 0.08), value: expanded)
                .allowsHitTesting(expanded)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
    @ViewBuilder private func compact(height: CGFloat, cue: Cue?) -> some View {
        if let back = model.claudeBack { claudeCountdown(back) } else { musicCompact(height: height, cue: cue) }
    }
    // Claude's limit is used up: mascot and the time left until it resets.
    private func claudeCountdown(_ back: Date) -> some View {
        TimelineView(PlaybackSchedule(interval: 15, running: model.compactShown && !model.compactExpanded)) { context in
            let minutes = max(Int(ceil(back.timeIntervalSince(context.date) / 60)), 0)
            let text = minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
            HStack(spacing: 8) {
                ClaudeMascot(unit: 1)
                if !Self.hasNotch(model) {
                    Text("Claude back in").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(text).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle()).onTapGesture(perform: open)
        }
    }
    // While a lyric line is sung, the pill shows just that line; art and
    // title come back between lines (intro, instrumental) or without lyrics.
    // Each change slides up: the old line out the top, the new one in below.
    private func musicCompact(height: CGFloat, cue: Cue?) -> some View {
        let line = cue?.text ?? "", key = cue?.key ?? -1
        return HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    Group {
                        if line.isEmpty {
                            HStack(spacing: 8) {
                                ArtworkView(image: player.artwork, size: min(height - 8, 18), corner: 4)
                                if !Self.hasNotch(model) {
                                    Text(player.title ?? "").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                                        .lineLimit(1).truncationMode(.tail)
                                }
                            }
                        } else {
                            Text(line).font(.system(size: 11, weight: .regular)).foregroundStyle(.white)
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(key)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                            removal: .move(edge: .top).combined(with: .opacity)))
                }
                .animation(.easeOut(duration: 0.35), value: key)
                .frame(height: height).clipped()
                WaveBars(playing: model.compactShown && !model.compactExpanded && player.playing, color: .white.opacity(0.85), bars: 4).scaleEffect(0.8)
        }
        // Clear of the curved ears, with room on both sides.
        .padding(.horizontal, 16)
        .contentShape(Rectangle()).onTapGesture(perform: open)
    }
    private var expandedPlayer: some View {
        let visible = model.compactShown && model.compactExpanded
        return VStack(spacing: 6) {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    ArtworkView(image: player.artwork, size: 40, corner: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.title ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(player.artist ?? "").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle()).onTapGesture(perform: open).help("Open player")
                HStack(spacing: 2) {
                    control("backward.fill", size: 13, help: "Previous", action: player.previous)
                    control(player.playing ? "pause.fill" : "play.fill", size: 18, help: player.playing ? "Pause" : "Play", action: player.togglePlayPause)
                    control("forward.fill", size: 13, help: "Next", action: player.next)
                }
            }
            if model.lyricsShown && model.lyricExtra > 0 {
                LyricLineView(visible: visible, lyrics: lyrics, player: player, size: 12).frame(height: Self.lyricHeight)
            } else if model.plainLyricsShown && model.lyricExtra > 0 {
                PlainLyricsView(visible: visible, lyrics: lyrics, player: player).frame(height: QuotaModel.plainLyricRow - 8)
            }
            if player.duration > 0 {
                TimelineView(PlaybackSchedule(interval: 0.5, running: visible && player.playing)) { context in
                    let elapsed = player.elapsed(at: context.date)
                    HStack(spacing: 8) {
                        Text(timeText(elapsed))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: timeLabelWidth(for: player.duration, signed: false), alignment: .leading)
                        SeekBar(progress: elapsed / player.duration) { player.seek(to: $0 * player.duration) }
                        Text("-" + timeText(max(player.duration - elapsed, 0)))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: timeLabelWidth(for: player.duration, signed: true), alignment: .trailing)
                    }.font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
                }
            }
        }.padding(.leading, 14).padding(.trailing, 7)
    }
    private func control(_ symbol: String, size: CGFloat, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 30, height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.white).help(help)
    }
}

// One line of lyrics, in time with the song. When the next line comes, the
// old one slides up and fades while the new one rises from below.
struct LyricLineView: View {
    let visible: Bool
    @ObservedObject var lyrics: Lyrics
    @ObservedObject var player: NowPlaying
    var size: CGFloat
    var body: some View {
        TimelineView(PlaybackSchedule(interval: 0.25, running: visible && player.playing)) { context in
            let index = lyrics.index(at: player.elapsed(at: context.date))
            let text = index.map { lyrics.lines[$0].text } ?? ""
            ZStack {
                Text(text.isEmpty ? "♪" : text)
                    .font(.system(size: size, weight: .regular))
                    .foregroundStyle(.white.opacity(text.isEmpty ? 0.35 : 0.65))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(index ?? -1)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                            removal: .move(edge: .top).combined(with: .opacity)))
            }
            .animation(.easeOut(duration: 0.35), value: index ?? -1)
            .clipped()
        }
    }
}

// Lyrics without timing, in the hover player: the whole text in a short
// window that scrolls with the song's progress, faded at the edges. Not a
// karaoke line, just something to read along.
struct PlainLyricsView: View {
    let visible: Bool
    @ObservedObject var lyrics: Lyrics
    @ObservedObject var player: NowPlaying
    static let lineHeight: CGFloat = 15
    var body: some View {
        GeometryReader { geometry in
            TimelineView(PlaybackSchedule(interval: 0.5, running: visible && player.playing)) { context in
                let total = CGFloat(lyrics.plain.count) * Self.lineHeight
                let progress = player.duration > 0 ? min(max(player.elapsed(at: context.date) / player.duration, 0), 1) : 0
                let offset = max(total - geometry.size.height, 0) * CGFloat(progress)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lyrics.plain.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1).truncationMode(.tail)
                            .frame(height: Self.lineHeight, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .offset(y: -offset)
                .animation(.linear(duration: 0.5), value: offset)
            }
        }
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25),
                                     .init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .help("Lyrics without timing")
    }
}

// Window for the compact tab, sitting over the menu bar at the notch. It is
// sized for the hovered player; its clear parts let clicks through.
final class NowPlayingCompact {
    private let model: QuotaModel
    private let player: NowPlaying
    private let panel: CompactPanel
    private var hideWork: DispatchWorkItem?
    private var hoverWork: DispatchWorkItem?
    private var pausedCollapseWork: DispatchWorkItem?
    private var stateWatch: AnyCancellable?
    private var monitors: [Any] = []
    static let pausedCollapseDelay: TimeInterval = 5
    init(model: QuotaModel, player: NowPlaying, lyrics: Lyrics, open: @escaping () -> Void) {
        self.model = model
        self.player = player
        panel = CompactPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = CompactHostingView(rootView: CompactNowPlayingView(model: model, player: player, lyrics: lyrics, open: { [weak model] in
            model?.compactExpanded = false
            open()
        }))
        host.sizingOptions = []
        panel.contentView = host
        CaptureStealth.shared.track(panel)
        // Mouse moves anywhere: no permission needed for watching the pointer.
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.pointerMoved() }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { handler($0); return $0 }) { monitors.append(local) }
        stateWatch = model.$compactExpanded.removeDuplicates()
            .combineLatest(player.$playing.removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] expanded, playing in
                self?.schedulePausedCollapse(expanded: expanded, playing: playing)
            }
    }
    // Collapse the hover player after a short idle delay when playback is paused,
    // even if the pointer never moves away or stops generating mouseMoved events.
    private func schedulePausedCollapse(expanded: Bool, playing: Bool) {
        pausedCollapseWork?.cancel()
        pausedCollapseWork = nil
        guard expanded, !playing else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pausedCollapseWork = nil
            guard self.model.compactExpanded, !self.player.playing else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.95)) {
                self.model.compactExpanded = false
            }
        }
        pausedCollapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pausedCollapseDelay, execute: work)
    }
    // Screen rects of the black shape when compact and when expanded.
    private var compactRect: NSRect {
        let frame = panel.frame, width = CompactNowPlayingView.currentWidth, height = model.pillHeight + model.shapeTop
        return NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
    }
    private var expandedRect: NSRect {
        let frame = panel.frame, width = CompactNowPlayingView.expandedWidth
        let height = model.shapeTop + CompactNowPlayingView.expandedShape(model)
        return NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
    }
    // Grow almost at once on hover; shrink soon after the pointer leaves
    // the bigger shape (a tiny wait, so a quick wobble doesn't close it).
    private func pointerMoved() {
        guard panel.isVisible, model.compactShown, model.claudeBack == nil else { return }
        let point = NSEvent.mouseLocation
        let inside = (model.compactExpanded ? expandedRect.insetBy(dx: -6, dy: -6) : compactRect).contains(point)
        if inside == model.compactExpanded { hoverWork?.cancel(); hoverWork = nil; return }
        guard hoverWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverWork = nil
            let point = NSEvent.mouseLocation
            let still = (self.model.compactExpanded ? self.expandedRect.insetBy(dx: -6, dy: -6) : self.compactRect).contains(point)
            guard still == inside, self.model.compactShown else { return }
            withAnimation(inside ? .spring(response: 0.34, dampingFraction: 0.76) : .spring(response: 0.24, dampingFraction: 0.95)) {
                self.model.compactExpanded = inside
            }
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.06 : 0.12), execute: work)
    }
    func set(shown: Bool, on screen: NSScreen?) {
        guard shown != model.compactShown || (shown && !panel.isVisible) else { return }
        hideWork?.cancel()
        if shown, let screen {
            let width = max(CompactNowPlayingView.maxPillWidth, CompactNowPlayingView.expandedWidth) + 24
            let height = model.shapeTop + max(model.topInset, 24) + CompactNowPlayingView.expandedHeight + QuotaModel.lyricRow + 24
            panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height), display: false)
            var instant = Transaction(); instant.disablesAnimations = true
            withTransaction(instant) { model.compactShown = false; model.compactExpanded = false }
            panel.orderFrontRegardless()
            DispatchQueue.main.async { [weak self] in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { self?.model.compactShown = true }
            }
        } else if !shown {
            pausedCollapseWork?.cancel()
            pausedCollapseWork = nil
            withAnimation(.spring(response: 0.3, dampingFraction: 1)) { model.compactShown = false; model.compactExpanded = false }
            let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }
}

private final class CompactHostingView: NSHostingView<CompactNowPlayingView> {
    // Controls respond to the first click while another app is active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class CompactPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
