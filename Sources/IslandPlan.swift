import CoreGraphics
import Foundation

/// Decides what the pill shows when several things are going on. It knows nothing about windows or
/// views, so every combination can be tested.

/// What is going on right now.
struct IslandActivity: Equatable {
    /// Only set in the minutes before a class for which a reminder was asked.
    var secondsToClass: TimeInterval?
    /// Only set in the ten minutes before the next event.
    var secondsToEvent: TimeInterval?
    /// Only set while the timer is running.
    var secondsOnTimer: TimeInterval?
    var isTimerPaused = false
    var claude: ClaudeState?
    var isMusicPlaying = false
    var fileCount = 0
}

/// The one thing the small pill shows: an icon on the left and a short value on the right.
enum SmallPill: Equatable {
    case schoolClass, event, timer, claude(ClaudeState), music, files(Int), empty

    /// A countdown this close to its end can't wait, not even for Claude.
    static let lastMoments: TimeInterval = 2 * 60

    static func choose(_ now: IslandActivity) -> SmallPill {
        if now.secondsToClass != nil { return .schoolClass } // Asked for, short, and there is a room to get to.
        // Of two countdowns, the one that ends first matters more.
        let event = now.secondsToEvent ?? .infinity, timer = now.secondsOnTimer ?? .infinity
        let countdown: SmallPill? = min(event, timer) == .infinity ? nil : event <= timer ? .event : .timer

        if let countdown, min(event, timer) <= lastMoments { return countdown }
        if now.claude == .waiting { return .claude(.waiting) }
        if let countdown { return countdown }
        if let claude = now.claude { return .claude(claude) }
        if now.isTimerPaused { return .timer }
        if now.isMusicPlaying { return .music }
        return now.fileCount > 0 ? .files(now.fileCount) : .empty
    }
}

/// The rows of the open pill, always in this order so that nothing moves about.
enum IslandRow: Hashable {
    case music
    case classes(Int)
    case events(Int)
    case claude
    case shelf
    /// The timer, microphone and battery share the bottom row.
    case controls
    case nothing

    static let eventHeight: CGFloat = 32, eventSpacing: CGFloat = 10
    static let spacing: CGFloat = 12, margin: CGFloat = 16

    var height: CGFloat {
        switch self {
        case .music, .shelf: return 44
        case .classes(let count), .events(let count): return CGFloat(count) * (Self.eventHeight + Self.eventSpacing) - Self.eventSpacing
        case .claude, .controls: return 28
        case .nothing: return 12
        }
    }

    static func height(of rows: [IslandRow]) -> CGFloat {
        rows.map(\.height).reduce(0, +) + CGFloat(rows.count - 1) * spacing + margin * 2
    }
}
