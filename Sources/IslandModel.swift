import SwiftUI

enum Presentation: Equatable {
    case collapsed
    case expanded
    case popup(Popup)
    case timerDone
    case fileDrag(FileDrag)
    case dictating
    case dictationMessage(DictationMessage)
}

/// Everything the pill's view needs to draw itself.
final class IslandModel: ObservableObject {
    @Published var presentation: Presentation = .collapsed
    @Published var size: PillSize
    @Published var topInset: CGFloat

    let settings: Settings
    let battery = BatteryMonitor()
    let lowPower = LowPowerMode()
    let timer: CountdownTimer
    let music = MusicController()
    let classes: ClassController
    let calendars: CalendarController
    let dictation: DictationController
    let claude: ClaudeMonitor
    let shelf: FileShelf
    let airDrop = AirDrop()
    let liquid = LiquidMotion()
    /// Called while a file is dragged out, because the island gets no mouse events meanwhile.
    var onDragOut: () -> Void = {}

    static let expandedWidth: CGFloat = 400

    init(settings: Settings, timer: CountdownTimer = CountdownTimer(), calendars: CalendarController = CalendarController(),
         dictation: DictationController = DictationController(), claude: ClaudeMonitor = ClaudeMonitor()) {
        self.settings = settings
        self.timer = timer
        self.calendars = calendars
        self.dictation = dictation
        self.claude = claude
        classes = ClassController(defaults: settings.defaults)
        shelf = FileShelf(defaults: settings.defaults)
        size = Self.collapsedSize(width: settings.pillWidth)
        topInset = settings.topInset
    }

    /// What there is to show in the open pill.
    var rows: [IslandRow] {
        var rows: [IslandRow] = []
        // Calendars take up no room until one has been added.
        let hasCalendars = settings.showsCalendar && !calendars.sources.isEmpty
        if settings.showsMusic, music.hasSomethingToShow { rows.append(.music) }
        if !classes.upcoming.isEmpty { rows.append(.classes(classes.upcoming.count)) }
        if hasCalendars, !calendars.upcoming.isEmpty || calendars.hasTrouble { rows.append(.events(max(calendars.upcoming.count, 1))) }
        if claude.status.mostUrgent != nil { rows.append(.claude) }
        if settings.showsShelf, !shelf.items.isEmpty { rows.append(.shelf) }
        // "No upcoming events" or "No music playing" only earns its place when there is nothing better.
        if rows.isEmpty {
            if hasCalendars { rows.append(.events(1)) } else if settings.showsMusic { rows.append(.music) }
        }
        if settings.showsTimer || settings.showsBattery || settings.showsDictation { rows.append(.controls) }
        return rows.isEmpty ? [.nothing] : rows
    }

    var smallPill: SmallPill {
        SmallPill.choose(IslandActivity(
            secondsToClass: classes.imminent.map { $0.start.timeIntervalSince(classes.now) },
            secondsToEvent: calendars.imminent.map { $0.start.timeIntervalSince(calendars.now) },
            secondsOnTimer: timer.phase == .running ? TimeInterval(timer.secondsLeft) : nil,
            isTimerPaused: timer.phase == .paused,
            claude: claude.status.mostUrgent,
            isMusicPlaying: music.playingTrack != nil,
            fileCount: settings.showsShelf ? shelf.urls.count : 0))
    }

    static func collapsedSize(width: CGFloat) -> PillSize {
        PillSize(width: width, height: 26, radius: 13)
    }

    func size(for presentation: Presentation) -> PillSize {
        switch presentation {
        case .collapsed: return Self.collapsedSize(width: settings.pillWidth)
        case .expanded:
            let height = IslandRow.height(of: rows)
            return PillSize(width: Self.expandedWidth, height: height, radius: min(30, height / 2))
        case .popup(.battery): return PillSize(width: 260, height: 40, radius: 20)
        case .popup(.calendar): return PillSize(width: 340, height: 52, radius: 26)
        case .popup(.schoolClass): return PillSize(width: 340, height: 40, radius: 20)
        case .timerDone: return PillSize(width: 300, height: 52, radius: 26)
        case .fileDrag: return PillSize(width: Self.expandedWidth, height: 76, radius: 30)
        case .dictating: return PillSize(width: 360, height: 88, radius: 30)
        case .dictationMessage: return PillSize(width: 320, height: 52, radius: 26)
        }
    }
}
