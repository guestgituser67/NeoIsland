@testable import NeoIslandCore
import AppKit
import Security

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}
func check<T: Equatable>(_ name: String, _ got: T, _ expected: T) {
    check(name, got == expected)
    if got != expected { print("     got     ", got, "\n     expected", expected) }
}

// All data here is made up.
let newYork = TimeZone(identifier: "America/New_York")!
let work = UUID(), home = UUID()

func date(_ text: String, _ zone: TimeZone = newYork) -> Date { zone.date(at: WallTime(text)!) }
func ics(_ lines: String, header: String = "") -> Data {
    Data(("BEGIN:VCALENDAR\nVERSION:2.0\n" + (header.isEmpty ? "" : header + "\n") + lines + "\nEND:VCALENDAR\n")
        .replacingOccurrences(of: "\n", with: "\r\n").utf8)
}
func event(_ lines: String, uid: String = "1@example.com") -> String { "BEGIN:VEVENT\nUID:\(uid)\n\(lines)\nEND:VEVENT" }

/// Reads made-up events for a stretch of days in New York.
func read(_ data: Data, _ from: String, _ to: String, zone: TimeZone = newYork, owner: String? = nil) -> [CalendarEvent] {
    let window = DateInterval(start: date(from, zone), end: date(to, zone))
    return try! CalendarFeed(data, window: window, zone: zone, source: work, owner: owner).events
}
/// Their starts as New York wall times, such as "0105T0900".
func starts(_ events: [CalendarEvent], _ zone: TimeZone = newYork) -> [String] {
    events.map { event in
        let wall = zone.wallTime(at: event.start), day = CivilDate(dayNumber: wall.day)
        let text = String(format: "%02d%02d", day.month, day.day)
        return event.isAllDay ? text : text + String(format: "T%02d%02d", wall.second / 3600, wall.second / 60 % 60)
    }
}

// MARK: Reading the file
do {
    let folded = Data("\u{FEFF}BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:1\r\nDTSTART:20260105T150000Z\r\nSUMMARY:Caf".utf8) + Data([0xC3])
        + Data("\r\n ".utf8) + Data([0xA9]) + Data(" pl\r\n\tan\\, part 1\\; a\\\\b\\nnext\r\nEND:VEVENT\r\nEND:VCALENDAR".utf8)
    let component = try! ICSParser.parse(folded)[0].children[0]
    check("a fold inside a multi-byte letter is undone, and text is unescaped", component.text("SUMMARY"), "Café plan, part 1; a\\b\nnext")

    let property = ICSProperty(line: Array("ATTENDEE;CN=\"Doe, Jane: \"\"VP\"\";x\";ROLE=REQ,OPT;PARTSTAT=declined:mailto:jane@example.com".utf8))!
    check("quoted parameters may hold separators", property.parameter("CN"), "Doe, Jane: VP;x")
    check("parameters are lists", property.parameters["ROLE"], ["REQ", "OPT"])
    check("the value starts at the first unquoted colon", property.value, "mailto:jane@example.com")

    check("bare line feeds work", read(Data(String(decoding: ics(event("DTSTART:20260105T150000Z")), as: UTF8.self).replacingOccurrences(of: "\r", with: "").utf8), "20260101", "20260201").count, 1)
    func isRefused(_ text: String) -> Bool { (try? ICSParser.parse(Data(text.utf8))) == nil }
    check("a web page is refused", isRefused("<!doctype html><html>BEGIN:VEVENT</html>"))
    check("an empty file is refused", isRefused(""))
    check("a file cut off halfway is refused", isRefused("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:1\nEND:VEVENT\nBEGIN:VEV"))
    check("an empty calendar is fine", read(ics("X-A:1"), "20260101", "20260201").count, 0)
    let alarm = "BEGIN:VALARM\nTRIGGER:-PT5M\nDESCRIPTION:https://zoom.us/j/1\nDTSTART:19990101\nEND:VALARM"
    let withAlarm = read(ics("BEGIN:VTODO\nUID:t\nEND:VTODO\n" + event("DTSTART:20260105T150000Z\n\(alarm)\nSUMMARY:After")), "20260101", "20260201")
    check("alarms and to-dos are skipped", withAlarm.map(\.title) == ["After"] && withAlarm[0].meeting == nil)
    let deep = String(repeating: "BEGIN:VEVENT\n", count: 200_000) + String(repeating: "END:VEVENT\n", count: 200_000)
    check("deep nesting is harmless", read(ics(deep), "20260101", "20260201").count, 0)
    check("invalid text doesn't stop the rest", read(ics(event("DTSTART:20260105T150000Z")) .replacing(Data("DTSTART".utf8), with: Data([0xFF, 0x0D, 0x0A]) + Data("DTSTART".utf8)), "20260101", "20260201").count, 1)
}

// MARK: Dates and times
do {
    check("day numbers round trip", stride(from: -800_000, to: 800_000, by: 97).allSatisfy { CivilDate(dayNumber: $0).dayNumber == $0 })
    check("1 January 1970 is day 0, a Thursday", CivilDate(year: 1970, month: 1, day: 1).dayNumber == 0 && CivilDate.weekday(ofDay: 0) == 4)
    check("impossible dates are refused", ["20260230", "20261301", "2026010", "20260101T250000", "20260101X000000", "abcd0101", "20250229"].allSatisfy { WallTime($0) == nil })
    check("a skipped time uses the offset from before", date("20260308T023000"), Date(timeIntervalSince1970: 1_772_955_000)) // 07:30Z
    check("a time that happens twice means the first", date("20261101T013000"), Date(timeIntervalSince1970: 1_793_511_000)) // 05:30Z
    check("lengths", [EventLength("P1W2DT3H4M5S"), EventLength("PT90M"), EventLength("P1D")], [EventLength(days: 9, seconds: 11_045), EventLength(seconds: 5400), EventLength(days: 1)])
    check("broken lengths are refused", ["", "P", "PT", "-PT5M", "P1H", "PT5", "P99999999999999999999D"].allSatisfy { EventLength($0) == nil })

    func one(_ lines: String, header: String = "", zone: TimeZone = newYork) -> CalendarEvent? {
        read(ics(event(lines), header: header), "20260101", "20260201", zone: zone).first
    }
    check("UTC", starts([one("DTSTART:20260105T150000Z")!]), ["0105T1000"])
    check("a named time zone", starts([one("DTSTART;TZID=Europe/London:20260105T150000")!]), ["0105T1000"])
    check("a time without a zone is local", starts([one("DTSTART:20260105T150000")!]), ["0105T1500"])
    check("or in the calendar's own zone", starts([one("DTSTART:20260105T150000", header: "X-WR-TIMEZONE:Europe/London")!]), ["0105T1000"])
    check("Windows' names", starts([one("DTSTART;TZID=\"W. Europe Standard Time\":20260105T150000")!]), ["0105T0900"])
    check("prefixed names", starts([one("DTSTART;TZID=/mozilla.org/20050126_1/Europe/Berlin:20260105T150000")!]), ["0105T0900"])
    check("three-part names", TimeZoneResolver.systemTimeZone("/x.org/1/America/Argentina/Salta")?.identifier, "America/Argentina/Salta")
    let day = one("DTSTART;VALUE=DATE:20260105\nDTEND;VALUE=DATE:20260107")!
    check("whole days start at local midnight", day.isAllDay && day.start == date("20260105") && day.end == date("20260107"))
    check("whole days ignore the calendar's zone", one("DTSTART;VALUE=DATE:20260105", header: "X-WR-TIMEZONE:Asia/Tokyo")!.end, date("20260106"))
    check("a whole day is a day long, even as 23 hours", read(ics(event("DTSTART;VALUE=DATE:20260308")), "20260301", "20260401").first.map { $0.end.timeIntervalSince($0.start) }, 82_800)
    check("a length instead of an end", one("DTSTART:20260105T150000Z\nDURATION:PT45M").map { $0.end.timeIntervalSince($0.start) }, 2700)
    check("no end means no length", one("DTSTART:20260105T150000Z").map { $0.end == $0.start }, true)
    check("an end before the start is ignored", one("DTSTART:20260105T150000Z\nDTEND:20260105T140000Z").map { $0.end == $0.start }, true)
    check("an event that began earlier and is still going counts", read(ics(event("DTSTART:20260101T000000Z\nDTEND:20260110T000000Z")), "20260105", "20260106").count, 1)
    check("one that is over doesn't", read(ics(event("DTSTART:20260101T000000Z\nDTEND:20260104T000000Z")), "20260105", "20260106").count, 0)

    // A zone only this file knows, with Outlook's habit of starting in 1601.
    let custom = """
    BEGIN:VTIMEZONE
    TZID:Our Office
    BEGIN:STANDARD
    DTSTART:16010101T020000
    TZOFFSETFROM:-0400
    TZOFFSETTO:-0500
    RRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=1SU;BYMONTH=11
    END:STANDARD
    BEGIN:DAYLIGHT
    DTSTART:16010101T020000
    TZOFFSETFROM:-0500
    TZOFFSETTO:-0400
    RRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=2SU;BYMONTH=3
    END:DAYLIGHT
    END:VTIMEZONE
    """
    let weekly = read(ics(custom + "\n" + event("DTSTART;TZID=Our Office:20260301T090000\nRRULE:FREQ=WEEKLY")), "20260301", "20260401")
    check("a zone defined in the file keeps 9:00 across the clock change", starts(weekly), ["0301T0900", "0308T0900", "0315T0900", "0322T0900", "0329T0900"])
    let autumn = read(ics(custom + "\n" + event("DTSTART;TZID=Our Office:20261025T090000\nRRULE:FREQ=WEEKLY")), "20261025", "20261110")
    check("and in the autumn", starts(autumn), ["1025T0900", "1101T0900", "1108T0900"])
    check("a zone nobody knows falls back to local time", starts(read(ics(event("DTSTART;TZID=Nowhere:20260105T090000")), "20260101", "20260201")), ["0105T0900"])
    let broken = "BEGIN:VTIMEZONE\nTZID:Bad\nBEGIN:STANDARD\nDTSTART:x\nEND:STANDARD\nEND:VTIMEZONE\n"
    check("so does a broken definition", starts(read(ics(broken + event("DTSTART;TZID=Bad:20260105T090000")), "20260101", "20260201")), ["0105T0900"])
}

// MARK: Repeats. Most are the examples in RFC 5545, section 3.8.5.3.
do {
    func repeats(_ rule: String, start: String = "19970902T090000", _ from: String = "19970901", _ to: String = "19980101", extra: String = "") -> [String] {
        starts(read(ics(event("DTSTART;TZID=America/New_York:\(start)\nRRULE:\(rule)\(extra)")), from, to))
    }
    func at9(_ days: String...) -> [String] { days.joined(separator: " ").split(separator: " ").map { $0 + "T0900" } }

    check("daily, 10 times", repeats("FREQ=DAILY;COUNT=10"), at9("0902 0903 0904 0905 0906 0907 0908 0909 0910 0911"))
    check("daily until a date", repeats("FREQ=DAILY;UNTIL=19971224T000000Z").count, 113)
    check("every 10 days, 5 times", repeats("FREQ=DAILY;INTERVAL=10;COUNT=5"), at9("0902 0912 0922 1002 1012"))
    check("every day in January", repeats("FREQ=YEARLY;UNTIL=20000131T140000Z;BYMONTH=1;BYDAY=SU,MO,TU,WE,TH,FR,SA", start: "19980101T090000", "19980101", "20010101").count, 93)
    check("every other week, Tuesday and Thursday", repeats("FREQ=WEEKLY;INTERVAL=2;COUNT=8;WKST=SU;BYDAY=TU,TH"), at9("0902 0904 0916 0918 0930 1002 1014 1016"))
    check("the week's first day matters: Monday", repeats("FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=MO", start: "19970805T090000", "19970801"), at9("0805 0810 0819 0824"))
    check("the week's first day matters: Sunday", repeats("FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=SU", start: "19970805T090000", "19970801"), at9("0805 0817 0819 0831"))
    check("first Friday of the month", repeats("FREQ=MONTHLY;COUNT=4;BYDAY=1FR", start: "19970905T090000"), at9("0905 1003 1107 1205"))
    check("first and last Sunday every other month", repeats("FREQ=MONTHLY;INTERVAL=2;COUNT=10;BYDAY=1SU,-1SU", start: "19970907T090000", "19970901", "19980601"), at9("0907 0928 1102 1130 0104 0125 0301 0329 0503 0531"))
    check("second-to-last Monday", repeats("FREQ=MONTHLY;COUNT=6;BYDAY=-2MO", start: "19970922T090000", "19970901", "19980601"), at9("0922 1020 1117 1222 0119 0216"))
    check("third-to-last day of the month", repeats("FREQ=MONTHLY;BYMONTHDAY=-3", start: "19970928T090000", "19970901", "19980301"), at9("0928 1029 1128 1229 0129 0226"))
    check("first and last day of the month", repeats("FREQ=MONTHLY;COUNT=5;BYMONTHDAY=1,-1", start: "19970930T090000"), at9("0930 1001 1031 1101 1130"))
    check("every Tuesday, every other month", repeats("FREQ=MONTHLY;INTERVAL=2;BYDAY=TU", "19970901", "19971201"), at9("0902 0909 0916 0923 0930 1104 1111 1118 1125"))
    check("June and July every year", repeats("FREQ=YEARLY;COUNT=4;BYMONTH=6,7", start: "19970610T090000", "19970601", "19990101"), at9("0610 0710 0610 0710"))
    check("1st, 100th and 200th day of every third year", repeats("FREQ=YEARLY;INTERVAL=3;COUNT=5;BYYEARDAY=1,100,200", start: "19970101T090000", "19970101", "20010101"), at9("0101 0410 0719 0101 0409"))
    check("20th Monday of the year", repeats("FREQ=YEARLY;BYDAY=20MO", start: "19970519T090000", "19970101", "20000101"), at9("0519 0518 0517"))
    check("every Thursday in March", repeats("FREQ=YEARLY;BYMONTH=3;BYDAY=TH", start: "19970313T090000", "19970301", "19980401"), at9("0313 0320 0327 0305 0312 0319 0326"))
    check("Friday the 13th", repeats("FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13", start: "19980213T090000", "19980201", "20001101"), at9("0213 0313 1113 0813 1013"))
    check("US election day", repeats("FREQ=YEARLY;INTERVAL=4;BYMONTH=11;BYDAY=TU;BYMONTHDAY=2,3,4,5,6,7,8", start: "19961105T090000", "19961101", "20041201"), at9("1105 1107 1102"))
    check("third Tuesday, Wednesday or Thursday", repeats("FREQ=MONTHLY;COUNT=3;BYDAY=TU,WE,TH;BYSETPOS=3", start: "19970904T090000"), at9("0904 1007 1106"))
    check("second-to-last weekday", repeats("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-2", start: "19970929T090000", "19970901", "19980401"), at9("0929 1030 1127 1230 0129 0226 0330"))
    check("months without a 30th are skipped", repeats("FREQ=MONTHLY;BYMONTHDAY=15,30;COUNT=5", start: "20070115T090000", "20070101", "20070601"), at9("0115 0130 0215 0315 0330"))
    check("the 31st skips short months", repeats("FREQ=MONTHLY", start: "20260131T090000", "20260101", "20260801"), at9("0131 0331 0531 0731"))
    check("29 February comes every four years", repeats("FREQ=YEARLY", start: "20240229T090000", "20240101", "20330101"), at9("0229 0229 0229"))
    check("several times a day", repeats("FREQ=DAILY;BYHOUR=9,14;BYMINUTE=0,30;COUNT=5"), ["0902T0900", "0902T0930", "0902T1400", "0902T1430", "0903T0900"])
    check("9:00 stays 9:00 when the clocks change", repeats("FREQ=DAILY", start: "20260306T090000", "20260306", "20260311"), at9("0306 0307 0308 0309 0310"))
    check("a repeat in a skipped hour moves forward for that day only", repeats("FREQ=DAILY", start: "20260307T023000", "20260307", "20260310"), ["0307T0230", "0308T0330", "0309T0230"])

    check("a last date includes that day", repeats("FREQ=DAILY;UNTIL=19970905"), at9("0902 0903 0904 0905"))
    check("a last moment in UTC is exact", repeats("FREQ=DAILY;UNTIL=19970905T130000Z") == at9("0902 0903 0904 0905") && repeats("FREQ=DAILY;UNTIL=19970905T125959Z") == at9("0902 0903 0904"))
    check("a last moment without a zone is local", repeats("FREQ=DAILY;UNTIL=19970904T090000"), at9("0902 0903 0904"))
    func wholeDays(_ until: String, _ zone: TimeZone) -> [String] {
        starts(read(ics(event("DTSTART;VALUE=DATE:20260105\nRRULE:FREQ=DAILY;UNTIL=\(until)")), "20260101", "20260201", zone: zone), zone)
    }
    let berlin = TimeZone(identifier: "Europe/Berlin")!
    check("whole days with every way of writing the last one",
          [wholeDays("20260107", newYork), wholeDays("20260107T000000Z", newYork), wholeDays("20260107T050000Z", newYork), wholeDays("20260106T230000Z", berlin)],
          Array(repeating: ["0105", "0106", "0107"], count: 4))

    check("skipping ahead gives the same answer as counting from the start", ["DAILY;INTERVAL=3", "WEEKLY;INTERVAL=2;BYDAY=MO,SA;WKST=SU", "MONTHLY;INTERVAL=5;BYDAY=-1WE", "YEARLY;INTERVAL=5;BYMONTH=1,7", "MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"].allSatisfy {
        let skipping = repeats("FREQ=\($0)", start: "19710106T090000", "20260101", "20270101")
        return !skipping.isEmpty && skipping == repeats("FREQ=\($0);COUNT=999999", start: "19710106T090000", "20260101", "20270101")
    })
    check("a rule we can't read leaves the first event", ["FREQ=HOURLY", "FREQ=YEARLY;BYWEEKNO=20", "FREQ=DAILY;INTERVAL=0", "FREQ=DAILY;COUNT=-1", "FREQ=WEEKLY;BYDAY=XX", "nonsense", "FREQ=DAILY;UNTIL=soon", "FREQ=WEEKLY;BYDAY=2MO"].allSatisfy { repeats($0) == at9("0902") })

    let extras = "\nEXDATE;TZID=America/New_York:19970903T090000,19970904T090000\nEXDATE:19970905T130000Z\nEXDATE;VALUE=DATE:19970906\nRDATE;TZID=America/New_York:19970902T150000\nRDATE;VALUE=PERIOD:19970902T200000Z/PT1H"
    check("extra and removed dates", repeats("FREQ=DAILY;COUNT=6", extra: extras), ["0902T0900", "0902T1500", "0902T1600", "0907T0900"])
    check("extra dates without a rule", starts(read(ics(event("DTSTART:20260105T150000Z\nRDATE:20260107T150000Z,20260106T150000Z")), "20260101", "20260201")), ["0105T1000", "0106T1000", "0107T1000"])
}

// MARK: Changed, cancelled and declined events
do {
    let series = "DTSTART;TZID=America/New_York:20260105T090000\nDTEND;TZID=America/New_York:20260105T093000\nSUMMARY:Stand-up"
    let master = event(series + "\nRRULE:FREQ=WEEKLY;COUNT=5")
    func change(_ day: String, _ lines: String, range: String = "") -> String {
        event("RECURRENCE-ID;TZID=America/New_York\(range):\(day)T090000\n\(lines)")
    }
    let all = ["0105T0900", "0112T0900", "0119T0900", "0126T0900", "0202T0900"]
    func see(_ parts: String..., owner: String? = nil) -> [CalendarEvent] {
        read(ics(parts.joined(separator: "\n")), "20260101", "20260301", owner: owner)
    }
    check("the series alone", starts(see(master)), all)
    let moved = change("20260112", "DTSTART;TZID=America/New_York:20260113T140000\nDTEND;TZID=America/New_York:20260113T150000\nSUMMARY:Moved")
    check("one instance moved, whichever comes first in the file", starts(see(master, moved)) == ["0105T0900", "0113T1400", "0119T0900", "0126T0900", "0202T0900"] && see(moved, master) == see(master, moved))
    check("its planned time still names it", see(master, moved)[1].instance, "20260112T140000Z")
    check("a change named in UTC", starts(see(master, event("RECURRENCE-ID:20260112T140000Z\nDTSTART:20260112T160000Z")))[1], "0112T1100")
    check("a change named by its day", starts(see(master, event("RECURRENCE-ID;VALUE=DATE:20260112\nDTSTART:20260112T160000Z")))[1], "0112T1100")
    check("one instance cancelled", starts(see(master, change("20260119", "DTSTART;TZID=America/New_York:20260119T090000\nSTATUS:CANCELLED"))), ["0105T0900", "0112T0900", "0126T0900", "0202T0900"])
    check("the whole series cancelled, with its changes", see(event(series + "\nRRULE:FREQ=WEEKLY\nSTATUS:cancelled"), moved).count, 0)
    check("invited to one instance only", starts(see(moved)), ["0113T1400"])
    check("the newest version of a change wins", starts(see(master, change("20260112", "SEQUENCE:3\nDTSTART:20260112T170000Z"), change("20260112", "SEQUENCE:2\nDTSTART:20260112T180000Z")))[1], "0112T1200")
    check("the newest version of an event wins", starts(see(event("DTSTART:20260105T150000Z\nSEQUENCE:1"), event("DTSTART:20260106T150000Z\nSEQUENCE:2"))), ["0106T1000"])
    check("different events that share an id are all kept", see(event("DTSTART:20260105T150000Z\nSUMMARY:A"), event("DTSTART:20260106T150000Z\nSUMMARY:B")).count, 2)
    check("this and later instances moved", starts(see(master, change("20260119", "DTSTART;TZID=America/New_York:20260120T100000", range: ";RANGE=THISANDFUTURE"))), ["0105T0900", "0112T0900", "0120T1000", "0127T1000", "0203T1000"])
    check("this and later instances cancelled", starts(see(master, change("20260119", "DTSTART;TZID=America/New_York:20260119T090000\nSTATUS:CANCELLED", range: ";RANGE=THISANDFUTURE"))), ["0105T0900", "0112T0900"])
    let farMove = change("20260105", "DTSTART;TZID=America/New_York:20260304T090000", range: ";RANGE=THISANDFUTURE")
    check("instances moved into view from far away", starts(read(ics(event(series + "\nRRULE:FREQ=WEEKLY") + "\n" + farMove), "20260304", "20260312")), ["0304T0900", "0311T0900"])

    let me = "ATTENDEE;PARTSTAT=DECLINED:mailto:Me@Example.com", others = "ATTENDEE;PARTSTAT=DECLINED:mailto:you@example.com"
    let accepted = "ATTENDEE;PARTSTAT=ACCEPTED:mailto:me@example.com"
    let invite = event(series + "\nRRULE:FREQ=WEEKLY;COUNT=5\n" + me + "\n" + others)
    check("a declined series is hidden", see(invite, owner: "me@example.com").count, 0)
    check("but not if we can't tell who declined", see(invite).count, 5)
    check("nor if somebody else declined", see(event(series + "\n" + others), owner: "me@example.com").count, 1)
    check("a calendar named after its owner tells us too", read(ics(invite, header: "X-WR-CALNAME:me@example.com"), "20260101", "20260301").count, 0)
    check("one declined instance", starts(see(event(series + "\nRRULE:FREQ=WEEKLY;COUNT=2\n" + accepted), change("20260112", "DTSTART:20260112T140000Z\n" + me), owner: "me@example.com")), ["0105T0900"])
    check("one accepted instance of a declined series", starts(see(invite, change("20260112", "DTSTART:20260112T140000Z\n" + accepted), owner: "me@example.com")), ["0112T0900"])
    check("a changed instance without guests follows the series", see(invite, change("20260112", "DTSTART:20260112T150000Z"), owner: "me@example.com").count, 0)
    check("Gmail addresses ignore dots", EmailAddress("Jane.Doe@gmail.com") == EmailAddress("mailto:janedoe@googlemail.com") && EmailAddress("a.b@example.com") != EmailAddress("ab@example.com"))
    let link = URL(string: "https://calendar.google.com/calendar/ical/me%40example.com/private-0000/basic.ics")!
    check("a private Google link names the owner", CalendarFeed.owner(ofGoogleLink: link), "me@example.com")
    check("a shared calendar's id isn't a person", CalendarFeed.owner(ofGoogleLink: URL(string: "https://calendar.google.com/calendar/ical/abc%40group.calendar.google.com/private-0000/basic.ics")!), nil)
    check("nor is an address on another website", CalendarFeed.owner(ofGoogleLink: URL(string: "https://example.com/calendar/ical/me%40example.com/private-0000/basic.ics")!), nil)
    check("titles are tidied", see(event("DTSTART:20260105T150000Z\nSUMMARY:  Two\\n lines "), event("DTSTART:20260106T150000Z\nSUMMARY:", uid: "2")).map(\.title), ["Two lines", "No title"])
}

// MARK: Several calendars
do {
    func make(_ uid: String, _ title: String, _ start: String, minutes: Double = 30, allDay: Bool = false, from: UUID = work, sequence: Int = 0, link: String? = nil, instance: String? = nil) -> CalendarEvent {
        CalendarEvent(uid: uid, instance: instance, title: title, start: date(start), end: date(start).addingTimeInterval(minutes * 60), isAllDay: allDay,
                      sequence: sequence, meeting: link.flatMap(MeetingLink.init), source: from)
    }
    let zoom = "https://example.zoom.us/j/123", meet = "https://meet.google.com/abc-defg-hij"
    func titles(_ a: [CalendarEvent], _ b: [CalendarEvent]) -> [String] { CalendarAgenda([a, b]).events.map(\.title) }

    check("the same event in two calendars shows once", titles([make("1", "Lunch", "20260105T120000")], [make("1", "Lunch", "20260105T120000", from: home)]), ["Lunch"])
    let copies = CalendarAgenda([[make("1", "Team Lunch", "20260105T120000")], [make("2", "team lunch", "20260105T120000", from: home, link: zoom)]]).events
    check("so does a copy with another id, and the Join link is kept", copies.count == 1 && copies[0].source == work && copies[0].meeting?.service == .zoom)
    check("a newer version from another calendar wins", CalendarAgenda([[make("1", "Lunch", "20260105T120000")], [make("1", "Lunch", "20260105T130000", from: home, sequence: 1)]]).events.map(\.start), [date("20260105T130000")])
    check("instances of a series stay apart", titles([make("1", "Gym", "20260105T070000", instance: "a"), make("1", "Gym", "20260106T070000", instance: "b")], []).count, 2)
    check("same name and time but different calls are two events", titles([make("1", "1:1", "20260105T120000", link: zoom)], [make("2", "1:1", "20260105T120000", from: home, link: meet)]).count, 2)
    check("same name at another time is another event", titles([make("1", "Lunch", "20260105T120000")], [make("2", "Lunch", "20260106T120000", from: home)]).count, 2)
    check("events with one shared id in one calendar are kept", titles([make("x", "A", "20260105T120000"), make("x", "B", "20260106T120000")], []), ["A", "B"])

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = newYork
    let agenda = CalendarAgenda([[
        make("0", "Holiday", "20260105", minutes: 1440, allDay: true), make("1", "Early", "20260105T080000"), make("2", "Workshop", "20260105T090000", minutes: 120),
        make("3", "Call", "20260105T100000"), make("4", "Late", "20260105T160000"), make("5", "Trip", "20260107", minutes: 1440 * 3, allDay: true), make("6", "Dentist", "20260109T100000")]])
    func shown(_ now: String) -> [String] { agenda.upcoming(at: date(now), calendar: calendar).map(\.title) }
    check("before the first event", shown("20260105T070000"), ["Early"])
    check("current and next", shown("20260105T081500"), ["Early", "Workshop"])
    check("past events are hidden, and the latest current one shows", shown("20260105T101500"), ["Call", "Late"])
    check("an event disappears the moment it ends", shown("20260105T103000"), ["Workshop", "Late"])
    check("a whole day shows when nothing timed is near", shown("20260105T170000"), ["Holiday"])
    check("a whole day ahead", shown("20260106T090000"), ["Trip"])
    check("a long trip doesn't hide tomorrow's appointment", shown("20260108T110000"), ["Dentist"])
    check("nothing left", shown("20260110T110000"), [])
    check("pop-ups for the next ten minutes", agenda.startingSoon(at: date("20260105T075000")).map(\.title) == ["Early"] && agenda.startingSoon(at: date("20260105T074959")).isEmpty && agenda.startingSoon(at: date("20260105T080000")).isEmpty)
    check("no pop-up for whole days", agenda.startingSoon(at: date("20260104T235500")).isEmpty)
    func next(_ now: String) -> Date { agenda.nextChange(after: date(now), calendar: calendar) }
    check("the text changes on whole minutes before an event", next("20260105T074930") == date("20260105T075000") && next("20260105T075000") == date("20260105T075100"))
    check("and at midnight when nothing is near", next("20260106T090000"), date("20260107"))
    check("and when an event ends", next("20260109T101500"), date("20260109T103000"))

    let us = Locale(identifier: "en_US")
    func words(_ event: CalendarEvent, _ now: String) -> String {
        CalendarText.when(event, now: date(now), calendar: calendar, locale: us).replacingOccurrences(of: "\u{202F}", with: " ")
    }
    let call = make("1", "Call", "20260105T150000")
    check("countdown", ["20260105T145000", "20260105T145930", "20260105T125500", "20260105T130000", "20260105T150000"].map { words(call, $0) },
          ["In 10 min · 3:00 PM", "In 1 min · 3:00 PM", "In 2 h 5 min · 3:00 PM", "In 2 h · 3:00 PM", "Now, until 3:30 PM"])
    check("further away", ["20260104T120000", "20260102T120000", "20251220T120000"].map { words(call, $0) }, ["Tomorrow, 3:00 PM", "Monday, 3:00 PM", "Mon, Jan 5, 3:00 PM"])
    let trip = make("5", "Trip", "20260107", minutes: 1440 * 3, allDay: true)
    check("whole days", ["20260106T120000", "20260107T120000", "20260108T120000"].map { words(trip, $0) }, ["Tomorrow, all day", "Today, all day", "Today, all day"])
}

// MARK: Meeting links
do {
    func service(_ text: String) -> MeetingLink.Service? { MeetingLink.first(in: text)?.service }
    check("Zoom", ["https://zoom.us/j/123456789", "https://us02web.zoom.us/j/1?pwd=a.b", "https://example.zoom.us/my/jane", "HTTPS://Example.Zoom.US/j/1", "https://agency.zoomgov.com/j/1", "https://zoom.us:443/w/1"].allSatisfy { service($0) == .zoom })
    check("Meet", ["https://meet.google.com/abc-defg-hij", "https://meet.google.com/lookup/abcdef", "https://meet.google.com/abc-defg-hij?authuser=0"].allSatisfy { service($0) == .meet })
    check("Teams", ["https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d", "https://teams.live.com/meet/123?p=x", "https://teams.microsoft.com/meet/123?p=x", "https://gov.teams.microsoft.us/l/meetup-join/x"].allSatisfy { service($0) == .teams })
    let fakes = ["http://zoom.us/j/1", "https://zoom.us.evil.example/j/1", "https://evilzoom.us/j/1", "https://zoom.us@evil.example/j/1", "https://evil@zoom.us/j/1",
                 "https://user:pw@meet.google.com/abc-defg-hij", "https://zoom.us\\@evil.example/j/1", "https://evil.example/?u=https://zoom.us/j/1", "https://zoom.us:8443/j/1",
                 "https://zооm.us/j/1", "https://zoom.us./j/1", "https://meet.google.com.evil.example/abc-defg-hij", "https://teams.microsoft.com.evil.example/l/meetup-join/1",
                 "https://zoom.us%2eevil.example/j/1", "https://zoom.us%00.evil.example/j/1", "javascript:https://zoom.us", "https:///zoom.us/j/1", "https://zoom.us"]
    for fake in fakes { check("refuses \(fake)", MeetingLink.first(in: fake) == nil) }
    check("refuses pages that aren't calls", ["https://zoom.us/download", "https://support.zoom.us/hc/en-us", "https://zoom.us/u/abc", "https://meet.google.com/", "https://teams.microsoft.com/downloads", "https://teams.microsoft.com/l/channel/x"].allSatisfy { service($0) == nil })
    check("finds it in HTML", MeetingLink.first(in: "<a href=\"https://us02web.zoom.us/j/1?pwd=x&amp;from=y\">Join</a>")?.url.absoluteString, "https://us02web.zoom.us/j/1?pwd=x&from=y")
    check("leaves out punctuation", MeetingLink.first(in: "Join (https://meet.google.com/abc-defg-hij). See https://example.com.")?.url.absoluteString, "https://meet.google.com/abc-defg-hij")
    check("skips other links first", service("Agenda: https://example.com/a\nhttps://teams.live.com/meet/1"), .teams)
    check("looks inside Outlook's safe links", MeetingLink.first(in: "https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fzoom.us%2Fj%2F1&data=x")?.url.absoluteString, "https://zoom.us/j/1")
    check("and distrusts those too", service("https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fzoom.us.evil.example%2Fj%2F1") == nil && service("https://safelinks.protection.outlook.com.evil.example/?url=https%3A%2F%2Fzoom.us%2Fj%2F1") == nil)
    func meeting(_ lines: String) -> MeetingLink.Service? { read(ics(event("DTSTART:20260105T150000Z\n" + lines)), "20260101", "20260201")[0].meeting?.service }
    check("every place a link can be", ["LOCATION:", "URL:", "X-GOOGLE-CONFERENCE:", "CONFERENCE;VALUE=URI;FEATURE=VIDEO:", "DESCRIPTION:Hi\\n"].allSatisfy { meeting($0 + "https://zoom.us/j/1") == .zoom })
    check("a typed Zoom link beats Google's automatic Meet link", meeting("X-GOOGLE-CONFERENCE:https://meet.google.com/abc-defg-hij\nLOCATION:https://zoom.us/j/1"), .zoom)
    check("a phone number isn't a video call", meeting("CONFERENCE;VALUE=URI;FEATURE=PHONE:tel:+1-555-0100"), nil)
}

// MARK: Downloading, without the internet
final class FakeWeb: URLProtocol {
    struct Answer { var status = 200; var body = Data(); var headers: [String: String] = [:]; var error: URLError.Code?; var repeats = 1 }
    static var answers: [String: Answer] = [:]
    static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let answer = Self.answers[request.url!.path] ?? Answer(status: 404)
        if let code = answer.error { client?.urlProtocol(self, didFailWithError: URLError(code)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        if let target = answer.headers["Location"].flatMap(URL.init) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        for _ in 0..<answer.repeats { client?.urlProtocol(self, didLoad: answer.body) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
func waitUntil(_ limit: TimeInterval = 5, _ done: () -> Bool) {
    let end = Date().addingTimeInterval(limit)
    while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}
do {
    check("webcal becomes https", CalendarFetcher.address(from: " webcal://example.com/a.ics?x=1 \n")?.absoluteString, "https://example.com/a.ics?x=1")
    check("pasted brackets are dropped", CalendarFetcher.address(from: "<HTTPS://example.com/a.ics>")?.absoluteString, "https://example.com/a.ics")
    check("other links are refused", ["http://example.com/a.ics", "file:///etc/passwd", "example.com/a.ics", "https://", "", "ftp://example.com/a"].allSatisfy { CalendarFetcher.address(from: $0) == nil })

    let secret = "madeup-secret"
    FakeWeb.answers = [
        "/ok": .init(body: Data("hello".utf8), headers: ["Set-Cookie": "a=b; Path=/"]), "/gone": .init(status: 404), "/private": .init(status: 403), "/broken": .init(status: 503),
        "/moved": .init(status: 302, headers: ["Location": "https://other.example/ok"]), "/downgrade": .init(status: 302, headers: ["Location": "http://example.com/ok"]),
        "/loop": .init(status: 302, headers: ["Location": "https://example.com/loop"]), "/big": .init(body: Data(count: 300), repeats: 4),
        "/offline": .init(error: .notConnectedToInternet), "/slow": .init(error: .timedOut), "/nohost": .init(error: .cannotFindHost), "/tls": .init(error: .serverCertificateUntrusted)]
    let fetcher = CalendarFetcher(protocols: [FakeWeb.self], maxBytes: 1000)
    func get(_ path: String) -> Result<Data, CalendarProblem>? {
        var result: Result<Data, CalendarProblem>?
        fetcher.fetch(URL(string: "https://example.com/\(path)?key=\(secret)")!) { answer in DispatchQueue.main.async { result = answer } }
        waitUntil { result != nil }
        return result
    }
    check("downloads", get("ok"), .success(Data("hello".utf8)))
    check("keeps no cookies", get("ok") != nil && FakeWeb.requests.last?.value(forHTTPHeaderField: "Cookie") == nil && (HTTPCookieStorage.shared.cookies ?? []).allSatisfy { $0.domain != "example.com" })
    check("follows a redirect to https", get("moved"), .success(Data("hello".utf8)))
    check("never follows one to http", get("downgrade") == .failure(.notSecure) && !FakeWeb.requests.contains { $0.url?.scheme == "http" })
    check("gives up on a loop", get("loop"), .failure(.unreachable))
    check("stops a download that is too large", get("big"), .failure(.tooLarge))
    check("explains what went wrong", ["gone", "private", "broken", "offline", "slow", "nohost", "tls"].map { get($0) }, [.failure(.notFound), .failure(.noAccess), .failure(.server(503)), .failure(.offline), .failure(.timedOut), .failure(.unreachable), .failure(.notSecure)])
    let problems: [CalendarProblem] = [.badLink, .missingLink, .offline, .timedOut, .unreachable, .notSecure, .notFound, .noAccess, .tooLarge, .notACalendar, .server(500)]
    check("no message includes the link", problems.allSatisfy { !"\($0) \($0.message)".contains(secret) && !$0.message.contains("example.com") })
}

// MARK: Keychain, with a made-up item that is removed again. Prompts are switched off.
do {
    SecKeychainSetUserInteractionAllowed(false)
    let store = KeychainLinkStore(service: "neoisland-test-madeup-\(ProcessInfo.processInfo.processIdentifier)")
    let links = [work: URL(string: "https://example.com/a.ics?madeup=1")!, home: URL(string: "https://example.com/b.ics")!]
    check("an empty Keychain is not an error", (try? store.load()) == [:])
    check("links survive saving", (try? store.save(links)) != nil && (try? store.load()) == links)
    check("and changing", (try? store.save([work: links[home]!])) != nil && (try? store.load()) == [work: links[home]!])
    check("removing the last link removes the item", (try? store.save([:])) != nil && (try? store.load()) == [:])
}

// MARK: Opening Google Calendar
do {
    let feed = URL(string: "https://calendar.google.com/calendar/ical/jane%40example.com/private-0000/basic.ics")!
    var event = CalendarEvent(uid: "82tnujf590d9p0546e57v9j26k@google.com", title: "A", start: date("20260928T120000"), end: date("20260928T130000"), isAllDay: false, source: work)
    func decoded(_ url: URL) -> String? {
        var code = url.absoluteString.components(separatedBy: "eid=").last!.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while code.count % 4 != 0 { code += "=" }
        return Data(base64Encoded: code).map { String(decoding: $0, as: UTF8.self) }
    }
    check("a link to one event (published example)", CalendarOpener.page(for: event, from: feed).absoluteString, "https://calendar.google.com/calendar/event?eid=ODJ0bnVqZjU5MGQ5cDA1NDZlNTd2OWoyNmsgamFuZUBleGFtcGxlLmNvbQ")
    event.instance = "20260928T160000Z"
    check("to one instance, in a shared calendar", decoded(CalendarOpener.page(for: event, from: URL(string: "https://calendar.google.com/calendar/ical/abc%40group.calendar.google.com/private-0/basic.ics")!)), "82tnujf590d9p0546e57v9j26k_20260928T160000Z abc@g")
    var local = Calendar(identifier: .gregorian)
    local.timeZone = newYork
    check("other calendars open the day", CalendarOpener.page(for: event, from: URL(string: "https://example.com/a.ics")!, calendar: local).absoluteString, "https://calendar.google.com/calendar/r/day/2026/9/28")
    event.uid = "040000008200E00074C5B7101A82E008"
    check("so do invitations made elsewhere", CalendarOpener.page(for: event, from: feed, calendar: local).path, "/calendar/r/day/2026/9/28")

    let safari: [String: Any] = ["CFBundleIdentifier": "com.apple.Safari.WebApp.X", "Manifest": ["start_url": "https://calendar.google.com/calendar/r"]]
    check("recognises Safari's web app", CalendarOpener.kind(ofApp: safari), .safari)
    check("recognises Chrome's web app", CalendarOpener.kind(ofApp: ["CrAppModeShortcutURL": "https://calendar.google.com/calendar/r?usp=x"]), .chrome)
    check("and no others", [["CrAppModeShortcutURL": "https://mail.google.com/"], ["CrAppModeShortcutURL": "https://calendar.google.com.evil.example/"], ["CFBundleName": "Google Calendar"], [:]].allSatisfy { CalendarOpener.kind(ofApp: $0) == nil })
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("neoisland-\(UUID().uuidString)")
    let app = folder.appendingPathComponent("Chrome Apps.localized/Agenda.app/Contents")
    try! FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    (["CrAppModeShortcutURL": "https://calendar.google.com/calendar/r"] as NSDictionary).write(to: app.appendingPathComponent("Info.plist"), atomically: true)
    check("finds an app whatever its name", CalendarOpener.installedWebApp(in: folder)?.url.lastPathComponent, "Agenda.app")
    try! FileManager.default.removeItem(at: folder)
    check("no Applications folder is fine", CalendarOpener.installedWebApp(in: folder), nil)
}

// MARK: Everything together
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    var everything: String { values.values.map { ($0 as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\($0)" }.joined() }
}
final class MemoryLinks: CalendarLinkStore {
    var links: [UUID: URL] = [:]
    var isRefused = false, loads = 0
    func load() throws -> [UUID: URL] { loads += 1; if isRefused { throw KeychainLinkStore.Failure(status: errSecAuthFailed) }; return links }
    func save(_ new: [UUID: URL]) throws { links = new }
}
do {
    let defaults = MemoryDefaults(), store = MemoryLinks()
    var clock = date("20260105T090000")
    var answers: [String: Result<Data, CalendarProblem>] = [:]
    var fetches = 0, popups: [[String]] = []
    func make() -> CalendarController {
        let made = CalendarController(defaults: defaults, store: store, fetch: { url, finish in
            fetches += 1
            DispatchQueue.global().async { finish(answers[url.lastPathComponent] ?? .failure(.notFound)) }
        }, clock: { clock })
        made.onSoon = { popups.append($0.map(\.title)) }
        return made
    }
    func titles(_ c: CalendarController) -> [String] { c.agenda.upcoming(at: c.now).map(\.title) }

    let calendars = make()
    calendars.start()
    waitUntil { calendars.linkAccess == .ready }
    check("without calendars, nothing is fetched and the Keychain isn't touched", fetches == 0 && store.loads == 0)
    let first = event("DTSTART:20260105T150000Z\nDTEND:20260105T153000Z\nSUMMARY:Review", uid: "a") // 10:00 in New York
    let second = event("DTSTART:20260105T170000Z\nDTEND:20260105T173000Z\nSUMMARY:Lunch", uid: "b")
    answers = ["work.ics": .success(ics(first)), "home.ics": .success(ics(first + "\n" + second))]
    check("a bad link is refused with a reason", calendars.add(name: "x", link: "http://example.com/x.ics"), CalendarProblem.badLink.message)
    check("adding works", calendars.add(name: "Work", link: "webcal://example.com/work.ics") == nil && calendars.add(name: " ", link: "https://example.com/home.ics") == nil)
    check("the same link can't be added twice", calendars.add(name: "Again", link: "https://example.com/work.ics") != nil)
    waitUntil { !calendars.isRefreshing }
    check("calendars are combined, with duplicates shown once", calendars.agenda.events.map(\.title), ["Review", "Lunch"])
    check("new calendars get a name and different colours", calendars.sources.map(\.name) == ["Work", "Calendar"] && calendars.sources[0].color != calendars.sources[1].color)
    waitUntil { store.links.count == 2 }
    check("links are only in the Keychain", store.links.count == 2 && !defaults.everything.contains("example.com") && !defaults.everything.contains("ics"))

    clock = date("20260105T094959"); calendars.tick()
    check("no pop-up yet", popups.isEmpty)
    clock = date("20260105T095000"); calendars.tick(); calendars.tick(); calendars.refresh()
    waitUntil { !calendars.isRefreshing }
    check("one pop-up ten minutes before", popups, [["Review"]])
    check("and a countdown in the small pill", calendars.imminent?.title, "Review")
    clock = date("20260105T115500"); calendars.wake()
    check("after waking late, the pop-up still comes", popups, [["Review"], ["Lunch"]])
    clock = date("20260105T090000"); calendars.tick()
    check("no countdown in the small pill yet", calendars.imminent, nil)

    answers["work.ics"] = .failure(.offline)
    answers["home.ics"] = .success(ics(second))
    calendars.refresh(); waitUntil { !calendars.isRefreshing }
    let (workID, homeID) = (calendars.sources[0].id, calendars.sources[1].id)
    check("a failed calendar is flagged and keeps its events", calendars.problems == [workID: .offline] && calendars.agenda.events.map(\.title) == ["Review", "Lunch"])
    answers["work.ics"] = .success(Data("<html>".utf8))
    calendars.refresh(); waitUntil { !calendars.isRefreshing }
    check("a web page instead of a calendar changes nothing", calendars.problems == [workID: .notACalendar] && calendars.agenda.events.count == 2)

    var changed = calendars.sources[0]; changed.isOn = false; calendars.update(changed)
    check("switching a calendar off hides its events", calendars.agenda.events.map(\.title), ["Lunch"])
    let before = fetches; calendars.refresh(); waitUntil { !calendars.isRefreshing }
    check("and stops fetching it", fetches - before, 1)
    changed.isOn = true; changed.name = "Office"; changed.color = .pink; calendars.update(changed)
    answers["work.ics"] = .success(ics(first)); waitUntil { !calendars.isRefreshing }; calendars.refresh(); waitUntil { !calendars.isRefreshing }
    check("switching it on again brings them back", calendars.agenda.events.count == 2 && calendars.problems.isEmpty)

    let again = make()
    check("names, colours and switches are remembered", again.sources == calendars.sources && again.sources[0].name == "Office" && again.sources[0].color == .pink)
    store.isRefused = true; again.start(); waitUntil { again.linkAccess == .refused }
    check("a refused Keychain is reported and nothing is lost", again.linkAccess == .refused && again.add(name: "x", link: "https://example.com/n.ics") != nil && again.sources.count == 2 && store.links.count == 2)
    store.isRefused = false; again.loadLinks(); waitUntil { again.linkAccess == .ready && !again.isRefreshing }
    check("trying again works", again.agenda.events.count, 2)

    calendars.remove(homeID); waitUntil { store.links.count == 1 }
    check("removing a calendar removes its link and events", store.links.count == 1 && calendars.agenda.events.map(\.title) == ["Review"] && calendars.sources.count == 1)
    calendars.stop()
    let stopped = fetches; calendars.refresh(); calendars.wake()
    check("switched off, it does nothing", fetches == stopped && titles(calendars).isEmpty && calendars.problems.isEmpty)
}

// MARK: Several calendars that don't behave
do {
    var clock = date("20260105T095500")
    var pending: [String: (Result<Data, CalendarProblem>) -> Void] = [:]
    var popups: [[String]] = []
    let calendars = CalendarController(defaults: MemoryDefaults(), store: MemoryLinks(), fetch: { url, finish in
        DispatchQueue.main.async { pending[url.lastPathComponent] = finish }
    }, clock: { clock })
    calendars.onSoon = { popups.append($0.map(\.title)) }
    calendars.start()
    _ = calendars.add(name: "A", link: "https://example.com/a.ics"); _ = calendars.add(name: "B", link: "https://example.com/b.ics")
    func answer(_ name: String, _ result: Result<Data, CalendarProblem>) {
        waitUntil { pending[name] != nil }
        let finish = pending.removeValue(forKey: name)!
        let count = calendars.feeds.count + calendars.problems.count
        DispatchQueue.global().async { finish(result) }
        waitUntil { calendars.feeds.count + calendars.problems.count != count }
    }
    let interview = "DTSTART:20260105T150000Z\nDTEND:20260105T153000Z\nSUMMARY:Interview"
    answer("a.ics", .failure(.notFound))
    check("says so if nothing could be loaded", calendars.hasTrouble && calendars.emptyMessage == "Couldn't load your calendars")
    answer("b.ics", .success(ics("")))
    check("never claims there is nothing on when a calendar is missing", calendars.hasTrouble && calendars.emptyMessage == "Couldn't load some of your calendars")
    var broken = calendars.sources[0]; broken.isOn = false; calendars.update(broken)
    check("a calendar that is switched off doesn't count", !calendars.hasTrouble && calendars.emptyMessage == "No upcoming events")
    broken.isOn = true; calendars.update(broken)
    waitUntil { pending.count == 2 }
    pending.removeValue(forKey: "b.ics").map { finish in DispatchQueue.global().async { finish(.success(ics(event(interview, uid: "original")))) } }
    waitUntil { popups.count == 1 }
    pending.removeValue(forKey: "a.ics").map { finish in DispatchQueue.global().async { finish(.success(ics(event(interview, uid: "copy")))) } }
    waitUntil { calendars.feeds.count == 2 }
    check("a copy with another id doesn't pop up again", popups == [["Interview"]])
    let due = calendars.agenda.startingSoon(at: clock)
    check("knows what is still due", calendars.stillDue(due) == due)
    var copy = due[0]; copy.uid = "copy"
    check("also from another calendar's copy", calendars.stillDue([copy]) == due)
    clock = date("20260105T100100")
    check("and what isn't", calendars.stillDue(due).isEmpty)
    calendars.stop()
}

// MARK: Travelling, and events that last for days
do {
    let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
    let window = DateInterval(start: date("20260104"), duration: 9 * 86_400)
    let file = ics(event("DTSTART;VALUE=DATE:20260106\nSUMMARY:Holiday", uid: "h") + "\n" + event("DTSTART:20260105T140000Z\nDTEND:20260107T220000Z\nSUMMARY:Conference", uid: "c"))
    let feed = try! CalendarFeed(file, window: window, zone: newYork, source: work)
    let moved = feed.moved(to: losAngeles)
    let holiday = moved.events.first { $0.title == "Holiday" }!, conference = moved.events.first { $0.title == "Conference" }!
    check("a whole-day event keeps its day in another time zone", holiday.start == date("20260106", losAngeles) && holiday.end == date("20260107", losAngeles))
    check("a timed event keeps its moment", conference.start == date("20260105T090000"))
    check("and back again changes nothing", moved.moved(to: newYork).events == feed.events)
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = newYork
    func when(_ now: String, _ event: CalendarEvent) -> String {
        CalendarText.when(event, now: date(now), calendar: calendar, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{202F}", with: " ")
    }
    check("an event that ends another day says which", when("20260105T100000", conference), "Now, until Wed 5:00 PM")
    check("but not on its last day", when("20260107T100000", conference), "Now, until 5:00 PM")
    var party = conference; party.end = date("20260106T000000")
    check("nor when it ends at midnight", when("20260105T200000", party), "Now, until 12:00 AM")
}

// MARK: Too much of everything
do {
    func timed(_ name: String, limit: TimeInterval, _ data: Data) -> CalendarFeed {
        let began = Date()
        let window = DateInterval(start: date("20260105"), duration: 45 * 86_400)
        let feed = try! CalendarFeed(data, window: window, zone: newYork, source: work)
        let took = Date().timeIntervalSince(began)
        check("\(name): \(feed.events.count) events in \(String(format: "%.2f", took)) s", took < limit)
        return feed
    }
    var lines = ""
    for i in 0..<20_000 {
        let day = CivilDate(dayNumber: CivilDate(year: 2016, month: 1, day: 4).dayNumber + i % 3650)
        let stamp = String(format: "%04d%02d%02d", day.year, day.month, day.day)
        let rule = i % 100 == 0 ? "\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=1000" : ""
        lines += event("DTSTART;TZID=America/New_York:\(stamp)T090000\nDTEND;TZID=America/New_York:\(stamp)T100000\(rule)\nSUMMARY:Made-up event \(i)\nDESCRIPTION:\(String(repeating: "Lorem ipsum dolor sit amet ", count: 10))", uid: "\(i)") + "\n"
    }
    let big = ics(lines)
    print("INFO ten years of events:", big.count / 1_000_000, "MB")
    check("a huge calendar is complete", !timed("ten years of events", limit: 5, big).isIncomplete)
    let evil = ["FREQ=DAILY;BYHOUR=\((0...23).map(String.init).joined(separator: ","));BYMINUTE=\((0...59).map(String.init).joined(separator: ","));BYSECOND=\((0...59).map(String.init).joined(separator: ","))",
                "FREQ=DAILY;COUNT=2147483647", "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30", "FREQ=DAILY;INTERVAL=9223372036854775807", "FREQ=MONTHLY;COUNT=9999999;BYMONTHDAY=31;BYMONTH=2"]
    let bombs = (0..<3000).map { event("DTSTART:00010101T000000Z\nRRULE:\(evil[$0 % evil.count])", uid: "\($0)") }.joined(separator: "\n")
    check("endless rules are cut short and reported", timed("endless rules", limit: 8, ics(bombs)).isIncomplete)
    let one = read(ics(event("DTSTART:00010103T140000Z\nRRULE:FREQ=WEEKLY;COUNT=200000")), "20260105", "20260120")
    check("a very old start with a count still works", one.count, 2)
}

// MARK: Real answers from a public holiday calendar, only when asked for:  tests live
if CommandLine.arguments.contains("live") {
    var result: Result<Data, CalendarProblem>?
    let holidays = URL(string: "https://calendar.google.com/calendar/ical/en.usa%23holiday%40group.v.calendar.google.com/public/basic.ics")!
    CalendarFetcher().fetch(holidays) { answer in DispatchQueue.main.async { result = answer } }
    waitUntil(30) { result != nil }
    let feed = try? result?.get()
    let events = feed.flatMap { try? CalendarFeed($0, window: DateInterval(start: date("20261224"), duration: 9 * 86_400), zone: newYork, source: work).events } ?? []
    print("INFO live holidays:", events.map { "\($0.title) \(starts([$0])[0])" })
    check("reads Google's public holidays", events.contains { $0.title == "Christmas Day" && starts([$0]) == ["1225"] })
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
