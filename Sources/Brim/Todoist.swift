import AppKit
import Foundation

// One task due today or overdue, from Todoist or the Reminders app.
struct TodoTask: Identifiable, Equatable {
    enum Source { case todoist, reminders }
    let id: String
    let content: String
    let priority: Int        // 1 normal ... 4 urgent (Todoist's "p1")
    let due: Date?
    let hasTime: Bool
    let recurring: Bool
    var source: Source = .todoist

    func overdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let due else { return false }
        return hasTime ? due < now : due < calendar.startOfDay(for: now)
    }

    // Todoist due dates are "2026-11-20" (all day), "2026-11-20T10:00:00"
    // (local time) or "2026-11-20T03:00:00.000000Z" (UTC).
    static func parseDue(_ raw: String?) -> (Date, Bool)? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.count == 10 {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd"
            return format.date(from: raw).map { ($0, false) }
        }
        let utc = raw.hasSuffix("Z")
        let trimmed = String((utc ? raw.dropLast() : Substring(raw)).prefix(19))
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        if utc { format.timeZone = TimeZone(identifier: "UTC") }
        return format.date(from: trimmed).map { ($0, true) }
    }

    static func parse(_ json: [String: Any]) -> TodoTask? {
        guard let id = json["id"] as? String, let content = json["content"] as? String else { return nil }
        let due = json["due"] as? [String: Any]
        let parsed = parseDue(due?["date"] as? String)
        return TodoTask(id: id, content: content, priority: json["priority"] as? Int ?? 1,
                        due: parsed?.0, hasTime: parsed?.1 ?? false, recurring: due?["is_recurring"] as? Bool ?? false)
    }

    // Overdue first, then by time, then the more urgent ones.
    static func sorted(_ tasks: [TodoTask], now: Date = Date(), calendar: Calendar = .current) -> [TodoTask] {
        tasks.sorted { a, b in
            let ao = a.overdue(now: now, calendar: calendar), bo = b.overdue(now: now, calendar: calendar)
            if ao != bo { return ao }
            let ad = a.due ?? .distantFuture, bd = b.due ?? .distantFuture
            if ad != bd { return ad < bd }
            return a.priority > b.priority
        }
    }
}

// Today and overdue tasks from Todoist. The personal API token is kept in
// the login Keychain (through /usr/bin/security, like the Grok Bot login),
// is only sent to api.todoist.com, and is never logged.
final class Todoist: ObservableObject {
    @Published private(set) var tasks: [TodoTask] = []
    @Published private(set) var connected = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var updated: Date?

    private static let service = "brim-todoist", account = "Brim"
    private static let base = "https://api.todoist.com/api/v1"
    private var token: String?
    private var timer: Timer?

    var overdueCount: Int { let now = Date(); return tasks.filter { $0.overdue(now: now) }.count }

    func start() {
        Task { @MainActor in
            token = await Task.detached { Self.readToken() }.value
            connected = token != nil
            refresh()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.refresh() }
    }

    // Saves the token copied from Todoist → Settings → Integrations → Developer.
    func connect(with raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 20, value.count <= 100, value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            error = "That doesn't look like a Todoist API token. Copy it again, then click Paste token."
            return
        }
        loading = true
        error = nil
        Task { @MainActor in
            // Check it works before keeping it.
            switch await Self.fetch(token: value) {
            case .success(let tasks):
                guard await Task.detached(operation: { Self.saveToken(value) }).value else {
                    loading = false
                    error = "Could not save the token in the Keychain."
                    return
                }
                token = value
                connected = true
                apply(tasks)
            case .failure(let failure):
                loading = false
                error = failure.localizedDescription
            }
        }
    }

    func disconnect() {
        token = nil
        connected = false
        tasks = []
        error = nil
        updated = nil
        Task.detached { Self.deleteToken() }
    }

    func refresh(ifOlderThan age: TimeInterval = 0) {
        guard let token, !loading else { return }
        if let updated, Date().timeIntervalSince(updated) < age { return }
        loading = true
        Task { @MainActor in
            switch await Self.fetch(token: token) {
            case .success(let tasks): apply(tasks)
            case .failure(let failure):
                loading = false
                error = failure.localizedDescription
            }
        }
    }

    // Adds a task with Todoist's Quick Add, so "Review design tomorrow 10am
    // p1 #Work" works. Without a date it goes on today. Calls done(true) on success.
    func add(_ text: String, done: @escaping (Bool) -> Void) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let token, !text.isEmpty else { done(false); return }
        Task { @MainActor in
            var request = URLRequest(url: URL(string: "\(Self.base)/tasks/quick")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text])
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = json["id"] as? String else {
                error = "Could not add the task. Try again."
                done(false)
                return
            }
            if json["due"] == nil || json["due"] is NSNull {
                var update = URLRequest(url: URL(string: "\(Self.base)/tasks/\(id)")!)
                update.httpMethod = "POST"
                update.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                update.setValue("application/json", forHTTPHeaderField: "Content-Type")
                update.httpBody = try? JSONSerialization.data(withJSONObject: ["due_string": "today"])
                _ = try? await URLSession.shared.data(for: update)
            }
            error = nil
            done(true)
            refresh()
        }
    }

    // Ticks a task off right away; puts it back if Todoist says no.
    func complete(_ task: TodoTask) {
        guard let token, let index = tasks.firstIndex(of: task) else { return }
        tasks.remove(at: index)
        Task { @MainActor in
            var request = URLRequest(url: URL(string: "\(Self.base)/tasks/\(task.id)/close")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let status = (try? await URLSession.shared.data(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
            if status.map({ (200..<300).contains($0) }) == true {
                // A repeating task moves to its next date, which may still be today.
                if task.recurring { refresh() }
            } else {
                tasks = TodoTask.sorted(tasks + [task])
                error = "Could not complete “\(task.content)”. Try again."
            }
        }
    }

    private func apply(_ tasks: [TodoTask]) {
        self.tasks = TodoTask.sorted(tasks)
        loading = false
        error = nil
        updated = Date()
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func fetch(token: String) async -> Result<[TodoTask], Error> {
        var tasks: [TodoTask] = []
        var cursor: String?
        repeat {
            var parts = URLComponents(string: "\(base)/tasks/filter")!
            parts.queryItems = [URLQueryItem(name: "query", value: "today | overdue"), URLQueryItem(name: "limit", value: "200")]
            if let cursor { parts.queryItems?.append(URLQueryItem(name: "cursor", value: cursor)) }
            var request = URLRequest(url: parts.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 20
            guard let (data, response) = try? await URLSession.shared.data(for: request) else {
                return .failure(Failure(message: "Can't reach Todoist. Check your connection."))
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 || status == 403 { return .failure(Failure(message: "Todoist didn't accept the token. Copy it again from Todoist settings.")) }
            guard status == 200, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]] else {
                return .failure(Failure(message: "Todoist sent an unexpected reply (\(status))."))
            }
            tasks += results.compactMap(TodoTask.parse)
            cursor = json["next_cursor"] as? String
        } while cursor != nil && tasks.count < 1000
        return .success(tasks)
    }

    // Keychain access goes through /usr/bin/security so rebuilding Brim
    // (which changes its signature) doesn't trigger Keychain prompts.
    private static func security(_ arguments: [String], input: String? = nil) -> (ok: Bool, output: String) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let stdin = Pipe()
        process.standardInput = stdin
        guard (try? process.run()) != nil else { return (false, "") }
        do {
            if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        } catch {
            try? stdin.fileHandleForWriting.close()
            process.waitUntilExit()
            return (false, "")
        }
        try? stdin.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(data: data, encoding: .utf8) ?? "")
    }
    private static func readToken() -> String? {
        let result = security(["find-generic-password", "-s", service, "-a", account, "-w"])
        let token = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.ok && !token.isEmpty ? token : nil
    }
    // The token goes in on stdin (interactive mode), so it never shows in
    // the process list. It is letters and digits only, so no quoting issues.
    private static func saveToken(_ token: String) -> Bool {
        _ = security(["-i"], input: "add-generic-password -U -s \(service) -a \(account) -l \"Brim Todoist token\" -w \(token)\n")
        return readToken() == token
    }
    private static func deleteToken() {
        _ = security(["delete-generic-password", "-s", service, "-a", account])
    }
}
