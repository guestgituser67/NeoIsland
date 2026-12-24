import SwiftUI

/// In the open pill: the class that is on, if any, and the next one.
struct ClassRows: View {
    @ObservedObject var classes: ClassController

    var body: some View {
        VStack(spacing: IslandRow.eventSpacing) {
            ForEach(classes.upcoming) { row($0).frame(height: IslandRow.eventHeight) }
        }
    }

    private func row(_ meeting: ClassMeeting) -> some View {
        let isOn = meeting.start <= classes.now
        let time = isOn ? CalendarText.countdown(to: meeting.end, now: classes.now) + " left"
            : "In " + CalendarText.countdown(to: meeting.start, now: classes.now)
        return HStack(spacing: 10) {
            Capsule().fill(isOn ? .teal : .teal.opacity(0.45)).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(meeting.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text([time, meeting.place].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.gray)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The reminder before a class, such as "History in 5 min, Room 12".
struct ClassSoonView: View {
    let meeting: ClassMeeting
    @ObservedObject var classes: ClassController

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "graduationcap.fill").foregroundStyle(.teal)
            Text("\(meeting.name) in \(CalendarText.countdown(to: meeting.start, now: classes.now))"
                + (meeting.place.isEmpty ? "" : ", \(meeting.place)"))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }
}
