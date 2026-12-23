import Foundation

// Time-synced lyrics for the song playing, from LRCLIB (lrclib.net, a free
// open lyrics database; no account). Only the song title, artist and length
// are sent. Results are cached on this Mac, so each song is fetched once.
final class Lyrics: ObservableObject {
    struct Line: Equatable { let time: Double; let text: String }
    @Published private(set) var lines: [Line] = []
    // Lyrics without timing (LRCLIB has only the text). Never shown in the
    // pill, which only shows a line when it is truly in sync; the hover
    // player shows them as text that scrolls with the song.
    @Published private(set) var plain: [String] = []
    private var key = ""
    private var task: Task<Void, Never>?

    static let showKey = "showLyrics"
    static var enabled: Bool { UserDefaults.standard.object(forKey: showKey) as? Bool ?? true }

    private static let cacheDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/Brim/lyrics")

    // The line being sung at `elapsed` seconds, nil before the first one.
    func index(at elapsed: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0, high = lines.count - 1, found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= elapsed + 0.15 { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return found
    }

    func load(title: String?, artist: String?, duration: Double) {
        guard Self.enabled, let title, !title.isEmpty else { clear(); return }
        let song = Self.clean(title), singer = Self.cleanArtist(artist ?? "", title: title)
        let newKey = "\(song.lowercased())|\(singer.lowercased())"
        guard newKey != key else { return }
        key = newKey
        lines = []
        plain = []
        task?.cancel()
        task = Task { @MainActor [weak self] in
            let found = await Self.fetch(song: song, artist: singer, duration: duration, key: newKey)
            guard let self, !Task.isCancelled, self.key == newKey else { return }
            self.lines = found.synced
            self.plain = found.synced.isEmpty ? found.plain : []
            taskLog("lyrics \(found.synced.isEmpty ? (found.plain.isEmpty ? "none" : "plain \(found.plain.count) lines") : "\(found.synced.count) lines")")
        }
    }

    func clear() {
        task?.cancel()
        key = ""
        if !lines.isEmpty { lines = [] }
        if !plain.isEmpty { plain = [] }
    }

    // YouTube titles carry extras: "Hindia - Evaluasi (Official Music Video)".
    // Markers are whole words, so "(Liverpool Session)" and "(24k)" stay
    // while "(Live)" and "(4K)" still go. "live" as a substring also sits
    // inside Liverpool and Oliver; "4k" sits inside 24k and 384kbps.
    static func clean(_ title: String) -> String {
        let marker = #"(?:(?:un)?official|videos?|lyrics?|lirik|audio|visualizer|live|mv|hd|4k)"#
        var text = title.replacingOccurrences(of: #"\s*[(\[][^)\]]*\b"# + marker + #"\b[^)\]]*[)\]]"#,
                                              with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\s*\|.*$"#, with: "", options: .regularExpression)
        // "Artist - Song": keep the song part. YouTube also uses an en dash
        // or em dash, which otherwise left the artist in the search title.
        if let dash = artistTitleSeparator(in: text) { text = String(text[dash.upperBound...]) }
        let cleaned = text.trimmingCharacters(in: .whitespaces)
        // "Artist - " has no song part. An empty search title finds nothing.
        return cleaned.isEmpty ? title.trimmingCharacters(in: .whitespaces) : cleaned
    }
    static func cleanArtist(_ artist: String, title: String) -> String {
        // YouTube Topic channels use a hyphen, en dash or em dash before Topic.
        var name = artist.replacingOccurrences(of: #"\s*[-–—]\s*Topic$|VEVO$"#, with: "", options: [.regularExpression, .caseInsensitive])
        if name.isEmpty, let dash = artistTitleSeparator(in: title) { name = String(title[..<dash.lowerBound]) }
        return name.trimmingCharacters(in: .whitespaces)
    }
    private static func artistTitleSeparator(in text: String) -> Range<String.Index>? {
        for separator in [" - ", " – ", " — "] {
            if let range = text.range(of: separator) { return range }
        }
        return nil
    }

    // "[01:23.45] line" → (83.45, "line"). "[01:02:03.00]" is hours:minutes:seconds.
    // Empty lines are kept as pauses.
    static func parse(_ lrc: String) -> [Line] {
        let pattern = try? NSRegularExpression(pattern: #"\[(?:(\d+):)?(\d+):(\d+(?:\.\d+)?)\]"#)
        var lines: [Line] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            let row = String(raw)
            let ns = row as NSString
            let stamps = pattern?.matches(in: row, range: NSRange(location: 0, length: ns.length)) ?? []
            guard let last = stamps.last else { continue }
            let text = ns.substring(from: last.range.location + last.range.length).trimmingCharacters(in: .whitespaces)
            for stamp in stamps {
                let hours = stamp.range(at: 1).location != NSNotFound ? (Double(ns.substring(with: stamp.range(at: 1))) ?? 0) : 0
                let minutes = Double(ns.substring(with: stamp.range(at: 2))) ?? 0
                let seconds = Double(ns.substring(with: stamp.range(at: 3))) ?? 0
                lines.append(Line(time: hours * 3600 + minutes * 60 + seconds, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    static func plainLines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func fetch(song: String, artist: String, duration: Double, key: String) async -> (synced: [Line], plain: [String]) {
        // A stable file name from the song and artist (Swift's hashValue changes per run).
        let name = String(key.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(120))
        let file = cacheDir.appendingPathComponent(name + ".lrc"), textFile = cacheDir.appendingPathComponent(name + ".txt")
        if let cached = try? String(contentsOf: file, encoding: .utf8) { return (parse(cached), []) }
        if let cached = try? String(contentsOf: textFile, encoding: .utf8) { return ([], plainLines(cached)) }
        var found: String?, text: String?
        // Exact match first (title, artist, length), then a search.
        if !artist.isEmpty, var parts = URLComponents(string: "https://lrclib.net/api/get") {
            parts.queryItems = [URLQueryItem(name: "track_name", value: song), URLQueryItem(name: "artist_name", value: artist)]
            if duration > 0 { parts.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
            if let json = await get(parts.url) as? [String: Any] {
                found = (json["syncedLyrics"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                text = (json["plainLyrics"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            }
        }
        if found == nil, var parts = URLComponents(string: "https://lrclib.net/api/search") {
            parts.queryItems = [URLQueryItem(name: "q", value: "\(song) \(artist)".trimmingCharacters(in: .whitespaces))]
            if let results = await get(parts.url) as? [[String: Any]] {
                // The synced result closest in length to what is playing.
                let synced = results.filter { ($0["syncedLyrics"] as? String)?.isEmpty == false }
                let best = synced.min { a, b in
                    abs((a["duration"] as? Double ?? 0) - duration) < abs((b["duration"] as? Double ?? 0) - duration)
                }
                if let best, duration <= 0 || abs((best["duration"] as? Double ?? duration) - duration) < 20 {
                    found = best["syncedLyrics"] as? String
                }
                // No timing anywhere: keep the plain text of the closest match.
                if found == nil, text == nil {
                    let withText = results.filter { ($0["plainLyrics"] as? String)?.isEmpty == false }
                    let close = withText.min { a, b in
                        abs((a["duration"] as? Double ?? 0) - duration) < abs((b["duration"] as? Double ?? 0) - duration)
                    }
                    if let close, duration <= 0 || abs((close["duration"] as? Double ?? duration) - duration) < 20 {
                        text = close["plainLyrics"] as? String
                    }
                }
            }
        }
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if let found, !found.isEmpty {
            try? found.write(to: file, atomically: true, encoding: .utf8)
            return (parse(found), [])
        }
        if let text, !text.isEmpty {
            try? text.write(to: textFile, atomically: true, encoding: .utf8)
            return ([], plainLines(text))
        }
        return ([], [])
    }

    private static func get(_ url: URL?) async -> Any? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Brim (macOS menu bar app)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}
