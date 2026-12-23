import SwiftUI

extension CalendarColor {
    var color: Color {
        switch self {
        case .blue: return .blue
        case .green: return .green
        case .orange: return .orange
        case .red: return .red
        case .purple: return .purple
        case .pink: return .pink
        case .yellow: return .yellow
        case .mint: return .mint
        }
    }
}

extension CalendarController {
    func color(of event: CalendarEvent) -> Color { source(of: event)?.color.color ?? .gray }

    /// Never says there is nothing on when the truth is that we don't know.
    var emptyMessage: String {
        if linkAccess == .refused { return "Open Settings to unlock your calendars" }
        let hasAnyLoaded = sources.contains { $0.isOn && feeds[$0.id] != nil }
        if hasTrouble { return hasAnyLoaded ? "Couldn't load some of your calendars" : "Couldn't load your calendars" }
        return hasAnyLoaded || !sources.contains(where: \.isOn) ? "No upcoming events" : "Loading calendars…"
    }
}

/// In the open pill: what is going on now, if anything, and what is next.
struct CalendarRows: View {
    @ObservedObject var calendars: CalendarController

    var body: some View {
        let events = calendars.upcoming
        VStack(spacing: IslandRow.eventSpacing) {
            ForEach(events) { event in
                CalendarEventRow(event: event, calendars: calendars).frame(height: IslandRow.eventHeight)
            }
            if events.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                    Text(calendars.emptyMessage)
                    Spacer()
                }
                .font(.system(size: 12)).foregroundStyle(.gray)
                .frame(height: IslandRow.eventHeight)
            }
        }
    }
}

private struct CalendarEventRow: View {
    let event: CalendarEvent
    let calendars: CalendarController

    var body: some View {
        HStack(spacing: 10) {
            Button { calendars.open(event) } label: {
                HStack(spacing: 10) {
                    Capsule().fill(calendars.color(of: event)).frame(width: 4)
                    CalendarEventText(title: event.title, detail: CalendarText.when(event, now: calendars.now))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Google Calendar")
            JoinButton(meeting: event.meeting, calendars: calendars)
        }
    }
}

private struct CalendarEventText: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            Text(detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(.gray)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct JoinButton: View {
    let meeting: MeetingLink?
    let calendars: CalendarController

    var body: some View {
        if let meeting {
            Button { calendars.join(meeting) } label: { Text("Join").padding(.horizontal, 12) }
                .buttonStyle(IslandButtonStyle(fill: .blue.opacity(0.85)))
                .accessibilityLabel("Join with \(meeting.service.rawValue)")
        }
    }
}

/// The pop-up ten minutes before an event.
struct CalendarSoonView: View {
    let events: [CalendarEvent]
    @ObservedObject var calendars: CalendarController

    var body: some View {
        if let event = events.first {
            HStack(spacing: 10) {
                Image(systemName: "calendar").foregroundStyle(calendars.color(of: event))
                Button { calendars.open(event) } label: {
                    CalendarEventText(title: event.title, detail: CalendarText.when(event, now: calendars.now)
                        + (events.count > 1 ? " · \(events.count - 1) more" : "")).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Google Calendar")
                JoinButton(meeting: event.meeting, calendars: calendars)
            }
            .padding(.leading, 20)
            .padding(.trailing, event.meeting == nil ? 20 : 14)
        }
    }
}
