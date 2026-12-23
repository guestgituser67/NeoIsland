import SwiftUI

enum Presentation: Equatable {
    case collapsed
    case expanded
    case battery(BatteryEvent)
    case timerDone
}

/// Everything the pill's view needs to draw itself.
final class IslandModel: ObservableObject {
    @Published var presentation: Presentation = .collapsed
    @Published var size: PillSize
    @Published var topInset: CGFloat

    let settings: Settings
    let battery = BatteryMonitor()
    let timer: CountdownTimer
    let music = MusicController()

    static let expandedWidth: CGFloat = 400

    init(settings: Settings, timer: CountdownTimer = CountdownTimer()) {
        self.settings = settings
        self.timer = timer
        size = Self.collapsedSize(width: settings.pillWidth)
        topInset = settings.topInset
    }

    private var expandedHeight: CGFloat {
        switch (settings.showsMusic, settings.showsTimer || settings.showsBattery) {
        case (true, true): return 116
        case (true, false): return 76
        case (false, true): return 60
        case (false, false): return 44
        }
    }

    static func collapsedSize(width: CGFloat) -> PillSize {
        PillSize(width: width, height: 26, radius: 13)
    }

    func size(for presentation: Presentation) -> PillSize {
        switch presentation {
        case .collapsed: return Self.collapsedSize(width: settings.pillWidth)
        case .expanded: return PillSize(width: Self.expandedWidth, height: expandedHeight, radius: min(30, expandedHeight / 2))
        case .battery: return PillSize(width: 260, height: 40, radius: 20)
        case .timerDone: return PillSize(width: 300, height: 52, radius: 26)
        }
    }
}
