import AppKit
import SwiftUI

// Meetings tab: today's timed meetings from macOS Calendar, with Join buttons
// for video links and strikethrough for declined or canceled events.
struct MeetingsView: View {
    @ObservedObject var meetings: CalendarWatch
    static let maxRows = 8

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 6) {
                header(now: now)
                if meetings.access != .granted {
                    connectPrompt
                } else if meetings.todayMeetings.isEmpty {
                    emptyState
                } else {
                    meetingList(now: now)
                }
            }
            .padding(.bottom, 4)
        }
        .onAppear {
            if meetings.access == .granted {
                meetings.refreshToday()
            } else if meetings.access == .unknown {
                meetings.requestAccess()
            }
        }
    }

    private func header(now: Date) -> some View {
        HStack(spacing: 4) {
            Text("Today's meetings (\(Self.dayLabel(now)))")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            iconButton("arrow.triangle.2.circlepath", help: "Refresh meetings") {
                meetings.refresh()
            }
            iconButton("arrow.up.right", help: "Open Calendar", action: openCalendarApp)
        }
    }

    private var connectPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(meetings.access == .denied
                 ? "Calendar access is off. Allow Brim in System Settings → Privacy & Security → Calendars to list today's meetings."
                 : "Allow Brim to read your Mac's Calendar to list today's meetings here.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { meetings.requestAccess() }) {
                Text(meetings.access == .denied ? "Open Calendar privacy settings" : "Allow Calendar access")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.9), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    private var emptyState: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle").foregroundStyle(.green)
            Text("No meetings today").foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func meetingList(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(meetings.todayMeetings.prefix(Self.maxRows)) { meeting in
                MeetingRow(meeting: meeting, past: meeting.end < now)
            }
        }
        .padding(.top, 2)
        if meetings.todayMeetings.count > Self.maxRows {
            Button(action: openCalendarApp) {
                Text("+\(meetings.todayMeetings.count - Self.maxRows) more")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    private func openCalendarApp() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, d MMM"
        return f
    }()

    private static func dayLabel(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }
}

private struct MeetingRow: View {
    let meeting: CalendarMeeting
    let past: Bool

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var textOpacity: Double {
        if meeting.declined { return 0.38 }
        if past { return 0.48 }
        return 0.92
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(Self.timeFormatter.string(from: meeting.start))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                Text("–")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(textOpacity * 0.7))
                Text(meeting.title)
                    .font(.system(size: 12, weight: .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .strikethrough(meeting.declined)
            .foregroundStyle(.white.opacity(textOpacity))
            Spacer(minLength: 8)
            if !meeting.declined, !past, let url = meeting.joinURL {
                Button(action: { NSWorkspace.shared.open(url) }) {
                    Text("Join")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Join \(CalendarWatch.shortHost(url))")
            }
        }
        .padding(.vertical, 1)
    }
}
