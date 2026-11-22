import AppKit
import SwiftUI

// Dynamic Island style alert: the black notch grows into a wide card on
// its own (no panel needed), shows the moment, then shrinks back. Used for
// due tasks and reminders (with Done) and for short system moments like
// charging, low battery or Claude being back.
struct IslandMoment: Equatable {
    var symbol: String
    var tint: Color
    var title: String
    var subtitle: String
    var task: TodoTask? = nil      // shows Done when set
    var joinURL: URL? = nil        // shows Join when set
    var meetingKey: String? = nil
    var meetingPhase: MeetingPhase? = nil
    var seconds: TimeInterval = 4
    var sound: String? = nil
}

final class AlertIslandModel: ObservableObject {
    @Published var moment: IslandMoment?
    @Published var open = false
}

struct AlertIslandView: View {
    @ObservedObject var island: AlertIslandModel
    @ObservedObject var model: QuotaModel
    var done: () -> Void
    var join: () -> Void
    var dismiss: () -> Void
    var show: () -> Void
    static let width: CGFloat = 380, height: CGFloat = 64
    var body: some View {
        let open = island.open
        ZStack(alignment: .top) {
            BrimShape(model: model, width: open ? Self.width : model.restWidth,
                      height: open ? model.headroom + Self.height : model.pillHeight, card: open)
            if let moment = island.moment {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(moment.tint.opacity(0.18))
                        Image(systemName: moment.symbol).font(.system(size: 15)).foregroundStyle(moment.tint)
                            .symbolEffect(.bounce, options: .repeat(2), value: open)
                    }.frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(moment.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(moment.subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    .contentShape(Rectangle()).onTapGesture(perform: show)
                    Spacer(minLength: 8)
                    if moment.task != nil {
                        Button(action: done) {
                            Text("Done").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 12).frame(height: 26)
                                .foregroundStyle(.black).background(Color.white.opacity(0.92), in: Capsule())
                        }.buttonStyle(.plain)
                    } else if moment.joinURL != nil {
                        Button(action: join) {
                            Text("Join").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 12).frame(height: 26)
                                .foregroundStyle(.black).background(Color.white.opacity(0.92), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                    Button(action: dismiss) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 26)
                            .foregroundStyle(.white.opacity(0.8)).background(Color.white.opacity(0.1), in: Circle())
                    }.buttonStyle(.plain).help("Dismiss")
                }
                .padding(.horizontal, 22)
                .frame(width: Self.width, height: Self.height)
                .padding(.top, model.shapeTop + model.headroom)
                .opacity(open ? 1 : 0)
                .scaleEffect(open ? 1 : 0.9, anchor: .top)
                .animation(open ? .easeOut(duration: 0.2).delay(0.1) : .easeIn(duration: 0.1), value: open)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

extension IslandMoment {
    static func due(_ task: TodoTask) -> IslandMoment {
        let source = task.source == .reminders ? "Reminder" : "Todoist"
        let subtitle = task.due.flatMap { task.hasTime ? "\(source) · \($0.formatted(date: .omitted, time: .shortened))" : nil } ?? source
        return IslandMoment(symbol: "bell.fill", tint: .yellow, title: task.content, subtitle: subtitle, task: task, seconds: 12, sound: "Glass")
    }
}

final class AlertIsland {
    let island = AlertIslandModel()
    private let panel: IslandPanel
    private var hideWork: DispatchWorkItem?
    var onDone: (TodoTask) -> Void = { _ in }
    var onJoin: (IslandMoment) -> Void = { _ in }
    var isShowing: Bool { island.moment != nil }
    var onTap: (IslandMoment) -> Void = { _ in }

    init(model: QuotaModel) {
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = IslandHostingView(rootView: AlertIslandView(island: island, model: model, done: { [weak self] in
            guard let self, let task = self.island.moment?.task else { return }
            self.onDone(task)
            self.close()
        }, join: { [weak self] in
            guard let self, let moment = self.island.moment else { return }
            self.onJoin(moment)
            self.close()
        }, dismiss: { [weak self] in self?.close() }, show: { [weak self] in
            guard let self, let moment = self.island.moment else { return }
            self.close()
            self.onTap(moment)
        }))
        host.sizingOptions = []
        panel.contentView = host
        CaptureStealth.shared.track(panel)
    }

    // Grows out of the notch, stays a few seconds (longer while the pointer
    // is on it), then shrinks back.
    func show(_ moment: IslandMoment, on screen: NSScreen, topInset: CGFloat) {
        if let sound = moment.sound { NSSound(named: sound)?.play() }
        hideWork?.cancel()
        let width = AlertIslandView.width + 24, height = max(topInset, 24) + AlertIslandView.height + 24
        panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height), display: false)
        var instant = Transaction(); instant.disablesAnimations = true
        withTransaction(instant) { island.moment = moment; island.open = false }
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { self?.island.open = true }
        }
        scheduleClose(after: moment.seconds)
    }
    private func scheduleClose(after seconds: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.panel.frame.contains(NSEvent.mouseLocation) { self.scheduleClose(after: 3) } else { self.close() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    func close() {
        hideWork?.cancel()
        guard island.moment != nil else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 1)) { island.open = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.island.open else { return }
            self.island.moment = nil
            self.panel.orderOut(nil)
            self.onClosed()
        }
    }
    var onClosed: () -> Void = {}
}

private final class IslandHostingView: NSHostingView<AlertIslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class IslandPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
