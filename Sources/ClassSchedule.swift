import Foundation

/// A class that repeats every week. If it meets at different times on different days, it is entered more than once.
struct SchoolClass: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var room: String
    /// Minutes after midnight.
    var start: Int
    var end: Int
    /// 1 is Sunday.
    var days: Set<Int>
}

/// One class on one day.
struct ClassMeeting: Equatable, Identifiable {
    var classID: UUID
    var name: String
    var room: String
    var start: Date
    var end: Date

    /// Includes the start, so a class that is moved counts as a new one.
    var id: String { "\(classID) \(start.timeIntervalSince1970)" }

    /// `Room 12`, but `Gym` as it is.
    var place: String { room.first?.isNumber == true ? "Room \(room)" : room }
}

struct ClassSchedule: Codable, Equatable {
    var classes: [SchoolClass] = []
    /// School keeps its own time when the Mac travels.
    var timeZone = TimeZone.current.identifier
    /// The day classes start again after a break, as 20260131.
    var noSchoolUntil: Int?

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        return calendar
    }

    static func dayNumber(_ date: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return parts.year! * 10_000 + parts.month! * 100 + parts.day!
    }

    /// That day's classes in order.
    func meetings(on date: Date) -> [ClassMeeting] {
        let calendar = calendar
        if let noSchoolUntil, Self.dayNumber(date, calendar) < noSchoolUntil { return [] }
        let weekday = calendar.component(.weekday, from: date)
        func time(_ minutes: Int) -> Date? { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: date) }
        return classes.filter { $0.days.contains(weekday) && $0.end > $0.start }.compactMap { item in
            guard let start = time(item.start), let end = time(item.end) else { return nil }
            return ClassMeeting(classID: item.id, name: item.name, room: item.room, start: start, end: end)
        }.sorted { ($0.start, $0.name) < ($1.start, $1.name) }
    }
}

/// Knows which class is on, which is next, and when to give a reminder.
final class ClassController: ObservableObject {
    /// Saved in the app's preferences as it changes.
    @Published var schedule: ClassSchedule {
        didSet {
            guard schedule != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(schedule), forKey: "classes")
            tick()
        }
    }
    /// The time the text on show was worked out for.
    @Published private(set) var now = Date()
    /// What is left of today, starting with a class that is going on.
    @Published private(set) var today: [ClassMeeting] = []

    /// Called once for each class, when its reminder is due.
    var onSoon: ((ClassMeeting) -> Void)?

    private let defaults: UserDefaults
    private var isRunning = false
    /// In seconds. 0 is off.
    private var notice: TimeInterval = 0
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        schedule = (defaults.object(forKey: "classes") as? Data)
            .flatMap { try? JSONDecoder().decode(ClassSchedule.self, from: $0) } ?? ClassSchedule()
    }

    /// Safe to call again whenever a setting changes.
    func start(reminderMinutes: Int) {
        let notice = TimeInterval(reminderMinutes * 60)
        guard !isRunning || notice != self.notice else { return }
        (isRunning, self.notice) = (true, notice)
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in self?.tick() }
        }
        tick()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        tick()
    }

    var current: ClassMeeting? { today.last { $0.start <= now } }
    var next: ClassMeeting? { today.first { $0.start > now } }
    /// For the open pill. Nothing after the day's last class.
    var upcoming: [ClassMeeting] { [current, next].compactMap { $0 } }
    /// The class to count down to in the small pill.
    var imminent: ClassMeeting? { next.flatMap { isDue($0, at: now) ? $0 : nil } }

    /// The class as it is now, or nil if it has begun, changed or been removed.
    func stillDue(_ meeting: ClassMeeting) -> ClassMeeting? {
        today.first { $0.id == meeting.id && isDue($0, at: Date()) }
    }

    private func isDue(_ meeting: ClassMeeting, at date: Date) -> Bool {
        meeting.start > date && meeting.start.timeIntervalSince(date) <= notice
    }

    /// Classes begin, end and count down on whole minutes, so that is when to look again. Also called after waking.
    func tick() {
        timer?.invalidate()
        timer = nil
        now = Date()
        today = isRunning ? schedule.meetings(on: now).filter { $0.end > now } : []
        guard isRunning, !schedule.classes.isEmpty else { return }

        let calendar = schedule.calendar
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let nextMinute = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
        let timer = Timer(timeInterval: max((today.isEmpty ? midnight : nextMinute).timeIntervalSince(now), 0.05), repeats: false) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        remind()
    }

    private func remind() {
        let due = today.filter { isDue($0, at: now) }
        // Saved, so that reopening the app doesn't repeat a reminder.
        let reminded = defaults.object(forKey: "remindedClasses") as? [String] ?? []
        let new = due.filter { !reminded.contains($0.id) }
        guard !new.isEmpty else { return }
        let remaining = Set(today.map(\.id))
        defaults.set(reminded.filter(remaining.contains) + new.map(\.id), forKey: "remindedClasses")
        new.forEach { onSoon?($0) }
    }
}
