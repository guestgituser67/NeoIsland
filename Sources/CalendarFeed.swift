import Foundation

/// One thing on the calendar: a single event, or one instance of a repeating one.
struct CalendarEvent: Equatable, Identifiable {
    var uid: String
    /// Which instance of a repeating event this is, by when it was first planned: `20260131` or
    /// `20260131T140000Z`. It stays the same if the instance is moved.
    var instance: String?
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var sequence = 0
    var meeting: MeetingLink?
    /// The calendar it came from.
    var source: UUID

    /// Includes the start, so an event that is moved counts as news.
    var id: String { "\(uid) \(instance ?? "") \(start.timeIntervalSince1970)" }
}

/// Works out which events in a calendar file fall within a stretch of time.
struct CalendarFeed {
    var events: [CalendarEvent] = []
    /// The file asked for more repeats than is reasonable, so some may be missing.
    var isIncomplete = false
    private var zone: TimeZone

    private static let maxEvents = 10_000

    /// - Parameters:
    ///   - zone: the Mac's time zone.
    ///   - owner: whose calendar this is, if known, to recognise invitations they declined.
    init(_ data: Data, window: DateInterval, zone: TimeZone, source: UUID, owner: String? = nil) throws {
        self.zone = zone
        let budget = WorkBudget(10_000_000)
        for calendar in try ICSParser.parse(data) {
            // A main Google calendar is named after its owner's address unless they rename it.
            let name = calendar.text("X-WR-CALNAME")
            var reader = Reader(calendar: calendar, window: window, zone: zone, source: source, budget: budget)
            reader.owner = (owner ?? name).flatMap(EmailAddress.init)
            events += reader.events()
        }
        events.sort { ($0.start, $0.title, $0.uid) < ($1.start, $1.title, $1.uid) }
        isIncomplete = budget.isExhausted || events.count > Self.maxEvents
        if events.count > Self.maxEvents { events.removeLast(events.count - Self.maxEvents) }
    }

    /// The same days in another time zone. Only whole-day events depend on where the Mac is.
    func moved(to new: TimeZone) -> CalendarFeed {
        var feed = self
        feed.zone = new
        feed.events = events.map { event in
            guard event.isAllDay else { return event }
            var event = event
            event.start = new.date(at: zone.wallTime(at: event.start))
            event.end = new.date(at: zone.wallTime(at: event.end))
            return event
        }
        return feed
    }

    /// The address in a private Google link: /calendar/ical/someone%40example.com/private-…/basic.ics
    /// Other calendars have ids there that look like addresses but aren't a person's.
    static func owner(ofGoogleLink link: URL) -> String? {
        guard let id = googleCalendarID(link), !id.lowercased().hasSuffix("calendar.google.com") else { return nil }
        return id
    }

    static func googleCalendarID(_ link: URL) -> String? {
        guard let host = link.host?.lowercased(), host == "calendar.google.com" || host == "www.google.com" else { return nil }
        let folders = link.pathComponents // Already percent-decoded.
        guard folders.count >= 6, folders[1] == "calendar", folders[2] == "ical", folders[3].contains("@") else { return nil }
        return folders[3]
    }
}

/// An email address reduced to what identifies the mailbox.
struct EmailAddress: Equatable {
    private let value: String

    init?(_ text: String) {
        var address = text.trimmingCharacters(in: .whitespaces).lowercased()
        if address.hasPrefix("mailto:") { address.removeFirst(7) }
        let halves = address.split(separator: "@")
        guard halves.count == 2, !address.contains(" ") else { return nil }
        // Gmail ignores dots, so invitations may spell the same address differently.
        let isGmail = halves[1] == "gmail.com" || halves[1] == "googlemail.com"
        value = isGmail ? halves[0].replacingOccurrences(of: ".", with: "") + "@gmail.com" : address
    }
}

/// Turns the VEVENT blocks of one calendar into events.
private struct Reader {
    let calendar: ICSComponent
    let window: DateInterval
    let source: UUID
    let budget: WorkBudget
    let zones: TimeZoneResolver
    /// The clock for times written without a zone.
    let floating: WallClock
    var owner: EmailAddress?

    init(calendar: ICSComponent, window: DateInterval, zone: TimeZone, source: UUID, budget: WorkBudget) {
        (self.calendar, self.window, self.source, self.budget) = (calendar, window, source, budget)
        zones = TimeZoneResolver(local: zone, calendar: calendar, window: window, budget: budget)
        floating = calendar.text("X-WR-TIMEZONE").flatMap(zones.clock) ?? zone
    }

    /// A VEVENT with its times worked out.
    private struct Block {
        let component: ICSComponent
        let start: EventTime
        let length: EventLength
        let sequence: Int
        let isCancelled: Bool
    }

    func events() -> [CalendarEvent] {
        var order: [String] = []
        var blocks: [String: [ICSComponent]] = [:]
        for (index, component) in calendar.children.enumerated() where component.name == "VEVENT" {
            let uid = component.text("UID") ?? "no-uid-\(index)"
            if blocks[uid] == nil { order.append(uid) }
            blocks[uid, default: []].append(component)
        }
        return order.flatMap { events(uid: $0, blocks[$0]!) }
    }

    private func events(uid: String, _ components: [ICSComponent]) -> [CalendarEvent] {
        var masters: [Block] = []
        var changes: [(original: EventTime, block: Block, appliesToLater: Bool)] = []
        for component in components {
            guard let block = block(component) else { continue }
            if let recurrence = component.first("RECURRENCE-ID") {
                guard let original = time(recurrence) else { continue }
                changes.append((original, block, recurrence.parameter("RANGE")?.uppercased() == "THISANDFUTURE"))
            } else {
                masters.append(block)
            }
        }
        // If a file has several versions of an event, the highest sequence number is the newest.
        let newest = masters.map(\.sequence).max()
        masters.removeAll { $0.sequence != newest }
        if !masters.isEmpty, masters.allSatisfy(\.isCancelled) { return [] }

        var singles: [String: (original: EventTime, block: Block)] = [:]
        for change in changes where !change.appliesToLater {
            let name = change.original.instanceName
            if let other = singles[name], other.block.sequence > change.block.sequence { continue }
            singles[name] = (change.original, change.block)
        }
        let changed = InstanceSet(singles.values.map(\.original))
        let later = changes.filter(\.appliesToLater).sorted { ($0.original.date, $0.block.sequence) < ($1.original.date, $1.block.sequence) }
            .map { LaterChange(original: $0.original, block: $0.block) }

        let isSeriesDeclined = masters.contains { isDeclined($0.component) }
        var details: [ObjectIdentifier: CalendarEvent?] = [:]
        var result: [CalendarEvent] = []

        /// What all instances of a block share, or nil if it was cancelled or declined.
        func shared(_ block: Block) -> CalendarEvent? {
            let id = ObjectIdentifier(block.component)
            if let known = details[id] { return known }
            let component = block.component
            // An instance without its own guest list has the same answer as the series.
            let isHidden = block.isCancelled || (component.first("ATTENDEE") == nil ? isSeriesDeclined : isDeclined(component))
            let event = isHidden ? nil : CalendarEvent(
                uid: uid, instance: nil, title: title(of: component), start: window.start, end: window.end,
                isAllDay: block.start.isAllDay, sequence: block.sequence, meeting: meeting(in: component), source: source)
            details[id] = .some(event)
            return event
        }

        func add(_ block: Block, at start: EventTime, original: EventTime, isRepeating: Bool = true) {
            let (startDate, endDate) = (start.date, end(of: block, from: start))
            guard startDate < window.end, endDate >= window.start, var event = shared(block) else { return }
            (event.start, event.end) = (startDate, endDate)
            event.instance = isRepeating ? original.instanceName : nil
            result.append(event)
        }

        for master in masters where !master.isCancelled {
            let isRepeating = master.component.first("RRULE") != nil || master.component.first("RDATE") != nil
            for original in originals(of: master, before: later) where !changed.contains(original) {
                if let change = later.last(where: { $0.original.date <= original.date }) {
                    add(change.block, at: change.moving(original), original: original)
                } else {
                    add(master, at: original, original: original, isRepeating: isRepeating)
                }
            }
        }
        for (original, block) in singles.values { add(block, at: block.start, original: original) }
        return result
    }

    // MARK: Repeats

    /// Instances of a series, each named by when it was planned: a moment, or just a day. Some
    /// apps name an instance of a timed event by its day, or the other way round.
    private struct InstanceSet {
        private var moments: Set<Date> = []
        private var days: Set<Int> = []
        private var wholeDays: Set<Int> = []

        init(_ times: [EventTime]) {
            for time in times {
                days.insert(time.wall.day)
                if time.isAllDay { wholeDays.insert(time.wall.day) } else { moments.insert(time.date) }
            }
        }

        func contains(_ planned: EventTime) -> Bool {
            if days.isEmpty { return false }
            return planned.isAllDay ? days.contains(planned.wall.day)
                : moments.contains(planned.date) || wholeDays.contains(planned.wall.day)
        }
    }

    /// A change to one instance and all that follow (RANGE=THISANDFUTURE).
    private struct LaterChange {
        let original: EventTime
        let block: Block

        private var shift: Int { block.start.wall.asUTC - originalWall(like: block.start).asUTC }

        /// How many days an instance may move or last, to know how far outside the window to look.
        var reach: Int { min(abs(shift) / 86_400 + 1, 400) + block.length.wholeDays }

        /// Later instances move by as much as this one did.
        func moving(_ planned: EventTime) -> EventTime {
            var moved = block.start
            let wall = planned.isAllDay || moved.isAllDay ? planned.wall : moved.clock.wallTime(at: planned.date)
            moved.wall = WallTime(asUTC: wall.asUTC + shift)
            return moved
        }

        private func originalWall(like other: EventTime) -> WallTime {
            original.isAllDay || other.isAllDay ? original.wall : other.clock.wallTime(at: original.date)
        }
    }

    /// When a series was planned to happen in the window, before any instances were changed.
    private func originals(of master: Block, before changes: [LaterChange]) -> [EventTime] {
        let component = master.component
        let clock = master.start.clock
        // Look wider than the window, for an event that is still going on or that moves into view.
        let reach = (changes.map(\.reach) + [master.length.wholeDays]).max()! + 2
        let earliest = WallTime(day: clock.wallTime(at: window.start).day - reach)
        let latest = WallTime(day: clock.wallTime(at: window.end).day + reach)

        var walls: Set<WallTime> = []
        let rules = component.all("RRULE")
        for rule in rules {
            // A rule we can't read still leaves the first event.
            walls.formUnion(RecurrenceRule(rule.value)?.times(from: master.start, earliest: earliest, latest: latest, budget: budget) ?? [master.start.wall])
        }
        if rules.isEmpty { walls.insert(master.start.wall) }

        for time in component.all("RDATE").flatMap(times) {
            walls.insert(master.start.isAllDay ? WallTime(day: time.wall.day) : clock.wallTime(at: time.date))
        }
        let excluded = InstanceSet(component.all("EXDATE").flatMap(times))
        return walls.filter { $0 >= earliest && $0 <= latest }.sorted()
            .map { EventTime(wall: $0, clock: clock, isAllDay: master.start.isAllDay) }
            .filter { !excluded.contains($0) }
    }

    // MARK: Reading one VEVENT

    private func block(_ component: ICSComponent) -> Block? {
        guard let start = component.first("DTSTART").flatMap(time) else { return nil }
        var length = EventLength(days: start.isAllDay ? 1 : 0)
        if let end = component.first("DTEND").flatMap(time) {
            length = start.isAllDay
                ? EventLength(days: max(end.wall.day - start.wall.day, 1))
                : EventLength(seconds: Int(max(end.date.timeIntervalSince(start.date), 0)))
        } else if let duration = component.first("DURATION").flatMap({ EventLength($0.value) }) {
            length = start.isAllDay ? EventLength(days: max(duration.days, 1)) : duration
        }
        return Block(component: component, start: start, length: length,
                     sequence: component.first("SEQUENCE").flatMap { Int($0.value) } ?? 0,
                     isCancelled: component.text("STATUS")?.uppercased() == "CANCELLED")
    }

    private func time(_ property: ICSProperty) -> EventTime? { times(property).first }

    /// Reads a date or time, or a list of them.
    private func times(_ property: ICSProperty) -> [EventTime] {
        property.value.split(separator: ",").compactMap { item in
            // RDATE may hold periods, "start/end". The event's usual length is close enough for those.
            let text = item.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            guard var wall = WallTime(text) else { return nil }
            if text.count == 8 || property.parameter("VALUE")?.uppercased() == "DATE" {
                wall.second = 0
                return EventTime(wall: wall, clock: zones.local, isAllDay: true)
            }
            let clock: WallClock = text.hasSuffix("Z") ? TimeZone.utc : property.parameter("TZID").flatMap(zones.clock) ?? floating
            return EventTime(wall: wall, clock: clock, isAllDay: false)
        }
    }

    private func end(of block: Block, from start: EventTime) -> Date {
        var wall = start.wall
        wall.day += block.length.days
        return start.clock.date(at: wall).addingTimeInterval(TimeInterval(block.length.seconds))
    }

    private func title(of component: ICSComponent) -> String {
        let words = component.text("SUMMARY")?.prefix(300).split(whereSeparator: \.isWhitespace) ?? []
        return words.isEmpty ? "No title" : words.joined(separator: " ")
    }

    private func isDeclined(_ component: ICSComponent) -> Bool {
        guard let owner else { return false }
        return component.all("ATTENDEE").contains { attendee in
            attendee.parameter("PARTSTAT")?.uppercased() == "DECLINED"
                && [attendee.value, attendee.parameter("EMAIL") ?? ""].contains { EmailAddress($0) == owner }
        }
    }

    /// What the organiser typed comes before the Meet link that Google adds by itself.
    private func meeting(in component: ICSComponent) -> MeetingLink? {
        for name in ["LOCATION", "URL", "X-GOOGLE-CONFERENCE", "CONFERENCE", "X-MICROSOFT-SKYPETEAMSMEETINGURL", "DESCRIPTION", "X-ALT-DESC"] {
            for property in component.all(name) {
                if let link = MeetingLink.first(in: property.text) { return link }
            }
        }
        return nil
    }
}

private extension EventTime {
    /// `20260131` or `20260131T140000Z`.
    var instanceName: String {
        let time = isAllDay ? wall : TimeZone.utc.wallTime(at: date)
        let day = CivilDate(dayNumber: time.day)
        let date = String(format: "%04d%02d%02d", day.year, day.month, day.day)
        return isAllDay ? date : date + String(format: "T%02d%02d%02dZ", time.second / 3600, time.second / 60 % 60, time.second % 60)
    }
}
