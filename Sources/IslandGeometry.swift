import CoreGraphics
import Foundation

/// Size of the pill in one of its states.
struct PillSize: Equatable {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat
}

/// Where the pill sits on screen, in AppKit coordinates (origin at the bottom left).
/// Hover and click decisions use the pill's *target* size, never the half-animated one,
/// which is what stops it flickering while the spring is moving.
struct PillGeometry: Equatable {
    var screen: CGRect
    var topInset: CGFloat

    /// How far outside the open pill the mouse may stray before it counts as leaving.
    static let leaveMargin: CGFloat = 8

    func rect(_ size: PillSize) -> CGRect {
        CGRect(x: screen.midX - size.width / 2,
               y: screen.maxY - topInset - size.height,
               width: size.width, height: size.height)
    }

    /// True only on the visible rounded shape, not in its transparent corners.
    func contains(_ p: CGPoint, _ size: PillSize) -> Bool {
        let r = rect(size)
        // The screen's very top row reports y == maxY, so include the edges.
        guard p.x >= r.minX, p.x <= r.maxX, p.y >= r.minY, p.y <= r.maxY else { return false }
        let radius = min(size.radius, size.width / 2, size.height / 2)
        let dx = max(r.minX + radius - p.x, p.x - (r.maxX - radius), 0)
        let dy = max(r.minY + radius - p.y, p.y - (r.maxY - radius), 0)
        return dx * dx + dy * dy <= radius * radius
    }

    /// The shape's bounds, stretched to the top of the screen when the gap is too small to aim
    /// for, so pushing the pointer against the edge still reaches the pill.
    func hoverRect(_ size: PillSize) -> CGRect {
        var r = rect(size)
        if topInset <= Self.leaveMargin { r.size.height = screen.maxY - r.minY }
        return r
    }

    /// Inside those bounds, including the screen's very top row, which reports y == maxY.
    func isInHoverRect(_ p: CGPoint, _ size: PillSize) -> Bool {
        hoverRect(size).insetBy(dx: 0, dy: -1).contains(p)
    }

    /// Hovering is a little more generous than clicking: it includes the gap above the pill.
    func isHovered(_ p: CGPoint, _ size: PillSize) -> Bool {
        if contains(p, size) { return true }
        let r = rect(size)
        let inset = min(size.radius, size.width / 2)
        return p.y > r.maxY && p.y <= hoverRect(size).maxY && p.x >= r.minX + inset && p.x <= r.maxX - inset
    }

    func isNear(_ p: CGPoint, _ size: PillSize) -> Bool {
        rect(size).insetBy(dx: -Self.leaveMargin, dy: -Self.leaveMargin).contains(p)
    }
}

enum FullScreenDetector {
    struct Window {
        var pid: Int, layer: Int, bounds: CGRect

        init(pid: Int, layer: Int, bounds: CGRect) { (self.pid, self.layer, self.bounds) = (pid, layer, bounds) }

        /// Reads one entry of macOS's window list. Returns nil for an invisible window: some apps
        /// keep one as big as the screen, and it covers nothing.
        init?(info: [String: Any]) {
            guard let pid = info[kCGWindowOwnerPID as String] as? Int,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  info[kCGWindowAlpha as String] as? Double ?? 1 > 0.01 else { return nil }
            self.init(pid: pid, layer: layer, bounds: bounds)
        }
    }

    /// Ordinary windows can't cover the menu bar, so an app whose windows reach from the very
    /// top of the display to the very bottom is full screen. Windows are considered per app
    /// because some, like Chrome, build a full-screen window out of several strips. Width isn't
    /// required to match, so Split View counts too.
    /// `topSlack` is how far below the top edge still counts as "the very top".
    static func isFullScreen(display: CGRect, topSlack: CGFloat, windows: [Window]) -> Bool {
        let candidates = windows.filter {
            $0.layer == 0 && $0.bounds.width >= display.width * 0.2
                && $0.bounds.minX >= display.minX - 1 && $0.bounds.maxX <= display.maxX + 1
                && $0.bounds.minY >= display.minY - 1 && $0.bounds.maxY <= display.maxY + 1
        }
        return Dictionary(grouping: candidates, by: \.pid).values.contains { group in
            let top = group.map(\.bounds.minY).min()!
            let bottom = group.map(\.bounds.maxY).max()!
            return top <= display.minY + topSlack + 0.5 && bottom >= display.maxY - 0.5
        }
    }
}
