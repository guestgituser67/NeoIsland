import Foundation

/// A date in the everyday calendar, stored as days since 1 January 1970. Plain integer
/// arithmetic keeps years of repeats quick to work out and free of daylight-saving surprises.
struct CivilDate: Equatable {
    var year: Int, month: Int, day: Int

    init(year: Int, month: Int, day: Int) { (self.year, self.month, self.day) = (year, month, day) }

    /// The method from http://howardhinnant.github.io/date_algorithms.html, where years start in March.
    init(dayNumber: Int) {
        let shifted = dayNumber + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let marchMonth = (5 * dayOfYear + 2) / 153
        day = dayOfYear - (153 * marchMonth + 2) / 5 + 1
        month = marchMonth < 10 ? marchMonth + 3 : marchMonth - 9
        year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    }

    var dayNumber: Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// 0 is Sunday.
    static func weekday(ofDay dayNumber: Int) -> Int { ((dayNumber + 4) % 7 + 7) % 7 }
}

/// What a clock on the wall says, without saying where the wall is.
struct WallTime: Hashable, Comparable {
    var day: Int
    var second = 0

    static func < (a: WallTime, b: WallTime) -> Bool { (a.day, a.second) < (b.day, b.second) }

    /// Seconds since 1970 if this wall were in Greenwich.
    var asUTC: Int { day * 86_400 + second }

    init(day: Int, second: Int = 0) { (self.day, self.second) = (day, second) }
    init(asUTC seconds: Int) {
        day = Int((Double(seconds) / 86_400).rounded(.down))
        second = seconds - day * 86_400
    }
}

/// Anything that knows how far its clocks are from UTC.
protocol WallClock {
    func offset(at date: Date) -> Int
}

extension WallClock {
    func wallTime(at date: Date) -> WallTime {
        WallTime(asUTC: Int(date.timeIntervalSince1970.rounded(.down)) + offset(at: date))
    }

    /// When clocks go back, a time that happens twice means the first one. When they go forward, a
    /// time that is skipped is read with the offset from before the change (RFC 5545, 3.3.5).
    func date(at time: WallTime) -> Date {
        let seconds = TimeInterval(time.asUTC)
        let before = offset(at: Date(timeIntervalSince1970: seconds - 86_400))
        let after = offset(at: Date(timeIntervalSince1970: seconds + 86_400))
        let early = Date(timeIntervalSince1970: seconds - TimeInterval(before))
        if before == after || offset(at: early) == before { return early }
        let late = Date(timeIntervalSince1970: seconds - TimeInterval(after))
        return offset(at: late) == after ? late : early
    }
}

extension TimeZone: WallClock {
    func offset(at date: Date) -> Int { secondsFromGMT(for: date) }
    static let utc = TimeZone(secondsFromGMT: 0)!
}

/// A start, end or exception as written in the file: a whole day, or a time in some time zone.
struct EventTime {
    var wall: WallTime
    var clock: WallClock
    var isAllDay: Bool

    var date: Date { clock.date(at: wall) }
}

/// A length such as `P1D` or `PT1H30M`. Days are kept apart because a day isn't always 24 hours.
struct EventLength: Equatable {
    var days = 0
    var seconds = 0

    /// Rounded up.
    var wholeDays: Int { days + (seconds + 86_399) / 86_400 }

    init(days: Int = 0, seconds: Int = 0) { (self.days, self.seconds) = (days, seconds) }

    init?(_ text: String) {
        var digits = ""
        var isTime = false, hasUnit = false
        for character in text.uppercased().drop(while: { $0 == "+" }) {
            switch character {
            case "0"..."9": digits.append(character)
            case "P": continue
            case "T": isTime = true
            default:
                guard let number = Int(digits), number < 1_000_000 else { return nil } // Also refuses negative lengths.
                digits = ""
                hasUnit = true
                switch (character, isTime) {
                case ("W", false): days += number * 7
                case ("D", false): days += number
                case ("H", true): seconds += number * 3600
                case ("M", true): seconds += number * 60
                case ("S", true): seconds += number
                default: return nil
                }
            }
        }
        guard hasUnit, digits.isEmpty else { return nil }
    }
}

extension WallTime {
    /// Reads `20260131` or `20260131T093000`, with or without a final `Z`.
    init?(_ text: String) {
        let digits = Array(text.utf8)
        func number(_ range: Range<Int>) -> Int? {
            var result = 0
            for byte in digits[range] {
                guard (48...57).contains(byte) else { return nil }
                result = result * 10 + Int(byte - 48)
            }
            return result
        }
        guard digits.count >= 8, let year = number(0..<4), let month = number(4..<6), let day = number(6..<8),
              year >= 1, (1...12).contains(month), (1...CivilDate.daysIn(month: month, year: year)).contains(day) else { return nil }
        self.init(day: CivilDate(year: year, month: month, day: day).dayNumber)
        guard digits.count > 8 else { return }
        guard digits.count >= 15, digits[8] == UInt8(ascii: "T"), let hour = number(9..<11), let minute = number(11..<13),
              let second = number(13..<15), hour < 24, minute < 60, second <= 60 else { return nil }
        self.second = hour * 3600 + minute * 60 + min(second, 59)
    }
}
