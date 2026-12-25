import Foundation

// Local Claude Code statistics from ~/.claude/projects/**/*.jsonl.
// Only assistant lines are read, and only their model, project folder (cwd),
// time and token counts; message text is never kept.

struct DailyActivity: Identifiable {
    let date: String
    let value: Double
    var reported = true
    var id: String { date }
}
struct ShareRow: Identifiable {
    let name: String
    let tokens: Double
    var id: String { name }
}
struct UsageStats {
    var days: [DailyActivity] = []      // last 28 local days, oldest first
    var today: Double = 0
    var week: Double = 0
    var streak = 0                      // consecutive active days up to today
    var models: [ShareRow] = []         // last 7 days, largest first
    var projects: [ShareRow] = []       // last 7 days, largest first
    var isEmpty: Bool { days.allSatisfy { $0.value == 0 } }
}
struct InsightsResult {
    var stats: UsageStats?
}

// One deduplicated assistant response.
struct LogEntry {
    let time: Date
    let model: String
    let project: String
    let tokens: Double
}

// "claude-opus-5-5" -> "Opus 5.5", "claude-sonnet-4-5-20250929" -> "Sonnet 4.5".
// Older ids put the version first: "claude-3-5-sonnet-20241022" -> "Sonnet 3.5".
func modelDisplayName(_ raw: String) -> String {
    var parts = raw.split(separator: "-").map(String.init)
    if parts.first?.lowercased() == "claude" { parts.removeFirst() }
    if let last = parts.last, last.count == 8, Int(last) != nil { parts.removeLast() }
    guard !parts.isEmpty else { return raw }
    func label(_ family: String, version: String) -> String {
        family.capitalized + (version.isEmpty ? "" : " " + version)
    }
    // The family is the word (opus, sonnet, haiku), wherever it sits.
    if let familyIndex = parts.firstIndex(where: { Int($0) == nil && $0.allSatisfy(\.isLetter) }) {
        let version = parts.enumerated().compactMap { index, part in
            index == familyIndex || Int(part) == nil ? nil : part
        }.joined(separator: ".")
        return label(parts[familyIndex], version: version)
    }
    let version = parts.dropFirst().filter { Int($0) != nil }.joined(separator: ".")
    return label(parts[0], version: version)
}

// Parses one JSONL line. Returns nil for anything but a counted assistant
// response. The key identifies the response, because Claude Code writes one
// line per content block and copies history into resumed sessions.
func parseLogLine(_ line: Data) -> (key: String, entry: LogEntry)? {
    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
          object["type"] as? String == "assistant",
          let message = object["message"] as? [String: Any],
          let usage = message["usage"] as? [String: Any],
          let model = message["model"] as? String, !model.hasPrefix("<"),
          let stamp = object["timestamp"] as? String, let time = parseClaudeLogDate(stamp) else { return nil }
    func count(_ key: String) -> Double { (usage[key] as? NSNumber)?.doubleValue ?? 0 }
    let tokens = count("input_tokens") + count("output_tokens") + count("cache_creation_input_tokens") + count("cache_read_input_tokens")
    let id = (message["id"] as? String ?? UUID().uuidString) + "|" + (object["requestId"] as? String ?? "")
    let cwd = object["cwd"] as? String ?? ""
    let project = cwd.isEmpty ? "Other" : URL(fileURLWithPath: cwd).lastPathComponent
    return (id, LogEntry(time: time, model: model, project: project, tokens: tokens))
}
// Darwin drops each chunk's JSON objects with an autorelease pool. Linux
// Foundation has no pool, so the same 1 MiB read runs without one and
// `scripts/test-insights.sh` can compile the scanner there.
private func withScanPool<T>(_ body: () throws -> T) rethrows -> T {
#if canImport(Darwin)
    try autoreleasepool(invoking: body)
#else
    try body()
#endif
}

// Formatters are costly to create, so the scan reuses two. Only the scanner
// actor and tests call this, never concurrently.
private nonisolated(unsafe) let fractionalDates: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()
private nonisolated(unsafe) let wholeSecondDates = ISO8601DateFormatter()
func parseClaudeLogDate(_ raw: String) -> Date? {
    fractionalDates.date(from: raw) ?? wholeSecondDates.date(from: raw)
}

func localDay(_ date: Date, calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

// Builds the panel statistics from deduplicated entries.
func summarize(_ entries: some Sequence<LogEntry>, now: Date = Date(), calendar: Calendar = .current) -> UsageStats {
    let startOfToday = calendar.startOfDay(for: now)
    let dayKeys = (0..<28).map { localDay(calendar.date(byAdding: .day, value: $0 - 27, to: startOfToday)!, calendar: calendar) }
    let weekStart = calendar.date(byAdding: .day, value: -6, to: startOfToday)!
    var perDay: [String: Double] = [:], models: [String: Double] = [:], projects: [String: Double] = [:]
    for entry in entries {
        perDay[localDay(entry.time, calendar: calendar), default: 0] += entry.tokens
        if entry.time >= weekStart {
            models[modelDisplayName(entry.model), default: 0] += entry.tokens
            projects[entry.project, default: 0] += entry.tokens
        }
    }
    var stats = UsageStats()
    stats.days = dayKeys.map { DailyActivity(date: $0, value: perDay[$0] ?? 0) }
    stats.today = perDay[dayKeys.last!] ?? 0
    stats.week = stats.days.suffix(7).reduce(0) { $0 + $1.value }
    // A streak still counts when today has no activity yet.
    var streak = 0
    for (offset, day) in stats.days.reversed().enumerated() {
        if day.value > 0 { streak += 1 } else if offset > 0 || streak > 0 { break }
    }
    stats.streak = streak
    func rows(_ totals: [String: Double]) -> [ShareRow] {
        totals.filter { $0.value > 0 }.map { ShareRow(name: $0.key, tokens: $0.value) }
            .sorted { $0.tokens == $1.tokens ? $0.name < $1.name : $0.tokens > $1.tokens }
    }
    stats.models = rows(models)
    stats.projects = rows(projects)
    return stats
}

func compactCount(_ value: Double?, locale: Locale = .current) -> String {
    guard let value else { return "—" }
    // Rounding can push a value onto the next suffix: 999_950 tokens is
    // "1M", not "1,000K", and 999.5 is "1K" rather than "1,000".
    // The same promotion applies at a trillion, so 1e12 is "1T" rather
    // than "1,000B".
    let sign = value < 0 ? "-" : ""
    let magnitude = abs(value)
    let units: [(scale: Double, suffix: String, fraction: ClosedRange<Int>)] = [
        (1, "", 0...0),
        (1_000, "K", 0...1),
        (1_000_000, "M", 0...1),
        (1_000_000_000, "B", 0...1),
        (1_000_000_000_000, "T", 0...1),
    ]
    var index = 0
    if magnitude >= 1_000_000_000_000 { index = 4 }
    else if magnitude >= 1_000_000_000 { index = 3 }
    else if magnitude >= 1_000_000 { index = 2 }
    else if magnitude >= 1_000 { index = 1 }
    while index < units.count - 1 {
        let unit = units[index]
        let scaled = magnitude / unit.scale
        let places = unit.fraction.upperBound
        let factor = pow(10.0, Double(places))
        let rounded = (scaled * factor).rounded() / factor
        if rounded < 1_000 { break }
        index += 1
    }
    let unit = units[index]
    let scaled = magnitude / unit.scale
    return sign + scaled.formatted(.number.precision(.fractionLength(unit.fraction)).locale(locale)) + unit.suffix
}

// Reads the logs incrementally: each file is read from where the last scan
// stopped, so after the first scan only new lines are parsed. Files older
// than 28 days are skipped.
actor LogScanner {
    static let shared = LogScanner()
    private var offsets: [String: UInt64] = [:]
    private var entries: [String: LogEntry] = [:]
    private let root: URL

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")) {
        self.root = root
    }
    private let marker = Data(#""type":"assistant""#.utf8)

    func scan(now: Date = Date()) -> UsageStats {
        let cutoff = now.addingTimeInterval(-29 * 86400)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "jsonl" } ?? []
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)),
                  let modified = values.contentModificationDate, modified >= cutoff,
                  let size = values.fileSize.map(UInt64.init) else { continue }
            var start = offsets[file.path] ?? 0
            if size < start { start = 0 }       // file was rewritten
            guard size > start, let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            do {
                try handle.seek(toOffset: start)
                var pending = Data()
                var cursor = start
                // Bound transient JSON objects and read buffers to one chunk plus
                // any unfinished line. Stop at the snapshot even if a writer is busy.
                while cursor < size {
                    let count = Int(min(size - cursor, 1024 * 1024))
                    let read = try withScanPool { () -> Int in
                        guard let chunk = try handle.read(upToCount: count) else { return 0 }
                        consume(chunk, pending: &pending, cutoff: cutoff)
                        return chunk.count
                    }
                    guard read > 0 else { break }
                    cursor += UInt64(read)
                }
                offsets[file.path] = cursor - UInt64(pending.count)
            } catch {
                // Retry from the last successful scan. Response IDs deduplicate repeats.
                continue
            }
        }
        entries = entries.filter { $0.value.time >= cutoff }
        return summarize(entries.values, now: now)
    }

    private func consume(_ chunk: Data, pending: inout Data, cutoff: Date) {
        chunk.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            var position = 0
            while position < buffer.count, let newline = memchr(base + position, 0x0A, buffer.count - position) {
                let end = base.distance(to: UnsafeRawPointer(newline))
                if pending.isEmpty {
                    // Skip unrelated records without copying the line.
                    let matches = marker.withUnsafeBytes { needle in
                        memmem(base + position, end - position, needle.baseAddress!, needle.count) != nil
                    }
                    if matches { record(Data(bytes: base + position, count: end - position), cutoff: cutoff) }
                } else {
                    pending.append(contentsOf: buffer.bindMemory(to: UInt8.self)[position..<end])
                    if pending.range(of: marker) != nil { record(pending, cutoff: cutoff) }
                    pending = Data()
                }
                position = end + 1
            }
            if position < buffer.count {
                pending.append(contentsOf: buffer.bindMemory(to: UInt8.self)[position...])
            }
        }
    }

    private func record(_ line: Data, cutoff: Date) {
        guard let parsed = parseLogLine(line), parsed.entry.time >= cutoff else { return }
        entries[parsed.key] = parsed.entry
    }
}

enum InsightsService {
    static func fetch() async -> InsightsResult {
        InsightsResult(stats: await LogScanner.shared.scan())
    }
}
