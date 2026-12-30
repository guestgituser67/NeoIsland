/// News worth opening the pill for a few seconds.
enum Popup: Equatable {
    case battery(BatteryEvent)
    case calendar([CalendarEvent])
    case schoolClass(ClassMeeting)

    var seconds: Double {
        switch self {
        case .battery: return 3
        case .calendar: return 10
        case .schoolClass: return 5
        }
    }

    /// Stays as it is under the pointer, because opening the pill would move its button away.
    var hasButton: Bool {
        switch self {
        case .battery, .schoolClass: return false
        case .calendar: return true
        }
    }

    /// Higher wins when two arrive together.
    var urgency: Int {
        switch self {
        case .calendar, .schoolClass: return 3
        case .battery(.low): return 2
        case .battery: return 1
        }
    }

    /// Whether it should be shown later if the pill is hidden or busy, or if something more urgent comes up.
    var canWait: Bool {
        switch self {
        case .battery(.low), .calendar, .schoolClass: return true
        case .battery: return false
        }
    }
}

/// Shows one pop-up at a time, most urgent first.
struct PopupQueue {
    private(set) var current: Popup?
    private var waiting: [Popup] = []

    /// `isFree` is false while the pill is hidden or showing something that mustn't be covered.
    mutating func add(_ popup: Popup, isFree: Bool) {
        var popup = popup
        if case .calendar(let new) = popup {
            // Events that are due together share one pop-up.
            let others = ([current].compactMap { $0 } + waiting).flatMap { other -> [CalendarEvent] in
                if case .calendar(let events) = other { return events }
                return []
            }
            let all = others.filter { other in !new.contains { $0.id == other.id } } + new
            popup = .calendar(all.sorted { $0.start < $1.start })
            waiting.removeAll { $0.isCalendar }
            // One that is up already is brought up to date in place, even under the pointer. Taking it
            // away there would open the pill and move the Join button.
            if case .calendar(let shown) = current {
                current = isFree ? popup : popup.keeping(shown.first)
                return
            }
        }
        if isFree, popup.urgency >= current?.urgency ?? 0 {
            if popup != current { putBack() }
            current = popup
        } else if popup.canWait, popup != current, !waiting.contains(popup) {
            waiting.append(popup)
        }
    }

    /// Something that matters more has covered the current pop-up, so show it again afterwards.
    mutating func putBack() {
        if let current, current.canWait, !waiting.contains(current) { waiting.append(current) }
        current = nil
    }

    /// Brings every pop-up up to date. `latest` returns nil for one that is no longer true.
    mutating func update(_ latest: (Popup) -> Popup?) {
        current = current.flatMap(latest)
        waiting = waiting.compactMap(latest)
    }

    /// Moves on to the most urgent pop-up that waited.
    mutating func showNext() {
        guard current == nil, let next = waiting.max(by: { $0.urgency < $1.urgency }) else { return }
        waiting.removeAll { $0 == next }
        current = next
    }

    mutating func finishCurrent() { current = nil }

    /// The open pill shows all of this already.
    mutating func clear() {
        current = nil
        waiting = []
    }
}

extension Popup {
    /// Leaves the event on show where it is, so that Join can't turn into another meeting's button.
    func keeping(_ shown: CalendarEvent?) -> Popup {
        guard case .calendar(var events) = self, let index = events.firstIndex(where: { $0.id == shown?.id }) else { return self }
        events.insert(events.remove(at: index), at: 0)
        return .calendar(events)
    }
}

private extension Popup {
    var isCalendar: Bool {
        if case .calendar = self { return true }
        return false
    }
}
