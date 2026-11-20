import AppKit
import SwiftUI

// Dynamic Island style alert: when a task or reminder is due, the black
// notch grows into a wide card on its own (no panel needed), shows the
// task with Done and dismiss, then shrinks back into the notch.
final class AlertIslandModel: ObservableObject {
    @Published var task: TodoTask?
    @Published var open = false
}

struct AlertIslandView: View {
    @ObservedObject var island: AlertIslandModel
    @ObservedObject var model: QuotaModel
    var done: () -> Void
    var dismiss: () -> Void
    var show: () -> Void
    static let width: CGFloat = 380, height: CGFloat = 64
    var body: some View {
        let open = island.open
        let top = max(model.topInset, 24)
        ZStack(alignment: .top) {
            NotchPanelShape(ear: open ? 10 : 6, radius: open ? 22 : 10).fill(Color.black)
                .frame(width: open ? Self.width : model.notchWidth + 12, height: open ? top + Self.height : top)
            if let task = island.task {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.yellow.opacity(0.18))
                        Image(systemName: "bell.fill").font(.system(size: 15)).foregroundStyle(Color.yellow)
                            .symbolEffect(.bounce, options: .repeat(2), value: open)
                    }.frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.content).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(subtitle(task)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    .contentShape(Rectangle()).onTapGesture(perform: show)
                    Spacer(minLength: 8)
                    Button(action: done) {
                        Text("Done").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 12).frame(height: 26)
                            .foregroundStyle(.black).background(Color.white.opacity(0.92), in: Capsule())
                    }.buttonStyle(.plain)
                    Button(action: dismiss) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 26)
                            .foregroundStyle(.white.opacity(0.8)).background(Color.white.opacity(0.1), in: Circle())
                    }.buttonStyle(.plain).help("Dismiss")
                }
                .padding(.horizontal, 22)
                .frame(width: Self.width, height: Self.height)
                .padding(.top, top - 4)
                .opacity(open ? 1 : 0)
                .scaleEffect(open ? 1 : 0.9, anchor: .top)
                .animation(open ? .easeOut(duration: 0.2).delay(0.1) : .easeIn(duration: 0.1), value: open)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
    private func subtitle(_ task: TodoTask) -> String {
        let source = task.source == .reminders ? "Reminder" : "Todoist"
        guard let due = task.due, task.hasTime else { return source }
        return "\(source) · \(due.formatted(date: .omitted, time: .shortened))"
    }
}

final class AlertIsland {
    let island = AlertIslandModel()
    private let panel: IslandPanel
    private var hideWork: DispatchWorkItem?
    var onDone: (TodoTask) -> Void = { _ in }
    var onShow: () -> Void = {}
    var isShowing: Bool { island.task != nil }

    init(model: QuotaModel) {
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = IslandHostingView(rootView: AlertIslandView(island: island, model: model, done: { [weak self] in
            guard let self, let task = self.island.task else { return }
            self.onDone(task)
            self.close()
        }, dismiss: { [weak self] in self?.close() }, show: { [weak self] in
            self?.close()
            self?.onShow()
        }))
        host.sizingOptions = []
        panel.contentView = host
    }

    // Grows out of the notch, stays 12 seconds (longer while the pointer
    // is on it), then shrinks back.
    func show(_ task: TodoTask, on screen: NSScreen, topInset: CGFloat) {
        hideWork?.cancel()
        let width = AlertIslandView.width + 24, height = max(topInset, 24) + AlertIslandView.height + 16
        panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height), display: false)
        var instant = Transaction(); instant.disablesAnimations = true
        withTransaction(instant) { island.task = task; island.open = false }
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { self?.island.open = true }
        }
        scheduleClose(after: 12)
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
        guard island.task != nil else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 1)) { island.open = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.island.open else { return }
            self.island.task = nil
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
