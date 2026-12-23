/// News worth opening the pill for a few seconds.
enum Popup: Equatable {
    case battery(BatteryEvent)
    case calendar([CalendarEvent])

    var seconds: Double {
        switch self {
        case .battery: return 3
        case .calendar: return 10
        }
    }

    /// Stays as it is under the pointer, because opening the pill would move its button away.
    var hasButton: Bool {
        switch self {
        case .battery: return false
        case .calendar: return true
        }
    }

    /// Higher wins when two arrive together.
    var urgency: Int {
        switch self {
        case .calendar: return 3
        case .battery(.low): return 2
        case .battery: return 1
        }
    }

    /// Whether it should still be shown if the pill was hidden or busy when it arrived.
    var canWait: Bool {
        switch self {
        case .battery(.low), .calendar: return true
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
        if isFree, popup.urgency >= current?.urgency ?? 0 {
            current = popup
        } else if popup.canWait, popup != current, !waiting.contains(popup) {
            waiting.append(popup)
        }
    }

    /// Moves on to the most urgent pop-up that waited, dropping any that are out of date.
    mutating func showNext(ifStillTrue isStillTrue: (Popup) -> Bool) {
        guard current == nil else { return }
        waiting.removeAll { !isStillTrue($0) }
        guard let next = waiting.max(by: { $0.urgency < $1.urgency }) else { return }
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
