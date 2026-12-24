import AppKit
import EventKit

// Today's and overdue reminders from the Reminders app (iCloud reminders set
// on the iPhone show up too). macOS asks once for access; everything stays
// on this Mac.
// Small local log for tasks and alerts (counts and times only, no titles):
// ~/Library/Logs/Brim/tasks.log
func taskLog(_ message: String) {
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Brim")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("tasks.log")
    let line = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: false))) \(message)\n"
    if let handle = try? FileHandle(forWritingTo: file) {
        handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
    } else { try? Data(line.utf8).write(to: file) }
}

// Reads a time or date out of what was typed: "Call bank 14.30",
// "Gym 1930", "Standup tomorrow 10am". Returns the title without it and
// the due date. "tomorrow", "besok" and "lusa" move the day even when no
// clock time is typed; with no time there is still no alert.
// A clock time needs a separator ("14.30", "9:05", "jam 8.30") or exactly
// four digits ("1930"). A bare number such as "100" or "PR 123" stays in
// the title instead of becoming 1:00 or 1:23. Trailing sentence punctuation
// after the time is ignored, so "Call bank 14.30." still sets 14:30.
// "at", "jam" and "pukul" before the time are dropped with it, so
// "Call pukul 14.30" keeps the title "Call". An hour with no minutes
// counts only after those words and only at the end: "jam 8" is 08:00,
// while "Look at 9 issues" stays a title.
// "9:30 pm", "9:30pm" and "2pm" are 12-hour times: 9:30 pm is 21:30, and
// 12:00 am is midnight. A 24-hour time keeps its hour if am or pm follows.
func parseReminderInput(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> (title: String, due: DateComponents) {
    var title = text
    var due = calendar.dateComponents([.year, .month, .day], from: now)
    let ns = text as NSString
    let pattern = #"(?:^|\s)(?:at\s+|jam\s+|pukul\s+)?(?:(?:([01]?\d|2[0-3])[.:]([0-5]\d)|([01]\d|2[0-3])([0-5]\d))(?:\s*([ap])\.?m\.?)?|([1-9]|1[0-2])\s*([ap])\.?m\.?)[.,;:!?]*?(?=\s|$)"#
    if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
       let match = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).last {
        var hour: Int
        var minute: Int
        var meridiem: String?
        if match.range(at: 6).location != NSNotFound {
            hour = Int(ns.substring(with: match.range(at: 6))) ?? 0
            minute = 0
            meridiem = ns.substring(with: match.range(at: 7)).lowercased()
        } else {
            let hourRange = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 3)
            let minuteRange = match.range(at: 2).location != NSNotFound ? match.range(at: 2) : match.range(at: 4)
            hour = Int(ns.substring(with: hourRange)) ?? 0
            minute = Int(ns.substring(with: minuteRange)) ?? 0
            if match.range(at: 5).location != NSNotFound {
                meridiem = ns.substring(with: match.range(at: 5)).lowercased()
            }
        }
        if let meridiem, hour <= 12 {
            if hour == 12 { hour = meridiem == "a" ? 0 : 12 }
            else if meridiem == "p" { hour += 12 }
        }
        due.hour = hour
        due.minute = minute
        title = ns.replacingCharacters(in: match.range, with: " ")
    } else if let hourRegex = try? NSRegularExpression(pattern: #"(?:^|\s)(?:at|jam|pukul)\s+([01]?\d|2[0-3])[.,;:!?]*$"#, options: [.caseInsensitive]),
              let match = hourRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
        due.hour = Int(ns.substring(with: match.range(at: 1))) ?? 0
        due.minute = 0
        title = ns.replacingCharacters(in: match.range, with: " ")
    } else {
        // "tomorrow 10am", "2pm", "next monday at 9". NSDataDetector is Apple-only.
        #if canImport(Darwin)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let match = detector.matches(in: text, range: NSRange(location: 0, length: ns.length)).last, let date = match.date {
            due = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            title = ns.replacingCharacters(in: match.range, with: " ")
        }
        #endif
    }
    // Date words used to apply only when a clock time was also present, so
    // "Standup besok" stayed on today and kept "besok" in the title.
    if title.range(of: #"\blusa\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
       let later = calendar.date(byAdding: .day, value: 2, to: now) {
        let day = calendar.dateComponents([.year, .month, .day], from: later)
        due.year = day.year; due.month = day.month; due.day = day.day
        title = title.replacingOccurrences(of: #"\blusa\b"#, with: " ", options: [.regularExpression, .caseInsensitive])
    } else if title.range(of: #"\b(tomorrow|besok)\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
       let next = calendar.date(byAdding: .day, value: 1, to: now) {
        let day = calendar.dateComponents([.year, .month, .day], from: next)
        due.year = day.year; due.month = day.month; due.day = day.day
        title = title.replacingOccurrences(of: #"\b(tomorrow|besok)\b"#, with: " ", options: [.regularExpression, .caseInsensitive])
    }
    title = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    return (title.isEmpty ? text : title, due)
}

final class Reminders: ObservableObject {
    @Published private(set) var tasks: [TodoTask] = []
    @Published private(set) var access: Access = .unknown
    @Published private(set) var error: String?
    enum Access { case unknown, granted, denied }

    private let store = EKEventStore()
    private var observer: Any?
    private var timer: Timer?
    private var items: [String: EKReminder] = [:]

    // Only an installed .app can show the permission prompt.
    static var canAsk: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func start() {
        taskLog("reminders status=\(EKEventStore.authorizationStatus(for: .reminder).rawValue)")
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .authorized: grant()
        case .denied, .restricted, .writeOnly: access = .denied
        default: access = .unknown
        }
    }

    func requestAccess() {
        guard Self.canAsk else { return }
        if access == .denied { openPrivacySettings(); return }
        store.requestFullAccessToReminders { [weak self] granted, error in
            taskLog("reminders request granted=\(granted) error=\(error.map { String(describing: $0) } ?? "none")")
            DispatchQueue.main.async {
                if granted { self?.grant() } else { self?.access = .denied }
            }
        }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
    }

    private func grant() {
        access = .granted
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in self?.refresh() }
            // Local and cheap, so check often: reminders added on the iPhone show up soon.
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        guard access == .granted else { return }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] found in
            let found = found ?? []
            DispatchQueue.main.async {
                guard let self else { return }
                self.items = Dictionary(found.map { ($0.calendarItemIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
                self.tasks = found.compactMap(Self.task)
                self.error = nil
                let timed = self.tasks.filter { $0.hasTime }.compactMap(\.due).filter { $0 > Date() }.sorted()
                taskLog("reminders fetched=\(found.count) shown=\(self.tasks.count) next=\(timed.first.map { $0.formatted(date: .omitted, time: .shortened) } ?? "none")")
            }
        }
    }

    private static func task(_ reminder: EKReminder) -> TodoTask? {
        guard let parts = reminder.dueDateComponents, let due = Calendar.current.date(from: parts) else { return nil }
        // Reminders priority: 1 high ... 9 low, 0 none. Map to Todoist's 4 urgent ... 1 normal.
        let priority: Int
        switch reminder.priority {
        case 1...4: priority = 4
        case 5: priority = 3
        case 6...9: priority = 2
        default: priority = 1
        }
        return TodoTask(id: reminder.calendarItemIdentifier, content: reminder.title ?? "Reminder", priority: priority,
                        due: due, hasTime: parts.hour != nil, recurring: reminder.hasRecurrenceRules, source: .reminders)
    }

    func complete(_ task: TodoTask) {
        guard let item = items[task.id] else { return }
        tasks.removeAll { $0.id == task.id }
        item.isCompleted = true
        do { try store.save(item, commit: true) } catch {
            self.error = "Could not complete “\(task.content)”."
            refresh()
        }
    }

    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> (title: String, due: DateComponents) {
        parseReminderInput(text, now: now, calendar: calendar)
    }

    // New reminder in the default list, due today unless a date is given.
    func add(_ text: String, done: (Bool) -> Void) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard access == .granted, !text.isEmpty, let list = store.defaultCalendarForNewReminders() else { done(false); return }
        let parsed = Self.parse(text)
        let item = EKReminder(eventStore: store)
        item.title = parsed.title
        item.calendar = list
        item.dueDateComponents = parsed.due
        // With a time, Reminders also notifies on the iPhone.
        if parsed.due.hour != nil, let date = Calendar.current.date(from: parsed.due) { item.addAlarm(EKAlarm(absoluteDate: date)) }
        taskLog("reminders add hasTime=\(parsed.due.hour != nil)")
        do { try store.save(item, commit: true); done(true); refresh() } catch {
            self.error = "Could not add the reminder."
            done(false)
        }
    }
}
