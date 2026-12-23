import CoreGraphics
import Foundation

/// Decides what the pill shows when several things are going on. It knows nothing about windows or
/// views, so every combination can be tested.

/// What is going on right now.
struct IslandActivity: Equatable {
    /// Only set in the ten minutes before the next event.
    var secondsToEvent: TimeInterval?
    /// Only set while the timer is running.
    var secondsOnTimer: TimeInterval?
    var isTimerPaused = false
    var isMusicPlaying = false
}

/// The one thing the small pill shows: an icon on the left and a short value on the right.
enum SmallPill: Equatable {
    case event, timer, music, empty

    static func choose(_ now: IslandActivity) -> SmallPill {
        // Of two countdowns, the one that ends first matters more.
        if let event = now.secondsToEvent, event <= now.secondsOnTimer ?? .infinity { return .event }
        if now.secondsOnTimer != nil || now.isTimerPaused { return .timer }
        return now.isMusicPlaying ? .music : .empty
    }
}

/// The rows of the open pill, always in this order so that nothing moves about.
enum IslandRow: Hashable {
    case music
    case events(Int)
    /// The timer, microphone and battery share the bottom row.
    case controls
    case nothing

    static let eventHeight: CGFloat = 32, eventSpacing: CGFloat = 10
    static let spacing: CGFloat = 12, margin: CGFloat = 16

    var height: CGFloat {
        switch self {
        case .music: return 44
        case .events(let count): return CGFloat(count) * (Self.eventHeight + Self.eventSpacing) - Self.eventSpacing
        case .controls: return 28
        case .nothing: return 12
        }
    }

    static func height(of rows: [IslandRow]) -> CGFloat {
        rows.map(\.height).reduce(0, +) + CGFloat(rows.count - 1) * spacing + margin * 2
    }
}
