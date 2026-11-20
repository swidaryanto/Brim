import Foundation

// Time-synced lyrics for the song playing, from LRCLIB (lrclib.net, a free
// open lyrics database; no account). Only the song title, artist and length
// are sent. Results are cached on this Mac, so each song is fetched once.
final class Lyrics: ObservableObject {
    struct Line: Equatable { let time: Double; let text: String }
    @Published private(set) var lines: [Line] = []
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
        task?.cancel()
        task = Task { @MainActor [weak self] in
            let found = await Self.fetch(song: song, artist: singer, duration: duration, key: newKey)
            guard let self, !Task.isCancelled, self.key == newKey else { return }
            self.lines = found
            taskLog("lyrics \(found.isEmpty ? "none" : "\(found.count) lines")")
        }
    }

    func clear() {
        task?.cancel()
        key = ""
        if !lines.isEmpty { lines = [] }
    }

    // YouTube titles carry extras: "Hindia - Evaluasi (Official Music Video)".
    static func clean(_ title: String) -> String {
        var text = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(official|video|lyric|lirik|audio|visualizer|live|mv|hd|4k)[^\)\]]*[\)\]]"#,
                                              with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\s*\|.*$"#, with: "", options: .regularExpression)
        // "Artist - Song": keep the song part.
        if let dash = text.range(of: " - ") { text = String(text[dash.upperBound...]) }
        return text.trimmingCharacters(in: .whitespaces)
    }
    static func cleanArtist(_ artist: String, title: String) -> String {
        var name = artist.replacingOccurrences(of: #"\s*-\s*Topic$|VEVO$"#, with: "", options: [.regularExpression, .caseInsensitive])
        if name.isEmpty, let dash = title.range(of: " - ") { name = String(title[..<dash.lowerBound]) }
        return name.trimmingCharacters(in: .whitespaces)
    }

    // "[01:23.45] line" → (83.45, "line"). Empty lines are kept as pauses.
    static func parse(_ lrc: String) -> [Line] {
        let pattern = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        var lines: [Line] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            let row = String(raw)
            let ns = row as NSString
            let stamps = pattern?.matches(in: row, range: NSRange(location: 0, length: ns.length)) ?? []
            guard let last = stamps.last else { continue }
            let text = ns.substring(from: last.range.location + last.range.length).trimmingCharacters(in: .whitespaces)
            for stamp in stamps {
                let minutes = Double(ns.substring(with: stamp.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: stamp.range(at: 2))) ?? 0
                lines.append(Line(time: minutes * 60 + seconds, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    private static func fetch(song: String, artist: String, duration: Double, key: String) async -> [Line] {
        // A stable file name from the song and artist (Swift's hashValue changes per run).
        let name = String(key.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(120))
        let file = cacheDir.appendingPathComponent(name + ".lrc")
        if let cached = try? String(contentsOf: file, encoding: .utf8) { return parse(cached) }
        var found: String?
        // Exact match first (title, artist, length), then a search.
        if !artist.isEmpty, var parts = URLComponents(string: "https://lrclib.net/api/get") {
            parts.queryItems = [URLQueryItem(name: "track_name", value: song), URLQueryItem(name: "artist_name", value: artist)]
            if duration > 0 { parts.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
            if let json = await get(parts.url) as? [String: Any] { found = json["syncedLyrics"] as? String }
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
            }
        }
        guard let found, !found.isEmpty else { return [] }
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? found.write(to: file, atomically: true, encoding: .utf8)
        return parse(found)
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
