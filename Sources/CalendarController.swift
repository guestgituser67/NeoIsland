import AppKit

enum CalendarColor: String, Codable, CaseIterable { case blue, green, orange, red, purple, pink, yellow, mint }

/// A calendar the user added. Its link is kept separately, in the Keychain.
struct CalendarSource: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var color: CalendarColor
    var isOn = true
}

/// Keeps the calendars up to date and knows what is coming up.
final class CalendarController: ObservableObject {
    typealias Fetch = (URL, @escaping (Result<Data, CalendarProblem>) -> Void) -> Void
    enum LinkAccess: Equatable { case waiting, ready, refused }

    @Published private(set) var sources: [CalendarSource]
    @Published private(set) var problems: [UUID: CalendarProblem] = [:]
    @Published private(set) var feeds: [UUID: CalendarFeed] = [:]
    @Published private(set) var agenda = CalendarAgenda()
    /// The time the text on show was worked out for.
    @Published private(set) var now: Date
    @Published private(set) var isRefreshing = false
    @Published private(set) var linkAccess = LinkAccess.waiting

    /// Called when an event or its meeting was opened, so the island can get out of the way.
    var onOpen: (() -> Void)?
    /// Called once for each event, ten minutes before it begins or as soon after that as we know of it.
    var onSoon: (([CalendarEvent]) -> Void)?

    private static let refreshInterval: TimeInterval = 5 * 60
    private static let offlineRetry: TimeInterval = 60
    private static let lookAhead: TimeInterval = 45 * 86_400

    private let defaults: UserDefaults
    private let store: CalendarLinkStore
    private let fetch: Fetch
    private let clock: () -> Date
    /// Keychain calls can wait for an answer from the user, so they stay off the main thread.
    private let keychainQueue = DispatchQueue(label: "local.neoisland.calendar-links")

    private var isRunning = false
    private var links: [UUID: URL] = [:]
    private var loading: Set<UUID> = []
    private var announced: Set<String> = []
    private var refreshTimer: Timer?
    private var tickTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard, store: CalendarLinkStore = KeychainLinkStore(),
         fetch: Fetch? = nil, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.store = store
        self.clock = clock
        if let fetch { self.fetch = fetch } else {
            let fetcher = CalendarFetcher()
            self.fetch = { fetcher.fetch($0, finish: $1) }
        }
        now = clock()
        sources = (defaults.object(forKey: "calendars") as? Data).flatMap { try? JSONDecoder().decode([CalendarSource].self, from: $0) } ?? []
    }

    // MARK: On and off

    func start() {
        guard !isRunning else { return }
        isRunning = true
        for (name, action) in [(Notification.Name.NSSystemClockDidChange, { [weak self] in self?.tick() }),
                               (.NSSystemTimeZoneDidChange, { [weak self] in self?.timeZoneChanged() })] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in action() })
        }
        // Without calendars there is nothing to read, and no reason for macOS to ask anything.
        if sources.isEmpty { linkAccess = .ready } else { loadLinks() }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        refreshTimer?.invalidate()
        tickTimer?.invalidate()
        links = [:]
        linkAccess = .waiting
        loading = []
        isRefreshing = false
        problems = [:]
        feeds = [:]
        rebuild()
    }

    /// Also the way to try again after refusing access to the Keychain.
    func loadLinks() {
        linkAccess = .waiting
        keychainQueue.async { [weak self, store] in
            let result = Result { try store.load() }
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                switch result {
                case .success(let links):
                    self.links = links
                    self.linkAccess = .ready
                    self.refresh()
                case .failure:
                    self.linkAccess = .refused
                }
            }
        }
    }

    /// After waking: catch up at once, then refresh when the network has had a moment to return.
    func wake() {
        guard isRunning else { return }
        tick()
        scheduleRefresh(after: 3)
    }

    // MARK: The list of calendars

    /// Returns what is wrong with the link, or nil if the calendar was added.
    func add(name: String, link: String) -> String? {
        guard linkAccess == .ready else { return "NeoIsland can't use your Keychain" }
        guard let address = CalendarFetcher.address(from: link) else { return CalendarProblem.badLink.message }
        guard !links.values.contains(address) else { return "You've already added this calendar" }
        let used = Set(sources.map(\.color))
        let color = CalendarColor.allCases.first { !used.contains($0) } ?? .blue
        let name = name.trimmingCharacters(in: .whitespaces)
        let source = CalendarSource(name: name.isEmpty ? "Calendar" : name, color: color)
        links[source.id] = address
        sources.append(source)
        saveSources()
        saveLinks()
        rebuild()
        refresh()
        return nil
    }

    func remove(_ id: UUID) {
        guard linkAccess == .ready else { return }
        sources.removeAll { $0.id == id }
        links[id] = nil
        problems[id] = nil
        feeds[id] = nil
        saveSources()
        saveLinks()
        rebuild()
    }

    func update(_ source: CalendarSource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }), sources[index] != source else { return }
        let wasTurnedOn = source.isOn && !sources[index].isOn
        sources[index] = source
        saveSources()
        rebuild()
        if wasTurnedOn { refresh() }
    }

    /// An event that is going on, if any, then the next one.
    var upcoming: [CalendarEvent] { agenda.upcoming(at: now) }

    /// Whether some events may be missing because a calendar has never loaded.
    var hasTrouble: Bool {
        linkAccess == .refused || sources.contains { $0.isOn && problems[$0.id] != nil && feeds[$0.id] == nil }
    }

    /// Those of the events that are still about to begin, with any changes.
    func stillDue(_ events: [CalendarEvent]) -> [CalendarEvent] {
        let wanted = Set(events.flatMap(Self.keys))
        return agenda.startingSoon(at: clock()).filter { !wanted.isDisjoint(with: Self.keys($0)) }
    }

    /// The event to count down to in the small pill.
    var imminent: CalendarEvent? { agenda.startingSoon(at: now).first }

    func source(of event: CalendarEvent) -> CalendarSource? { sources.first { $0.id == event.source } }

    func open(_ event: CalendarEvent) {
        CalendarOpener.open(event, from: links[event.source])
        onOpen?()
    }

    func join(_ meeting: MeetingLink) {
        NSWorkspace.shared.open(meeting.url)
        onOpen?()
    }

    private func saveSources() {
        defaults.set(try? JSONEncoder().encode(sources), forKey: "calendars")
    }

    private func saveLinks() {
        keychainQueue.async { [weak self, store, links] in
            do { try store.save(links) } catch { DispatchQueue.main.async { self?.linkAccess = .refused } }
        }
    }

    // MARK: Refreshing

    func refresh() {
        guard isRunning, linkAccess == .ready else { return }
        for source in sources where source.isOn && !loading.contains(source.id) {
            guard let address = links[source.id] else { problems[source.id] = .missingLink; continue }
            loading.insert(source.id)
            let window = DateInterval(start: clock().addingTimeInterval(-86_400), duration: Self.lookAhead)
            fetch(address) { [weak self] result in
                // Still in the background: a big calendar takes a moment to read.
                let feed = result.flatMap { data -> Result<CalendarFeed, CalendarProblem> in
                    let owner = CalendarFeed.owner(ofGoogleLink: address)
                    let feed = try? CalendarFeed(data, window: window, zone: .current, source: source.id, owner: owner)
                    return feed.map(Result.success) ?? .failure(.notACalendar)
                }
                DispatchQueue.main.async { self?.finished(source.id, address, feed) }
            }
        }
        isRefreshing = !loading.isEmpty
        scheduleRefresh(after: Self.refreshInterval)
    }

    private func finished(_ id: UUID, _ address: URL, _ result: Result<CalendarFeed, CalendarProblem>) {
        guard isRunning, loading.remove(id) != nil else { return }
        isRefreshing = !loading.isEmpty
        guard links[id] == address else { return } // Removed in the meantime.
        switch result {
        case .success(let feed):
            feeds[id] = feed
            problems[id] = nil
        case .failure(let problem):
            problems[id] = problem // The last loaded events stay.
            if problem == .offline { scheduleRefresh(after: Self.offlineRetry) }
        }
        rebuild()
    }

    private func timeZoneChanged() {
        feeds = feeds.mapValues { $0.moved(to: .current) } // At once, because there may be no internet.
        rebuild()
        refresh()
    }

    private func scheduleRefresh(after delay: TimeInterval) {
        refreshTimer?.invalidate()
        refreshTimer = schedule(after: delay, tolerance: delay / 10) { [weak self] in self?.refresh() }
    }

    // MARK: Time passing

    private func rebuild() {
        agenda = CalendarAgenda(sources.filter(\.isOn).compactMap { feeds[$0.id]?.events })
        tick()
    }

    func tick() {
        now = clock()
        tickTimer?.invalidate()
        if isRunning, !agenda.events.isEmpty {
            let delay = agenda.nextChange(after: now).timeIntervalSince(now)
            tickTimer = schedule(after: max(delay, 0.05), tolerance: 0.5) { [weak self] in self?.tick() }
        }

        let soon = agenda.startingSoon(at: now)
        let new = soon.filter { announced.isDisjoint(with: Self.keys($0)) }
        announced = Set(soon.flatMap(Self.keys))
        if !new.isEmpty { onSoon?(new) }
    }

    /// A copy of an event in another calendar has another id, but the same name and start.
    private static func keys(_ event: CalendarEvent) -> [String] {
        [event.id, "\(event.title.lowercased()) \(event.start.timeIntervalSince1970)"]
    }

    private func schedule(after delay: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in action() }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
