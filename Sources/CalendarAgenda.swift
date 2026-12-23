import Foundation

/// All enabled calendars together, and the choice of what to show.
struct CalendarAgenda: Equatable {
    private(set) var events: [CalendarEvent] = []

    /// How long before an event the pop-up appears.
    static let notice: TimeInterval = 10 * 60

    init(_ calendars: [[CalendarEvent]] = []) {
        // The same event in two calendars usually has the same id. A copy has a new id, but the
        // same name and times.
        struct Key: Hashable { var name: String; var instance: String?; var start: Date?; var end: Date? }
        var positions: [Key: Int] = [:]
        for event in calendars.joined() {
            let byID = Key(name: event.uid, instance: event.instance ?? "")
            let byLook = Key(name: event.title.lowercased(), instance: event.isAllDay ? "all day" : "timed", start: event.start, end: event.end)
            // Within one calendar a shared id means nothing: some apps give every event the same one.
            let sameID = positions[byID].flatMap { events[$0].source == event.source ? nil : $0 }
            if let position = sameID ?? positions[byLook], !hasDifferentMeeting(event, events[position]) {
                var kept = events[position]
                if event.uid == kept.uid, event.sequence > kept.sequence {
                    (kept.title, kept.start, kept.end, kept.sequence) = (event.title, event.start, event.end, event.sequence)
                }
                kept.meeting = kept.meeting ?? event.meeting
                events[position] = kept
                positions[byID] = position
            } else {
                positions[byID] = events.count
                positions[byLook] = events.count
                events.append(event)
            }
        }
        events.sort { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    private func hasDifferentMeeting(_ a: CalendarEvent, _ b: CalendarEvent) -> Bool {
        guard a.uid != b.uid, let first = a.meeting, let second = b.meeting else { return false }
        return first.url.path != second.url.path
    }

    /// What to show: an event that is going on, if any, then the next one.
    func upcoming(at now: Date, calendar: Calendar = .current) -> [CalendarEvent] {
        let current = events.filter { !$0.isAllDay && $0.start <= now && $0.end > now }.max { $0.start < $1.start }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let next = events.first { !$0.isAllDay && $0.start > now && $0.start < tomorrow }
            // Nothing for a day: a whole-day event counts, once the timed events of its day are over.
            ?? events.filter { $0.isAllDay ? $0.end > now : $0.start > now }.min { rank($0) < rank($1) }
        func rank(_ event: CalendarEvent) -> Date {
            guard event.isAllDay else { return event.start }
            let day = calendar.startOfDay(for: max(event.start, now))
            return calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return [current, next].compactMap { $0 }
    }

    /// Events that begin within the notice period.
    func startingSoon(at now: Date) -> [CalendarEvent] {
        events.filter { !$0.isAllDay && $0.start > now && $0.start <= now.addingTimeInterval(Self.notice) }
    }

    /// When the text on show will next be out of date: on a whole minute before the next event, when
    /// an event begins or ends, or at midnight.
    func nextChange(after now: Date, calendar: Calendar = .current) -> Date {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let edges = events.lazy.filter { !$0.isAllDay }.flatMap { [$0.start, $0.end] }.filter { $0 > now }
        let edge = min(edges.min() ?? midnight, midnight)
        guard let next = events.first(where: { !$0.isAllDay && $0.start > now }) else { return edge }
        let left = next.start.timeIntervalSince(now)
        guard left <= 86_400 else { return edge }
        return min(edge, now.addingTimeInterval(left - ((left / 60).rounded(.up) - 1) * 60))
    }
}

/// How events are described in words.
enum CalendarText {
    /// `In 23 min`, `In 2 h 5 min`, `Tomorrow, 9:00 AM`, `Now, until 3:30 PM` or `Now, until Wed 5:00 PM`.
    static func when(_ event: CalendarEvent, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        func format(_ date: Date, _ template: String) -> String {
            let formatter = DateFormatter()
            (formatter.calendar, formatter.timeZone, formatter.locale) = (calendar, calendar.timeZone, locale)
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        let time = { format($0, "jmm") }
        let isToday = calendar.isDate(max(event.start, now), inSameDayAs: now)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: event.start)).day ?? 0
        let day = isToday ? "Today" : days == 1 ? "Tomorrow" : format(event.start, days < 7 ? "EEEE" : "EEEMMMd")

        if event.isAllDay { return "\(day), all day" }
        if event.start <= now {
            let endsToday = calendar.isDate(event.end.addingTimeInterval(-1), inSameDayAs: now) // Midnight belongs to today.
            return "Now, until \(endsToday ? "" : format(event.end, "EEE") + " ")\(time(event.end))"
        }
        guard event.start.timeIntervalSince(now) < 86_400 else { return "\(day), \(time(event.start))" }
        return "In \(countdown(to: event.start, now: now)) · \(time(event.start))"
    }

    /// `8 min` or `2 h 5 min`, rounded up so it never says 0.
    static func countdown(to start: Date, now: Date) -> String {
        let minutes = max(1, Int((start.timeIntervalSince(now) / 60).rounded(.up)))
        let (hours, rest) = (minutes / 60, minutes % 60)
        return hours == 0 ? "\(minutes) min" : rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
