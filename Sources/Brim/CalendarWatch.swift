import AppKit
import EventKit
import SwiftUI

// Reads timed Calendar events for the Meetings tab and fires soon / start island moments.
enum MeetingSettings {
    private static let prefix = "meetings."

    static var leadMinutes: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: prefix + "lead")
            return [5, 10, 15].contains(v) ? v : 10
        }
        set { UserDefaults.standard.set(newValue, forKey: prefix + "lead") }
    }

    static var showAtStart: Bool {
        get { UserDefaults.standard.object(forKey: prefix + "atStart") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: prefix + "atStart") }
    }

    static var maxDurationHours: Double {
        get {
            let v = UserDefaults.standard.double(forKey: prefix + "maxHours")
            return v > 0 ? v : 4
        }
        set { UserDefaults.standard.set(newValue, forKey: prefix + "maxHours") }
    }

    static var soundOn: Bool {
        get { UserDefaults.standard.object(forKey: prefix + "sound") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: prefix + "sound") }
    }

    // Empty = all calendars; otherwise only these calendar identifiers.
    static var calendarAllowlist: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: prefix + "calendars") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: prefix + "calendars") }
    }

    private static let firedKey = prefix + "fired"
    private static let joinedKey = prefix + "joined"

    static func instanceKey(eventID: String, start: Date) -> String {
        "\(eventID)@\(Int(start.timeIntervalSince1970))"
    }

    static func fired(_ key: String, phase: MeetingPhase) -> Bool {
        let set = UserDefaults.standard.stringArray(forKey: firedKey).map(Set.init) ?? []
        return set.contains("\(key)@\(phase.rawValue)")
    }

    static func markFired(_ key: String, phase: MeetingPhase) {
        var set = UserDefaults.standard.stringArray(forKey: firedKey).map(Set.init) ?? []
        set.insert("\(key)@\(phase.rawValue)")
        pruneFired(&set)
        UserDefaults.standard.set(Array(set), forKey: firedKey)
    }

    static func joinedFromSoon(_ key: String) -> Bool {
        UserDefaults.standard.stringArray(forKey: joinedKey)?.contains(key) ?? false
    }

    static func markJoined(_ key: String) {
        var set = UserDefaults.standard.stringArray(forKey: joinedKey).map(Set.init) ?? []
        set.insert(key)
        pruneKeys(&set)
        UserDefaults.standard.set(Array(set), forKey: joinedKey)
    }

    private static func pruneFired(_ set: inout Set<String>) {
        let cutoff = Date().addingTimeInterval(-48 * 3600).timeIntervalSince1970
        set = set.filter { stamp(fromFired: $0) > cutoff }
    }

    private static func pruneKeys(_ set: inout Set<String>) {
        let cutoff = Date().addingTimeInterval(-48 * 3600).timeIntervalSince1970
        set = set.filter { stamp(fromInstance: $0) > cutoff }
    }

    private static func stamp(fromInstance key: String) -> TimeInterval {
        Double(key.split(separator: "@").last.map(String.init) ?? "") ?? 0
    }

    private static func stamp(fromFired key: String) -> TimeInterval {
        let parts = key.split(separator: "@")
        guard parts.count >= 2 else { return 0 }
        return Double(parts[parts.count - 2]) ?? 0
    }
}

enum MeetingPhase: String { case soon, now }

struct MeetingCandidate: Equatable {
    var key: String
    var title: String
    var start: Date
    var joinURL: URL?
}

struct CalendarMeeting: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var declined: Bool
    var joinURL: URL?
}

final class CalendarWatch: ObservableObject {
    @Published private(set) var access: Access = .unknown
    @Published private(set) var calendars: [EKCalendar] = []
    @Published private(set) var todayMeetings: [CalendarMeeting] = []
    var onSoon: (MeetingCandidate) -> Void = { _ in }
    var onNow: (MeetingCandidate) -> Void = { _ in }

    enum Access { case unknown, granted, denied }

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var checkSince = Date()
    private let fireGrace: TimeInterval = 15 * 60

    static var canAsk: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func start() {
        let status = EKEventStore.authorizationStatus(for: .event)
        taskLog("meetings calendar status=\(status.rawValue)")
        switch status {
        case .fullAccess, .authorized: grant()
        case .denied, .restricted, .writeOnly: access = .denied
        default: access = .unknown
        }
        if access == .unknown, BrimFeatures.enabled(.meetings), Self.canAsk { requestAccess() }
    }

    func requestAccess() {
        guard Self.canAsk else { return }
        if access == .denied { openPrivacySettings(); return }
        store.requestFullAccessToEvents { [weak self] granted, _ in
            DispatchQueue.main.async {
                if granted { self?.grant() } else { self?.access = .denied }
            }
        }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
    }

    private func grant() {
        access = .granted
        calendars = store.calendars(for: .event)
        taskLog("meetings access=granted calendars=\(calendars.count)")
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                self?.calendars = self?.store.calendars(for: .event) ?? []
                self?.tick()
            }
            timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.tick() }
        }
        tick()
    }

    func refresh() {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            if access != .granted { grant(); return }
            calendars = store.calendars(for: .event)
            tick()
        case .denied, .restricted, .writeOnly:
            access = .denied
            todayMeetings = []
        default:
            access = .unknown
            todayMeetings = []
            if Self.canAsk { requestAccess() }
        }
    }

    func refreshToday(now: Date = Date()) {
        guard access == .granted else { todayMeetings = []; return }
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: now)
        guard let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) else { return }
        let events = events(from: startOfDay, to: endOfDay)
        updateToday(events, startOfDay: startOfDay, endOfDay: endOfDay)
    }

    private func events(from start: Date, to end: Date) -> [EKEvent] {
        let predicates = calendarPredicates(from: start, to: end)
        var events: [EKEvent] = []
        for predicate in predicates { events.append(contentsOf: store.events(matching: predicate)) }
        return uniqueEvents(events)
    }

    private func updateToday(_ events: [EKEvent], startOfDay: Date, endOfDay: Date) {
        let allow = MeetingSettings.calendarAllowlist
        let items: [CalendarMeeting] = events.compactMap { event in
            guard !event.isAllDay else { return nil }
            let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return nil }
            guard let start = event.startDate, let end = event.endDate else { return nil }
            guard start >= startOfDay, start < endOfDay else { return nil }
            let duration = end.timeIntervalSince(start)
            guard Self.fitsDurationLimit(duration, maxHours: MeetingSettings.maxDurationHours) else { return nil }
            if !allow.isEmpty, let id = event.calendar?.calendarIdentifier, !allow.contains(id) { return nil }
            let id = event.eventIdentifier ?? event.calendarItemIdentifier
            let key = MeetingSettings.instanceKey(eventID: id, start: start)
            let isDeclined = declined(event) || event.status == .canceled
            return CalendarMeeting(id: key, title: title, start: start, end: end,
                                   declined: isDeclined, joinURL: Self.meetURL(from: event))
        }
        let sorted = items.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        if sorted != todayMeetings { todayMeetings = sorted }
    }

    func tick() {
        guard BrimFeatures.enabled(.meetings) else { return }
        guard access == .granted else {
            taskLog("meetings tick skipped access=\(access)")
            return
        }
        let now = Date()
        checkSince = now
        let lead = TimeInterval(MeetingSettings.leadMinutes * 60)
        let horizon = now.addingTimeInterval(24 * 3600)
        let startSearch = now.addingTimeInterval(-lead - 120)
        // Share one EventKit query across today's list and the rolling alert window.
        guard let day = Calendar.current.dateInterval(of: .day, for: now) else { return }
        let all = events(from: min(day.start, startSearch), to: max(day.end, horizon))
        updateToday(all, startOfDay: day.start, endOfDay: day.end)
        let events = all.filter { event in
            guard let start = event.startDate, let end = event.endDate else { return false }
            return end > startSearch && start < horizon
        }
        let candidates = events.compactMap { candidate(from: $0) }
        var soonCount = 0, nowCount = 0
        for candidate in candidates {
            let soonTime = candidate.start.addingTimeInterval(-lead)
            if now >= soonTime, now < candidate.start, !MeetingSettings.fired(candidate.key, phase: .soon) {
                soonCount += 1
                onSoon(candidate)
            }
            if MeetingSettings.showAtStart, now >= candidate.start,
               now.timeIntervalSince(candidate.start) <= fireGrace,
               !MeetingSettings.fired(candidate.key, phase: .now), !MeetingSettings.joinedFromSoon(candidate.key) {
                nowCount += 1
                onNow(candidate)
            }
        }
        if soonCount + nowCount > 0 {
            taskLog("meetings fired soon=\(soonCount) now=\(nowCount)")
        } else {
            let pending = candidates.filter { $0.start > now }
            if let next = pending.min(by: { $0.start < $1.start }) {
                let soonAt = next.start.addingTimeInterval(-lead)
                let fs = DateFormatter()
                fs.dateFormat = "HH:mm"
                taskLog("meetings scan events=\(events.count) next=\(fs.string(from: next.start)) soon=\(fs.string(from: soonAt))")
            } else {
                taskLog("meetings scan events=\(events.count) candidates=\(candidates.count)")
            }
        }
    }

    private func calendarPredicates(from start: Date, to end: Date) -> [NSPredicate] {
        let cals = store.calendars(for: .event).filter { cal in
            let allow = MeetingSettings.calendarAllowlist
            return allow.isEmpty || allow.contains(cal.calendarIdentifier)
        }
        guard !cals.isEmpty else { return [] }
        return [store.predicateForEvents(withStart: start, end: end, calendars: cals)]
    }

    private func uniqueEvents(_ events: [EKEvent]) -> [EKEvent] {
        var seen = Set<String>()
        return events.filter { event in
            let id = (event.eventIdentifier ?? UUID().uuidString) + "@\(event.startDate.timeIntervalSince1970)"
            return seen.insert(id).inserted
        }
    }

    private func candidate(from event: EKEvent) -> MeetingCandidate? {
        guard !event.isAllDay else { return nil }
        let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        guard let start = event.startDate, let end = event.endDate else { return nil }
        let duration = end.timeIntervalSince(start)
        guard Self.fitsDurationLimit(duration, maxHours: MeetingSettings.maxDurationHours) else { return nil }
        let allow = MeetingSettings.calendarAllowlist
        if !allow.isEmpty, let id = event.calendar?.calendarIdentifier, !allow.contains(id) { return nil }
        if declined(event) { return nil }
        let id = event.eventIdentifier ?? event.calendarItemIdentifier
        let key = MeetingSettings.instanceKey(eventID: id, start: start)
        let url = Self.meetURL(from: event)
        return MeetingCandidate(key: key, title: title, start: start, joinURL: url)
    }

    private func declined(_ event: EKEvent) -> Bool {
        guard let me = event.attendees?.first(where: { $0.isCurrentUser }) else { return false }
        return me.participantStatus == .declined
    }

    static func meetURL(from event: EKEvent) -> URL? {
        let chunks = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }
        for chunk in chunks {
            if let url = urlInText(chunk, preferMeet: true) { return url }
        }
        return nil
    }

    // Settings ignore events longer than 2, 4 or 8 hours. An event that
    // lasts exactly that long is still within the limit.
    static func fitsDurationLimit(_ duration: TimeInterval, maxHours: Double) -> Bool {
        duration > 0 && duration <= maxHours * 3600
    }

    static func urlInText(_ text: String, preferMeet: Bool) -> URL? {
        let pattern = #"https?://[^\s<>\"]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: range)
        var urls: [URL] = []
        for match in matches {
            guard let r = Range(match.range, in: text) else { continue }
            // Notes wrap links in punctuation: "(https://…)", "https://…."
            var raw = String(text[r])
            while let last = raw.last, ".,;:!?)]}'\"".contains(last) { raw.removeLast() }
            guard let url = URL(string: raw) else { continue }
            urls.append(url)
        }
        if preferMeet, let meet = urls.first(where: { $0.host?.localizedCaseInsensitiveContains("meet.google") == true }) { return meet }
        return urls.first
    }

    static func shortHost(_ url: URL?) -> String {
        guard let host = url?.host else { return "Join link" }
        if host.hasPrefix("www.") { return String(host.dropFirst(4)) }
        return host
    }

    static func wibTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "Asia/Jakarta")
        f.dateFormat = "HH:mm"
        return f.string(from: date) + " WIB"
    }

    static func minutesUntil(_ date: Date, from now: Date = Date()) -> Int {
        max(1, Int(ceil(date.timeIntervalSince(now) / 60)))
    }
}

extension IslandMoment {
    static func meetingSoon(_ c: MeetingCandidate) -> IslandMoment {
        let mins = CalendarWatch.minutesUntil(c.start)
        let sub = "Starts in \(mins) min · \(CalendarWatch.wibTime(c.start))"
        return IslandMoment(symbol: "calendar", tint: .blue, title: c.title, subtitle: sub,
                            joinURL: c.joinURL, meetingKey: c.key, meetingPhase: .soon,
                            seconds: 12, sound: MeetingSettings.soundOn ? "Glass" : nil)
    }

    static func meetingNow(_ c: MeetingCandidate) -> IslandMoment {
        let host = CalendarWatch.shortHost(c.joinURL)
        let sub = "Now · \(host)"
        return IslandMoment(symbol: "calendar", tint: .blue, title: c.title, subtitle: sub,
                            joinURL: c.joinURL, meetingKey: c.key, meetingPhase: .now,
                            seconds: 12, sound: MeetingSettings.soundOn ? "Glass" : nil)
    }
}