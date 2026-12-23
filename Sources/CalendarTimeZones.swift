import Foundation

/// Finds the clock an event was written for.
struct TimeZoneResolver {
    /// The time zone of the Mac, for whole days and for times that don't name a zone.
    let local: TimeZone
    private var defined: [String: DefinedTimeZone] = [:]

    init(local: TimeZone, calendar: ICSComponent, window: DateInterval, budget: WorkBudget) {
        self.local = local
        for component in calendar.children where component.name == "VTIMEZONE" {
            guard let id = component.first("TZID")?.value else { continue }
            defined[id] = DefinedTimeZone(component, window: window, budget: budget)
        }
    }

    /// The Mac's own rules win when it knows the name, because the copy inside a file is often
    /// out of date. A file's own definition is used for names that only that file knows.
    func clock(named id: String) -> WallClock? {
        Self.systemTimeZone(id) ?? defined[id]
    }

    static func systemTimeZone(_ id: String) -> TimeZone? {
        if let zone = TimeZone(identifier: id) { return zone }
        if let name = windowsNames[id] { return TimeZone(identifier: name) }
        // Some apps add a prefix, as in "/mozilla.org/20050126_1/Europe/Berlin".
        let parts = id.split(separator: "/")
        guard id.hasPrefix("/"), parts.count > 2 else { return nil }
        return [3, 2].lazy.map { parts.suffix($0).joined(separator: "/") }
            .compactMap { $0.contains("/") ? TimeZone(identifier: $0) : nil }.first
    }

    /// Outlook and Exchange use Windows' names. From Unicode CLDR, windowsZones.xml.
    private static let windowsNames: [String: String] = Dictionary(uniqueKeysWithValues: """
    Dateline Standard Time=Etc/GMT+12
    UTC-11=Etc/GMT+11
    Aleutian Standard Time=America/Adak
    Hawaiian Standard Time=Pacific/Honolulu
    Marquesas Standard Time=Pacific/Marquesas
    Alaskan Standard Time=America/Anchorage
    UTC-09=Etc/GMT+9
    Pacific Standard Time (Mexico)=America/Tijuana
    UTC-08=Etc/GMT+8
    Pacific Standard Time=America/Los_Angeles
    US Mountain Standard Time=America/Phoenix
    Mountain Standard Time (Mexico)=America/Mazatlan
    Mountain Standard Time=America/Denver
    British Columbia Standard Time=America/Vancouver
    Yukon Standard Time=America/Whitehorse
    Alberta Standard Time=America/Edmonton
    Central America Standard Time=America/Guatemala
    Central Standard Time=America/Chicago
    Easter Island Standard Time=Pacific/Easter
    Central Standard Time (Mexico)=America/Mexico_City
    Canada Central Standard Time=America/Regina
    Manitoba Standard Time=America/Winnipeg
    SA Pacific Standard Time=America/Bogota
    Eastern Standard Time (Mexico)=America/Cancun
    Eastern Standard Time=America/New_York
    Haiti Standard Time=America/Port-au-Prince
    Cuba Standard Time=America/Havana
    US Eastern Standard Time=America/Indianapolis
    Turks And Caicos Standard Time=America/Grand_Turk
    Paraguay Standard Time=America/Asuncion
    Atlantic Standard Time=America/Halifax
    Venezuela Standard Time=America/Caracas
    Central Brazilian Standard Time=America/Cuiaba
    SA Western Standard Time=America/La_Paz
    Pacific SA Standard Time=America/Santiago
    Newfoundland Standard Time=America/St_Johns
    Tocantins Standard Time=America/Araguaina
    E. South America Standard Time=America/Sao_Paulo
    SA Eastern Standard Time=America/Cayenne
    Argentina Standard Time=America/Buenos_Aires
    Greenland Standard Time=America/Godthab
    Montevideo Standard Time=America/Montevideo
    Magallanes Standard Time=America/Punta_Arenas
    Saint Pierre Standard Time=America/Miquelon
    Bahia Standard Time=America/Bahia
    UTC-02=Etc/GMT+2
    Azores Standard Time=Atlantic/Azores
    Cape Verde Standard Time=Atlantic/Cape_Verde
    UTC=Etc/UTC
    GMT Standard Time=Europe/London
    Greenwich Standard Time=Atlantic/Reykjavik
    Sao Tome Standard Time=Africa/Sao_Tome
    Morocco Standard Time=Africa/Casablanca
    W. Europe Standard Time=Europe/Berlin
    Central Europe Standard Time=Europe/Budapest
    Romance Standard Time=Europe/Paris
    Central European Standard Time=Europe/Warsaw
    W. Central Africa Standard Time=Africa/Lagos
    Jordan Standard Time=Asia/Amman
    GTB Standard Time=Europe/Bucharest
    Middle East Standard Time=Asia/Beirut
    Egypt Standard Time=Africa/Cairo
    E. Europe Standard Time=Europe/Chisinau
    Syria Standard Time=Asia/Damascus
    West Bank Standard Time=Asia/Hebron
    South Africa Standard Time=Africa/Johannesburg
    FLE Standard Time=Europe/Kiev
    Israel Standard Time=Asia/Jerusalem
    South Sudan Standard Time=Africa/Juba
    Kaliningrad Standard Time=Europe/Kaliningrad
    Sudan Standard Time=Africa/Khartoum
    Libya Standard Time=Africa/Tripoli
    Namibia Standard Time=Africa/Windhoek
    Arabic Standard Time=Asia/Baghdad
    Turkey Standard Time=Europe/Istanbul
    Arab Standard Time=Asia/Riyadh
    Belarus Standard Time=Europe/Minsk
    Russian Standard Time=Europe/Moscow
    E. Africa Standard Time=Africa/Nairobi
    Iran Standard Time=Asia/Tehran
    Arabian Standard Time=Asia/Dubai
    Astrakhan Standard Time=Europe/Astrakhan
    Azerbaijan Standard Time=Asia/Baku
    Russia Time Zone 3=Europe/Samara
    Mauritius Standard Time=Indian/Mauritius
    Saratov Standard Time=Europe/Saratov
    Georgian Standard Time=Asia/Tbilisi
    Volgograd Standard Time=Europe/Volgograd
    Caucasus Standard Time=Asia/Yerevan
    Afghanistan Standard Time=Asia/Kabul
    West Asia Standard Time=Asia/Tashkent
    Ekaterinburg Standard Time=Asia/Yekaterinburg
    Pakistan Standard Time=Asia/Karachi
    Qyzylorda Standard Time=Asia/Qyzylorda
    India Standard Time=Asia/Calcutta
    Sri Lanka Standard Time=Asia/Colombo
    Nepal Standard Time=Asia/Katmandu
    Central Asia Standard Time=Asia/Bishkek
    Bangladesh Standard Time=Asia/Dhaka
    Omsk Standard Time=Asia/Omsk
    Myanmar Standard Time=Asia/Rangoon
    SE Asia Standard Time=Asia/Bangkok
    Altai Standard Time=Asia/Barnaul
    W. Mongolia Standard Time=Asia/Hovd
    North Asia Standard Time=Asia/Krasnoyarsk
    N. Central Asia Standard Time=Asia/Novosibirsk
    Tomsk Standard Time=Asia/Tomsk
    China Standard Time=Asia/Shanghai
    North Asia East Standard Time=Asia/Irkutsk
    Singapore Standard Time=Asia/Singapore
    W. Australia Standard Time=Australia/Perth
    Taipei Standard Time=Asia/Taipei
    Ulaanbaatar Standard Time=Asia/Ulaanbaatar
    Aus Central W. Standard Time=Australia/Eucla
    Transbaikal Standard Time=Asia/Chita
    Tokyo Standard Time=Asia/Tokyo
    North Korea Standard Time=Asia/Pyongyang
    Korea Standard Time=Asia/Seoul
    Yakutsk Standard Time=Asia/Yakutsk
    Cen. Australia Standard Time=Australia/Adelaide
    AUS Central Standard Time=Australia/Darwin
    E. Australia Standard Time=Australia/Brisbane
    AUS Eastern Standard Time=Australia/Sydney
    West Pacific Standard Time=Pacific/Port_Moresby
    Tasmania Standard Time=Australia/Hobart
    Vladivostok Standard Time=Asia/Vladivostok
    Lord Howe Standard Time=Australia/Lord_Howe
    Bougainville Standard Time=Pacific/Bougainville
    Russia Time Zone 10=Asia/Srednekolymsk
    Magadan Standard Time=Asia/Magadan
    Norfolk Standard Time=Pacific/Norfolk
    Sakhalin Standard Time=Asia/Sakhalin
    Central Pacific Standard Time=Pacific/Guadalcanal
    Russia Time Zone 11=Asia/Kamchatka
    New Zealand Standard Time=Pacific/Auckland
    UTC+12=Etc/GMT-12
    Fiji Standard Time=Pacific/Fiji
    Chatham Islands Standard Time=Pacific/Chatham
    UTC+13=Etc/GMT-13
    Tonga Standard Time=Pacific/Tongatapu
    Samoa Standard Time=Pacific/Apia
    Line Islands Standard Time=Pacific/Kiritimati
    """.split(separator: "\n").map { line in
        let pair = line.split(separator: "=")
        return (String(pair[0]), String(pair[1]))
    })
}

/// A time zone spelled out in the file itself, as a list of moments when its clocks change.
private struct DefinedTimeZone: WallClock {
    private var changes: [(date: Date, offset: Int)] = []
    private var firstOffset = 0

    init?(_ component: ICSComponent, window: DateInterval, budget: WorkBudget) {
        var earliest = Date.distantFuture
        for block in component.children {
            guard let start = block.first("DTSTART").flatMap({ WallTime($0.value) }),
                  let from = block.first("TZOFFSETFROM").flatMap({ Self.seconds($0.value) }),
                  let to = block.first("TZOFFSETTO").flatMap({ Self.seconds($0.value) }),
                  let clock = TimeZone(secondsFromGMT: from) else { continue }
            // Enough years either side to know which change came before the events we show.
            let first = EventTime(wall: start, clock: clock, isAllDay: false)
            let range = (WallTime(asUTC: Int(window.start.timeIntervalSince1970) - 800 * 86_400),
                         WallTime(asUTC: Int(window.end.timeIntervalSince1970) + 400 * 86_400))
            var times = [start]
            for rule in block.all("RRULE").compactMap({ RecurrenceRule($0.value) }) {
                times += rule.times(from: first, earliest: range.0, latest: range.1, budget: budget)
            }
            times += block.all("RDATE").flatMap { $0.value.split(separator: ",") }.compactMap { WallTime(String($0)) }
            changes += times.map { (clock.date(at: $0), to) }
            if clock.date(at: start) < earliest { (earliest, firstOffset) = (clock.date(at: start), from) }
        }
        guard !changes.isEmpty else { return nil }
        changes.sort { $0.date < $1.date }
    }

    func offset(at date: Date) -> Int {
        // The last change that is not after `date`.
        var low = 0, high = changes.count
        while low < high {
            let middle = (low + high) / 2
            if changes[middle].date <= date { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? firstOffset : changes[low - 1].offset
    }

    /// Reads `-0500` or `+013000`.
    private static func seconds(_ text: String) -> Int? {
        let digits = text.drop { $0 == "+" || $0 == "-" }
        guard digits.count == 4 || digits.count == 6, let number = Int(digits) else { return nil }
        let full = digits.count == 4 ? number * 100 : number
        let seconds = full / 10_000 * 3600 + full / 100 % 100 * 60 + full % 100
        return seconds > 18 * 3600 ? nil : text.hasPrefix("-") ? -seconds : seconds
    }
}
