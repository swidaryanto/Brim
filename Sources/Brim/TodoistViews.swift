import AppKit
import SwiftUI

// Tasks tab: today's and overdue tasks from Todoist and the Reminders app,
// mixed in one list. Tick the circle to complete.
enum TasksSection { case today, overdue, new }

struct TasksView: View {
    @ObservedObject var todoist: Todoist
    @ObservedObject var reminders: Reminders
    @State private var section: TasksSection = .today
    @State private var showConnect = false
    @State private var addToReminders = false
    @State private var draft = ""
    @State private var adding = false
    @State private var added: String?
    @FocusState private var focused: Bool
    static let maxRows = 6
    var body: some View {
        if showConnect || (!todoist.connected && reminders.access != .granted) { connect } else { list }
    }
    private var allTasks: [TodoTask] { TodoTask.sorted(todoist.tasks + reminders.tasks) }
    private var loaded: Bool { todoist.updated != nil || reminders.access == .granted }
    private func complete(_ task: TodoTask) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
            if task.source == .reminders { reminders.complete(task) } else { todoist.complete(task) }
        }
    }
    private func openApp() {
        if todoist.connected { open("https://app.todoist.com/app/today") }
        else { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Reminders.app")) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                segment(.today, "Today", count: todayTasks.count)
                segment(.overdue, "Overdue", count: overdueTasks.count, alert: true)
                segment(.new, "New", symbol: "plus")
                Spacer()
                if todoist.loading { ProgressView().controlSize(.mini) }
                iconButton("arrow.triangle.2.circlepath", help: "Refresh tasks") { todoist.refresh(); reminders.refresh() }
                iconButton("arrow.up.right", help: todoist.connected ? "Open Todoist" : "Open Reminders", action: openApp)
            }
            if let error = todoist.error ?? reminders.error {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if section == .new { newTask } else { rows(section == .today ? todayTasks : overdueTasks) }
            // Add the other source when only one is set up.
            if section != .new && (!todoist.connected || reminders.access != .granted) {
                HStack(spacing: 12) {
                    if !todoist.connected { link("Connect Todoist") { showConnect = true } }
                    if reminders.access != .granted && Reminders.canAsk { link("Show Reminders", action: reminders.requestAccess) }
                }.padding(.leading, 26).padding(.top, 2)
            }
        }.padding(.bottom, 4)
    }
    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) { Image(systemName: "plus.circle").font(.system(size: 10)); Text(title).font(.system(size: 11)) }
        }.buttonStyle(.plain).foregroundStyle(.secondary)
    }

    private var todayTasks: [TodoTask] { let now = Date(); return allTasks.filter { !$0.overdue(now: now) } }
    private var overdueTasks: [TodoTask] { let now = Date(); return allTasks.filter { $0.overdue(now: now) } }

    @ViewBuilder private func rows(_ tasks: [TodoTask]) -> some View {
        if tasks.isEmpty {
            if loaded {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    Text(section == .today ? "All done for today" : "Nothing overdue").foregroundStyle(.secondary)
                }.font(.system(size: 12)).padding(.vertical, 10)
            } else if todoist.error == nil && reminders.error == nil {
                HStack { ProgressView().controlSize(.small); Text("Loading tasks…").font(.system(size: 11)) }.padding(.vertical, 10)
            }
        } else {
            VStack(spacing: 0) {
                ForEach(tasks.prefix(Self.maxRows)) { task in
                    TaskRow(task: task) { complete(task) }
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            if tasks.count > Self.maxRows {
                Button(action: openApp) {
                    Text("+\(tasks.count - Self.maxRows) more").font(.system(size: 11))
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.leading, 26)
            }
        }
    }

    // One line to add a task. Todoist reads dates and priority from the
    // text, like "Review design tomorrow 10am p1"; no date means today.
    // With both set up, a small switch picks where the task goes.
    private var toReminders: Bool { !todoist.connected || (addToReminders && reminders.access == .granted) }
    private var newTask: some View {
        VStack(alignment: .leading, spacing: 6) {
            if todoist.connected && reminders.access == .granted {
                HStack(spacing: 4) {
                    Text("Add to").font(.system(size: 10)).foregroundStyle(.secondary)
                    target("Todoist", selected: !addToReminders) { addToReminders = false }
                    target("Reminders", selected: addToReminders) { addToReminders = true }
                }
            }
            HStack(spacing: 8) {
                TextField(toReminders ? "e.g. Call the bank 14.30" : "e.g. Review design tomorrow 10am p1", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 12)).focused($focused)
                    .onSubmit(save).disabled(adding)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                pill(adding ? "Adding…" : "Add", filled: true, action: save)
                    .disabled(adding || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(added.map { "Added “\($0)”" } ?? (toReminders ? "Add a time like 14.30 or tomorrow 10am for an alert." : "No date means today. Press Return to add."))
                .font(.system(size: 10)).foregroundStyle(added == nil ? Color.secondary : Color.green)
                .lineLimit(1)
        }.padding(.vertical, 4)
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
    private func save() {
        let text = draft
        guard !adding, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        adding = true
        let finish: (Bool) -> Void = { ok in
            adding = false
            if ok { draft = ""; added = text; focused = true }
        }
        if toReminders { reminders.add(text, done: finish) } else { todoist.add(text, done: finish) }
    }
    private func target(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 10, weight: .medium)).padding(.horizontal, 7).frame(height: 18)
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.8))
                .background(selected ? Color.white.opacity(0.85) : Color.white.opacity(0.06), in: Capsule())
        }.buttonStyle(.plain)
    }

    private func segment(_ value: TasksSection, _ title: String, count: Int = 0, symbol: String? = nil, alert: Bool = false) -> some View {
        let selected = section == value
        return Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { section = value; added = nil } }) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
                Text(title).font(.system(size: 11, weight: .medium))
                if count > 0 {
                    Text("\(count)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(alert && !selected ? Color.red.opacity(0.95) : (selected ? Color.black.opacity(0.55) : Color.secondary))
                }
            }.padding(.horizontal, 9).frame(height: 22)
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.85))
                .background(selected ? Color.white.opacity(0.92) : Color.white.opacity(0.06), in: Capsule())
        }.buttonStyle(.plain)
    }

    // No token yet: copy it in Todoist, then paste it here with one click
    // (typing and ⌘V are unreliable in a menu bar panel).
    private var connect: some View {
        VStack(spacing: 8) {
            Image(systemName: "checklist").font(.system(size: 20)).foregroundStyle(.secondary)
            Text("Connect Todoist").font(.system(size: 13, weight: .semibold))
            Text("In Todoist, open Settings → Integrations → Developer and click Copy API token. Then click Paste token.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                pill("Open Todoist settings", filled: false) { open("https://app.todoist.com/app/settings/integrations/developer") }
                pill(todoist.loading ? "Checking…" : "Paste token", filled: true) {
                    todoist.connect(with: NSPasteboard.general.string(forType: .string) ?? "")
                }.disabled(todoist.loading)
            }.padding(.top, 2)
            if let error = todoist.error {
                Text(error).font(.system(size: 11)).foregroundStyle(.orange).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("The token stays in your Mac's Keychain.").font(.system(size: 10)).foregroundStyle(.tertiary)
            if showConnect {
                link("Back to tasks") { showConnect = false }
            } else if Reminders.canAsk {
                Button(action: reminders.requestAccess) {
                    Text("Or use the Reminders app instead").font(.system(size: 11)).underline()
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 2)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 8)
            .onChange(of: todoist.connected) { _, connected in if connected { showConnect = false } }
    }

    private func pill(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium)).padding(.horizontal, 12).frame(height: 24)
                .foregroundStyle(filled ? Color.black : Color.white)
                .background(filled ? Color.white.opacity(0.92) : Color.white.opacity(0.1), in: Capsule())
        }.buttonStyle(.plain)
    }
    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11)).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(help)
    }
    private func open(_ url: String) { NSWorkspace.shared.open(URL(string: url)!) }
}

struct TaskRow: View {
    let task: TodoTask
    let complete: () -> Void
    @State private var ticked = false
    var body: some View {
        HStack(spacing: 10) {
            Button(action: {
                ticked = true
                // Let the tick show for a moment before the row goes.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: complete)
            }) {
                ZStack {
                    Circle().strokeBorder(color, lineWidth: 1.5)
                    if ticked {
                        Circle().fill(color)
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.black)
                    }
                }.frame(width: 16, height: 16).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(ticked).help("Complete")
            Text(task.content).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                .strikethrough(ticked).foregroundStyle(ticked ? .secondary : .primary)
            if task.source == .reminders {
                Image(systemName: "bell").font(.system(size: 9)).foregroundStyle(.tertiary).help("From Reminders")
            }
            Spacer(minLength: 8)
            if let label = dueLabel {
                Text(label).font(.system(size: 10)).monospacedDigit()
                    .foregroundStyle(task.overdue() ? Color.red.opacity(0.9) : .secondary)
            }
        }.frame(height: 26)
    }
    // Todoist's own colours: p1 red, p2 orange, p3 blue.
    private var color: Color {
        switch task.priority {
        case 4: return Color(red: 0.86, green: 0.30, blue: 0.24)
        case 3: return Color(red: 0.98, green: 0.62, blue: 0.16)
        case 2: return Color(red: 0.32, green: 0.53, blue: 0.96)
        default: return .white.opacity(0.45)
        }
    }
    private var dueLabel: String? {
        guard let due = task.due else { return nil }
        let calendar = Calendar.current
        let time = task.hasTime ? due.formatted(date: .omitted, time: .shortened) : nil
        if calendar.isDateInToday(due) { return time ?? (task.overdue() ? "Overdue" : nil) }
        if calendar.isDateInYesterday(due) { return "Yesterday" + (time.map { " " + $0 } ?? "") }
        return due.formatted(.dateTime.day().month(.abbreviated))
    }
}
