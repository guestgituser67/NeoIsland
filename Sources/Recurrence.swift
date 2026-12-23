import Foundation

/// Limits how much work one file may cause, because a rule such as "every second for ever" is
/// only one line long.
final class WorkBudget {
    private var left: Int
    private(set) var isExhausted = false

    init(_ amount: Int) { left = amount }

    func spend(_ amount: Int) -> Bool {
        if left < amount { isExhausted = true }
        left -= amount
        return !isExhausted
    }
}

/// An RRULE: daily, weekly, monthly or yearly, with every part people's calendars use.
struct RecurrenceRule {
    enum Frequency: String { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    /// `2TU` is the second Tuesday, `-1FR` the last Friday, and plain `MO` (ordinal 0) every Monday.
    struct Weekday { var ordinal: Int; var weekday: Int }

    var frequency: Frequency
    var interval = 1
    var count: Int?
    var until: String?
    var byDay: [Weekday] = []
    var byMonthDay: [Int] = []
    var byYearDay: [Int] = []
    var byMonth: [Int] = []
    var byPosition: [Int] = []
    var byHour: [Int] = []
    var byMinute: [Int] = []
    var bySecond: [Int] = []
    var weekStart = 1

    private static let weekdays = ["SU": 0, "MO": 1, "TU": 2, "WE": 3, "TH": 4, "FR": 5, "SA": 6]

    /// Returns nil for a rule that is broken or uses something we can't work out. Showing the first
    /// event alone is better than showing repeats on the wrong days.
    init?(_ text: String) {
        var parts: [String: String] = [:]
        for part in text.uppercased().split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2 else { return nil }
            parts[pair[0]] = pair[1]
        }
        guard let frequency = parts.removeValue(forKey: "FREQ").flatMap(Frequency.init) else { return nil }
        self.frequency = frequency

        for (key, value) in parts {
            func numbers(_ range: ClosedRange<Int>, allowsNegative: Bool = false) -> [Int]? {
                let list = value.split(separator: ",").map { Int($0) ?? .min }
                let areValid = list.allSatisfy { range.contains($0) || (allowsNegative && $0 > .min && range.contains(-$0)) }
                return list.isEmpty || !areValid ? nil : list
            }
            switch key {
            case "INTERVAL":
                guard let number = Int(value), number > 0 else { return nil }
                interval = min(number, 100_000)
            case "COUNT":
                guard let number = Int(value), number > 0 else { return nil }
                count = number
            case "UNTIL": until = value
            case "WKST":
                guard let day = Self.weekdays[value] else { return nil }
                weekStart = day
            case "BYDAY":
                for item in value.split(separator: ",") {
                    let ordinal = item.dropLast(2)
                    guard let day = Self.weekdays[String(item.suffix(2))],
                          let number = ordinal.isEmpty ? 0 : Int(ordinal), abs(number) <= 53 else { return nil }
                    byDay.append(Weekday(ordinal: number, weekday: day))
                }
            case "BYMONTHDAY": guard let list = numbers(1...31, allowsNegative: true) else { return nil }; byMonthDay = list
            case "BYYEARDAY": guard let list = numbers(1...366, allowsNegative: true) else { return nil }; byYearDay = list
            case "BYSETPOS": guard let list = numbers(1...366, allowsNegative: true) else { return nil }; byPosition = list
            case "BYMONTH": guard let list = numbers(1...12) else { return nil }; byMonth = list
            case "BYHOUR": guard let list = numbers(0...23) else { return nil }; byHour = list
            case "BYMINUTE": guard let list = numbers(0...59) else { return nil }; byMinute = list
            case "BYSECOND": guard let list = numbers(0...59) else { return nil }; bySecond = list
            default:
                if key.hasPrefix("X-") { continue }
                return nil // BYWEEKNO, RSCALE and anything newer.
            }
        }
        let allowsOrdinals = frequency == .monthly || frequency == .yearly
        if !allowsOrdinals, byDay.contains(where: { $0.ordinal != 0 }) { return nil }
        if !byYearDay.isEmpty, frequency != .yearly { return nil }
    }

    /// The times this rule produces from `earliest` to `latest`, with `start` always the first.
    /// Everything happens on the wall clock, so a 9:00 meeting stays at 9:00 when the clocks change.
    func times(from start: EventTime, earliest: WallTime, latest: WallTime, budget: WorkBudget) -> [WallTime] {
        guard let isWithinLimit = limit(for: start) else { return start.wall >= earliest && start.wall <= latest ? [start.wall] : [] }
        let timesOfDay = timesOfDay(default: start.wall.second)
        // Counting has to begin at the beginning. Otherwise, skip straight to the part we need.
        var period = count == nil ? max(0, firstPeriod(reaching: earliest.day - 1, from: start.wall.day)) : 0
        var produced = 0
        var result: [WallTime] = []

        func add(_ time: WallTime) -> Bool {
            if let count, produced >= count { return false }
            guard time <= latest, isWithinLimit(time) else { return false }
            produced += 1
            guard time >= earliest else { return true }
            result.append(time)
            return budget.spend(100) // Each result costs far more to turn into an event than to find.
        }
        guard add(start.wall) else { return result }

        while true {
            let (firstDay, days) = candidates(in: period, from: start.wall.day)
            guard firstDay <= latest.day, budget.spend(1 + days.count * timesOfDay.count) else { return result }
            var times = days.flatMap { day in timesOfDay.map { WallTime(day: day, second: $0) } }
            if !byPosition.isEmpty {
                let positions = Set(byPosition.map { $0 > 0 ? $0 - 1 : times.count + $0 })
                times = times.enumerated().filter { positions.contains($0.offset) }.map(\.element)
            }
            for time in times where time > start.wall {
                guard add(time) else { return result }
            }
            period += 1
        }
    }

    // MARK: Pieces

    private func timesOfDay(default second: Int) -> [Int] {
        func sorted(_ list: [Int], or fallback: Int) -> [Int] { list.isEmpty ? [fallback] : Set(list).sorted() }
        return sorted(byHour, or: second / 3600).flatMap { hour in
            sorted(byMinute, or: second / 60 % 60).flatMap { minute in
                sorted(bySecond, or: second % 60).map { hour * 3600 + minute * 60 + $0 }
            }
        }
    }

    /// A test for "not after UNTIL", or nil if UNTIL can't be read.
    private func limit(for start: EventTime) -> ((WallTime) -> Bool)? {
        guard let until else { return { _ in true } }
        guard let last = WallTime(until) else { return nil }
        let isDate = !until.contains("T"), isUTC = until.hasSuffix("Z")
        if start.isAllDay || isDate {
            // Some apps write the last day of an all-day event as a moment in UTC.
            let isMoment = isUTC && last.second != 0
            let lastDay = isMoment ? start.clock.wallTime(at: TimeZone.utc.date(at: last)).day : last.day
            return { $0.day <= lastDay }
        }
        guard isUTC else { return { $0 <= last } }
        let moment = TimeZone.utc.date(at: last)
        // Working out the exact moment is slow, and is only in doubt near the end.
        return { [clock = start.clock] time in
            if abs(time.day - last.day) > 2 { return time < last }
            return clock.date(at: time) <= moment
        }
    }

    private func firstPeriod(reaching day: Int, from start: Int) -> Int {
        guard day > start else { return 0 }
        let (a, b) = (CivilDate(dayNumber: start), CivilDate(dayNumber: day))
        switch frequency {
        case .daily: return (day - start) / interval
        case .weekly: return (day - startOfWeek(start)) / (7 * interval)
        case .monthly: return ((b.year - a.year) * 12 + b.month - a.month) / interval
        case .yearly: return (b.year - a.year) / interval
        }
    }

    private func startOfWeek(_ day: Int) -> Int { day - (CivilDate.weekday(ofDay: day) - weekStart + 7) % 7 }

    /// The days the rule picks in one day, week, month or year, and where that period begins.
    private func candidates(in period: Int, from start: Int) -> (firstDay: Int, days: [Int]) {
        let first = CivilDate(dayNumber: start)
        switch frequency {
        case .daily:
            let day = start + period * interval
            return (day, matches(day, checksWeekday: true) ? [day] : [])
        case .weekly:
            let week = startOfWeek(start) + period * interval * 7
            let weekdays = byDay.isEmpty ? [CivilDate.weekday(ofDay: start)] : byDay.map(\.weekday)
            let offsets = Set(weekdays.map { ($0 - weekStart + 7) % 7 }).sorted()
            return (week, offsets.map { week + $0 }.filter { matches($0, checksWeekday: false) })
        case .monthly:
            let index = first.year * 12 + first.month - 1 + period * interval
            let (year, month) = (index / 12, index % 12 + 1)
            let days = byMonth.isEmpty || byMonth.contains(month) ? self.days(inMonth: month, of: year, defaultDay: first.day) : []
            return (CivilDate(year: year, month: month, day: 1).dayNumber, days)
        case .yearly:
            let year = first.year + period * interval
            return (CivilDate(year: year, month: 1, day: 1).dayNumber, days(inYear: year, first: first))
        }
    }

    /// The parts of a daily or weekly rule that only remove days.
    private func matches(_ day: Int, checksWeekday: Bool) -> Bool {
        if checksWeekday, !byDay.isEmpty, !byDay.contains(where: { $0.weekday == CivilDate.weekday(ofDay: day) }) { return false }
        guard !byMonth.isEmpty || !byMonthDay.isEmpty else { return true }
        let date = CivilDate(dayNumber: day)
        if !byMonth.isEmpty, !byMonth.contains(date.month) { return false }
        let length = CivilDate.daysIn(month: date.month, year: date.year)
        return byMonthDay.isEmpty || byMonthDay.contains(date.day) || byMonthDay.contains(date.day - length - 1)
    }

    private func days(inMonth month: Int, of year: Int, defaultDay: Int) -> [Int] {
        let first = CivilDate(year: year, month: month, day: 1).dayNumber
        let length = CivilDate.daysIn(month: month, year: year)
        if byMonthDay.isEmpty {
            if !byDay.isEmpty { return weekdays(first: first, length: length) }
            return defaultDay <= length ? [first + defaultDay - 1] : []
        }
        let days = Set(byMonthDay.map { $0 > 0 ? $0 : length + 1 + $0 }.filter { (1...length).contains($0) })
        return onListedWeekdays(days.sorted().map { first + $0 - 1 })
    }

    private func days(inYear year: Int, first start: CivilDate) -> [Int] {
        let first = CivilDate(year: year, month: 1, day: 1).dayNumber
        let length = CivilDate(year: year + 1, month: 1, day: 1).dayNumber - first
        if !byYearDay.isEmpty {
            let days = Set(byYearDay.map { $0 > 0 ? $0 : length + 1 + $0 }.filter { (1...length).contains($0) })
            return onListedWeekdays(days.sorted().map { first + $0 - 1 })
                .filter { byMonth.isEmpty || byMonth.contains(CivilDate(dayNumber: $0).month) }
        }
        if byMonth.isEmpty, byMonthDay.isEmpty, !byDay.isEmpty { return weekdays(first: first, length: length) }
        let months = !byMonth.isEmpty ? Set(byMonth).sorted() : byMonthDay.isEmpty ? [start.month] : Array(1...12)
        return months.flatMap { days(inMonth: $0, of: year, defaultDay: start.day) }
    }

    private func onListedWeekdays(_ days: [Int]) -> [Int] {
        byDay.isEmpty ? days : days.filter { day in byDay.contains { $0.weekday == CivilDate.weekday(ofDay: day) } }
    }

    /// Weekdays within a month or a year, such as every Monday or the last Friday.
    private func weekdays(first: Int, length: Int) -> [Int] {
        var days: Set<Int> = []
        for rule in byDay {
            let firstMatch = first + (rule.weekday - CivilDate.weekday(ofDay: first) + 7) % 7
            let matches = Array(stride(from: firstMatch, to: first + length, by: 7))
            if rule.ordinal == 0 {
                days.formUnion(matches)
            } else {
                let index = rule.ordinal > 0 ? rule.ordinal - 1 : matches.count + rule.ordinal
                if matches.indices.contains(index) { days.insert(matches[index]) }
            }
        }
        return days.sorted()
    }
}
