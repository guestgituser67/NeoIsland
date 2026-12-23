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
    @Published var size = IslandModel.collapsedSize(width: 180)
    @Published var topInset: CGFloat = 2

    let battery = BatteryMonitor()
    let timer = CountdownTimer()
    let music = MusicController()

    static let expandedWidth: CGFloat = 400

    static func collapsedSize(width: CGFloat) -> PillSize {
        PillSize(width: width, height: 26, radius: 13)
    }

    func size(for presentation: Presentation) -> PillSize {
        switch presentation {
        case .collapsed: return Self.collapsedSize(width: 180)
        case .expanded: return PillSize(width: Self.expandedWidth, height: 116, radius: 30)
        case .battery: return PillSize(width: 260, height: 40, radius: 20)
        case .timerDone: return PillSize(width: 300, height: 52, radius: 26)
        }
    }
}
