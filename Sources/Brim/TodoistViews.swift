import AppKit
import SwiftUI

// Tasks tab: today's and overdue Todoist tasks. Tick the circle to complete.
enum TasksSection { case today, overdue, new }

struct TasksView: View {
    @ObservedObject var todoist: Todoist
    @State private var section: TasksSection = .today
    @State private var draft = ""
    @State private var adding = false
    @State private var added: String?
    @FocusState private var focused: Bool
    static let maxRows = 6
    var body: some View {
        if !todoist.connected { connect } else { list }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                segment(.today, "Today", count: todayTasks.count)
                segment(.overdue, "Overdue", count: overdueTasks.count, alert: true)
                segment(.new, "New", symbol: "plus")
                Spacer()
                if todoist.loading { ProgressView().controlSize(.mini) }
                iconButton("arrow.triangle.2.circlepath", help: "Refresh tasks") { todoist.refresh() }
                iconButton("arrow.up.right", help: "Open Todoist") { open("https://app.todoist.com/app/today") }
            }
            if let error = todoist.error {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if section == .new { newTask } else { rows(section == .today ? todayTasks : overdueTasks) }
        }.padding(.bottom, 4)
    }

    private var todayTasks: [TodoTask] { let now = Date(); return todoist.tasks.filter { !$0.overdue(now: now) } }
    private var overdueTasks: [TodoTask] { let now = Date(); return todoist.tasks.filter { $0.overdue(now: now) } }

    @ViewBuilder private func rows(_ tasks: [TodoTask]) -> some View {
        if tasks.isEmpty {
            if todoist.updated != nil {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    Text(section == .today ? "All done for today" : "Nothing overdue").foregroundStyle(.secondary)
                }.font(.system(size: 12)).padding(.vertical, 10)
            } else if todoist.error == nil {
                HStack { ProgressView().controlSize(.small); Text("Loading tasks…").font(.system(size: 11)) }.padding(.vertical, 10)
            }
        } else {
            VStack(spacing: 0) {
                ForEach(tasks.prefix(Self.maxRows)) { task in
                    TaskRow(task: task) { withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { todoist.complete(task) } }
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            if tasks.count > Self.maxRows {
                Button(action: { open("https://app.todoist.com/app/today") }) {
                    Text("+\(tasks.count - Self.maxRows) more in Todoist").font(.system(size: 11))
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.leading, 26)
            }
        }
    }

    // One line to add a task. Todoist reads dates and priority from the
    // text, like "Review design tomorrow 10am p1"; no date means today.
    private var newTask: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("e.g. Review design tomorrow 10am p1", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 12)).focused($focused)
                    .onSubmit(save).disabled(adding)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                pill(adding ? "Adding…" : "Add", filled: true, action: save)
                    .disabled(adding || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(added.map { "Added “\($0)”" } ?? "No date means today. Press Return to add.")
                .font(.system(size: 10)).foregroundStyle(added == nil ? Color.secondary : Color.green)
                .lineLimit(1)
        }.padding(.vertical, 4)
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
    private func save() {
        let text = draft
        guard !adding, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        adding = true
        todoist.add(text) { ok in
            adding = false
            if ok { draft = ""; added = text; focused = true }
        }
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
        }.frame(maxWidth: .infinity).padding(.vertical, 8)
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
