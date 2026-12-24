import AppKit
import SwiftUI

enum LiquidEffects: String, CaseIterable {
    case off, subtle, playful

    var title: String { rawValue.capitalized }

    /// How far from the pill a dragged file starts to pull on it, and by how much at most.
    fileprivate var reach: CGFloat { self == .playful ? 130 : 95 }
    fileprivate var maxPull: CGFloat { self == .playful ? 26 : 16 }
    fileprivate var maxDent: CGFloat { self == .playful ? 4 : 2.8 }
    fileprivate var gulp: CGFloat { self == .playful ? 9 : 6 }

    /// Both springs come to rest in under half a second; the playful one swings further on the way.
    fileprivate var damping: CGFloat { self == .playful ? 0.4 : 0.55 }
    fileprivate var frequency: CGFloat { self == .playful ? 31 : 24 }
}

/// How the pill's outline differs from its normal shape at one moment. Only ever drawn: hovering
/// and clicking go by the normal shape. Coordinates are SwiftUI's, with y pointing down.
struct LiquidDeform: Equatable {
    /// A place on the outline: -1...1 across from the middle and 0...1 down, so it stays on the
    /// outline while the pill changes size.
    typealias Anchor = CGPoint

    var pull = CGVector.zero
    var pullDirection = CGVector(dx: 0, dy: 1)
    var pullAnchor = Anchor.zero

    /// Points inwards. Negative while it swings back out.
    var dent: CGFloat = 0
    var dentDirection = CGVector(dx: 0, dy: -1)
    var dentAnchor = Anchor.zero

    var gulp: CGFloat = 0
    var gulpAnchor = Anchor.zero

    var isAtRest: Bool { pull == .zero && dent == 0 && gulp == 0 }
}

/// The black shape. Its ordinary outline is bent by smooth fields, so it is always one closed
/// curve: nothing can come off, and nothing can fold into a corner.
struct LiquidPill: Shape {
    var radius: CGFloat
    var deform: LiquidDeform

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let normal = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        guard !deform.isAtRest, rect.width > 0, rect.height > 0 else { return normal }

        var bent = Path()
        var last = CGPoint.zero, start = CGPoint.zero
        // Steps this short can't be told from a curve.
        func add(length: CGFloat, _ point: (CGFloat) -> CGPoint) {
            let steps = max(Int((length / 2).rounded(.up)), 1)
            for i in 1...steps { bent.addLine(to: moved(point(CGFloat(i) / CGFloat(steps)), in: rect)) }
        }
        func line(to end: CGPoint) {
            let from = last
            add(length: hypot(end.x - from.x, end.y - from.y)) { t in
                CGPoint(x: from.x + (end.x - from.x) * t, y: from.y + (end.y - from.y) * t)
            }
            last = end
        }
        func curve(to end: CGPoint, _ a: CGPoint, _ b: CGPoint) {
            let from = last
            let length = hypot(a.x - from.x, a.y - from.y) + hypot(b.x - a.x, b.y - a.y) + hypot(end.x - b.x, end.y - b.y)
            add(length: length) { t in
                let s = 1 - t
                let (k0, k1, k2, k3) = (s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t)
                return CGPoint(x: k0 * from.x + k1 * a.x + k2 * b.x + k3 * end.x,
                               y: k0 * from.y + k1 * a.y + k2 * b.y + k3 * end.y)
            }
            last = end
        }
        normal.forEach { element in
            switch element {
            case .move(let to):
                bent.move(to: moved(to, in: rect))
                (last, start) = (to, to)
            case .line(let to): line(to: to)
            case .quadCurve(let to, let c):
                curve(to: to, CGPoint(x: last.x + (c.x - last.x) * 2 / 3, y: last.y + (c.y - last.y) * 2 / 3),
                      CGPoint(x: to.x + (c.x - to.x) * 2 / 3, y: to.y + (c.y - to.y) * 2 / 3))
            case .curve(let to, let a, let b): curve(to: to, a, b)
            case .closeSubpath:
                if last != start { line(to: start) }
                bent.closeSubpath()
            }
        }
        return bent
    }

    private func moved(_ p: CGPoint, in rect: CGRect) -> CGPoint {
        func place(_ a: LiquidDeform.Anchor) -> CGPoint {
            CGPoint(x: rect.midX + a.x * rect.width / 2, y: rect.minY + a.y * rect.height)
        }
        /// 1 at the anchor, fading smoothly with distance along and across a direction.
        func weight(_ anchor: LiquidDeform.Anchor, _ direction: CGVector, along: CGFloat, across: CGFloat) -> CGFloat {
            let a = place(anchor), dx = p.x - a.x, dy = p.y - a.y
            let l = (dx * direction.dx + dy * direction.dy) / along
            let c = (dy * direction.dx - dx * direction.dy) / across
            return exp(-(l * l + c * c) / 2)
        }
        /// The ends of the small pill are much shorter than its bottom, so what happens there is narrower.
        func across(_ direction: CGVector, bottom: CGFloat) -> CGFloat {
            let side = min(bottom, rect.height * 0.8)
            return side + (bottom - side) * direction.dy * direction.dy
        }
        var x: CGFloat = 0, y: CGFloat = 0

        if deform.pull != .zero {
            let strength = hypot(deform.pull.dx, deform.pull.dy)
            // Reaching further back the stronger the pull is what keeps the outline from folding.
            let w = weight(deform.pullAnchor, deform.pullDirection, along: 10 + strength, across: across(deform.pullDirection, bottom: 24))
            x += deform.pull.dx * w
            y += deform.pull.dy * w
        }
        if deform.dent != 0 {
            let w = weight(deform.dentAnchor, deform.dentDirection, along: 14, across: across(deform.dentDirection, bottom: 15))
            x += deform.dentDirection.dx * deform.dent * w
            y += deform.dentDirection.dy * deform.dent * w
        }
        if deform.gulp != 0 {
            // The bottom drops while the sides are drawn in, as if swallowing.
            let fromAnchor = (p.x - place(deform.gulpAnchor).x) / (rect.width * 0.22)
            y += deform.gulp * exp(-fromAnchor * fromAnchor / 2)
            let sideways = (p.x - rect.midX) / (rect.width / 2)
            x -= deform.gulp * 0.4 * sideways * sideways * sideways * sin(.pi * min(max((p.y - rect.minY) / rect.height, 0), 1))
        }
        // Nothing moves the top edge up or down.
        let depth = min(max((p.y - rect.minY) / (rect.height * 0.6), 0), 1)
        return CGPoint(x: p.x + x, y: p.y + y * depth * depth * (3 - 2 * depth))
    }
}

/// Redrawn on its own, so the contents of the pill are left alone while its outline moves.
struct LiquidBackground: View {
    @ObservedObject var liquid: LiquidMotion
    let radius: CGFloat

    var body: some View {
        LiquidPill(radius: radius, deform: liquid.deform).fill(Color.black).allowsHitTesting(false)
    }
}

/// Moves the outline with springs. The display link exists only while something is moving.
final class LiquidMotion: NSObject, ObservableObject {
    @Published private(set) var deform = LiquidDeform()

    var effects = LiquidEffects.off {
        didSet { if effects != oldValue { reset() } }
    }
    /// The view whose display sets the pace.
    weak var view: NSView?

    private struct Spring {
        var value: CGFloat = 0, velocity: CGFloat = 0, target: CGFloat = 0

        mutating func step(_ dt: CGFloat, _ effects: LiquidEffects) {
            let w = effects.frequency
            velocity += ((target - value) * w * w - 2 * effects.damping * w * velocity) * dt
            value += velocity * dt
        }

        /// The push that makes a resting spring swing out to `peak` before it returns.
        mutating func kick(to peak: CGFloat, _ effects: LiquidEffects) {
            let z = effects.damping, r = sqrt(1 - z * z)
            velocity = peak * effects.frequency * exp(z / r * atan2(r, z))
        }

        func isSettled(_ effects: LiquidEffects) -> Bool {
            hypot(value - target, velocity / effects.frequency) < 0.15
        }
    }

    private var pullX = Spring(), pullY = Spring(), dent = Spring(), gulp = Spring()
    private var pullAnchor = CGPoint.zero
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval?

    var isPulled: Bool { pullX.target != 0 || pullY.target != 0 }

    // MARK: What can happen. Points are on the screen, with y pointing up; `pill` is its normal shape there.

    func pull(toward p: CGPoint, pill: CGRect, radius: CGFloat) {
        guard effects != .off else { return }
        let x = p.x - pill.midX, y = pill.maxY - p.y
        let r = min(radius, pill.width / 2, pill.height / 2)
        // The nearest point of the outline is `r` away from the nearest point of the core.
        let core = CGPoint(x: min(max(x, r - pill.width / 2), pill.width / 2 - r), y: min(max(y, r), pill.height - r))
        let away = hypot(x - core.x, y - core.y), distance = away - r
        guard distance > 0, distance < effects.reach else { return release() }

        let out = CGVector(dx: (x - core.x) / away, dy: (y - core.y) / away)
        let closeness = 1 - distance / effects.reach
        let amount = effects.maxPull * closeness * closeness
        pullX.target = out.dx * amount
        pullY.target = max(out.dy, 0) * amount // Never up, past the top edge.
        guard isPulled else { return start() }

        let length = hypot(pullX.target, pullY.target)
        pullAnchor = CGPoint(x: (core.x + out.dx * r) / (pill.width / 2), y: (core.y + out.dy * r) / pill.height)
        deform.pullDirection = CGVector(dx: pullX.target / length, dy: pullY.target / length)
        if hypot(pullX.value, pullY.value) < 0.5 { deform.pullAnchor = pullAnchor }
        start()
    }

    func release() {
        guard isPulled else { return }
        (pullX.target, pullY.target) = (0, 0)
        start()
    }

    /// `movement` is how far the pointer travelled in its last step, which brought it to `p`.
    func bump(at p: CGPoint, movement: CGVector, pill: CGRect, radius: CGFloat) {
        guard effects != .off else { return }
        // The edge it came through is the one it crossed last.
        var hits: [(time: CGFloat, inward: CGVector, speed: CGFloat)] = []
        if movement.dx > 0 { hits.append(((p.x - pill.minX) / movement.dx, CGVector(dx: 1, dy: 0), movement.dx)) }
        if movement.dx < 0 { hits.append(((pill.maxX - p.x) / -movement.dx, CGVector(dx: -1, dy: 0), -movement.dx)) }
        if movement.dy > 0 { hits.append(((p.y - pill.minY) / movement.dy, CGVector(dx: 0, dy: -1), movement.dy)) }
        if movement.dy < 0 { hits.append(((pill.maxY - p.y) / -movement.dy, .zero, 0)) } // The top stays steady.
        guard let hit = hits.min(by: { $0.time < $1.time }), hit.speed >= 1 else { return }

        let time = max(hit.time, 0)
        let contact = CGPoint(x: p.x - movement.dx * time - pill.midX, y: pill.maxY - (p.y - movement.dy * time))
        if hit.inward.dx != 0 {
            deform.dentAnchor = CGPoint(x: -hit.inward.dx, y: min(max(contact.y / pill.height, 0.35), 0.65))
        } else {
            let flat = 1 - radius / pill.width
            deform.dentAnchor = CGPoint(x: min(max(contact.x / (pill.width / 2), -flat), flat), y: 1)
        }
        // Mostly straight in, leaning the way the pointer was going.
        let speed = hypot(movement.dx, movement.dy)
        let lean = CGVector(dx: hit.inward.dx + 0.35 * movement.dx / speed, dy: hit.inward.dy - 0.35 * movement.dy / speed)
        let length = hypot(lean.dx, lean.dy)
        deform.dentDirection = CGVector(dx: lean.dx / length, dy: lean.dy / length)
        dent.value = 0
        dent.kick(to: effects.maxDent * (1 - exp(-hit.speed / 12)), effects)
        start()
    }

    func swallow(at p: CGPoint, pill: CGRect) {
        guard effects != .off else { return }
        release()
        deform.gulpAnchor = CGPoint(x: min(max((p.x - pill.midX) / (pill.width / 2), -0.5), 0.5), y: 1)
        gulp.kick(to: effects.gulp, effects)
        start()
    }

    func reset() {
        stop()
        (pullX, pullY, dent, gulp) = (Spring(), Spring(), Spring(), Spring())
        if !deform.isAtRest { deform = LiquidDeform() }
    }

    // MARK: Running

    private func start() {
        guard link == nil, let view else { return }
        lastFrame = nil
        let new = view.displayLink(target: self, selector: #selector(tick))
        new.add(to: .main, forMode: .common)
        link = new
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let elapsed = min(max(link.targetTimestamp - (lastFrame ?? link.timestamp), 0), 0.05)
        lastFrame = link.targetTimestamp
        let steps = max(Int((elapsed * 480).rounded(.up)), 1)
        for _ in 0..<steps {
            let dt = CGFloat(elapsed) / CGFloat(steps)
            pullX.step(dt, effects)
            pullY.step(dt, effects)
            dent.step(dt, effects)
            gulp.step(dt, effects)
        }

        var next = deform
        if isPulled {
            // Glide round the outline rather than jump when the file moves fast.
            let share = 1 - exp(-CGFloat(elapsed) * 35)
            next.pullAnchor.x += (pullAnchor.x - next.pullAnchor.x) * share
            next.pullAnchor.y += (pullAnchor.y - next.pullAnchor.y) * share
        }
        let isDone = [pullX, pullY, dent, gulp].allSatisfy { $0.isSettled(effects) }
            && (!isPulled || hypot(pullAnchor.x - next.pullAnchor.x, pullAnchor.y - next.pullAnchor.y) < 0.005)
        if isDone {
            for spring in [\LiquidMotion.pullX, \.pullY, \.dent, \.gulp] {
                self[keyPath: spring].value = self[keyPath: spring].target
                self[keyPath: spring].velocity = 0
            }
            stop()
        }
        next.pull = limited(CGVector(dx: pullX.value, dy: pullY.value), direction: next.pullDirection)
        next.dent = dent.value
        next.gulp = gulp.value
        if next != deform { deform = next }
    }

    /// Springing back overshoots inwards. Keep that small enough never to reach the text.
    private func limited(_ pull: CGVector, direction: CGVector) -> CGVector {
        let outward = pull.dx * direction.dx + pull.dy * direction.dy
        guard outward < 0 else { return pull }
        let limit: CGFloat = 3.5
        let scale = limit * tanh(-outward / limit) / -outward
        return CGVector(dx: pull.dx * scale, dy: pull.dy * scale)
    }
}

/// Notices a file being dragged near the pill, before it reaches either window. Watching the mouse
/// needs no permission, and events only arrive while a button is held down.
final class NearbyFileDrag {
    /// The pointer moved with a file in tow. Only called within `isClose`, and once on leaving it.
    var onMove: (() -> Void)?
    var onEnd: (() -> Void)?
    var isClose: () -> Bool = { false }

    private let pasteboard = NSPasteboard(name: .drag)
    private var monitor: Any?
    /// Every new drag changes this number.
    private var countBefore = 0
    private var isFile = false
    private var wasClose = false
    private var releaseCheck: Timer?

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if isOn {
                countBefore = pasteboard.changeCount
                monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] in
                    self?.handle($0.type)
                }
            } else {
                monitor.map(NSEvent.removeMonitor)
                monitor = nil
                end()
            }
        }
    }

    private func handle(_ type: NSEvent.EventType) {
        guard type == .leftMouseDragged else { return end() }
        let close = isClose()
        defer { wasClose = close && isFile }
        guard close else {
            if wasClose { onMove?() }
            stopChecking()
            return
        }
        if !isFile {
            // Only the kind of thing is looked at here, never the file itself.
            isFile = pasteboard.changeCount != countBefore && pasteboard.types?.contains(.fileURL) == true
        }
        guard isFile else { return }
        if releaseCheck == nil {
            // In case the end of the drag is never reported.
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                if NSEvent.pressedMouseButtons & 1 == 0 { self?.end() }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            releaseCheck = timer
        }
        onMove?()
    }

    private func end() {
        stopChecking()
        countBefore = pasteboard.changeCount
        if isFile { onEnd?() }
        (isFile, wasClose) = (false, false)
    }

    private func stopChecking() {
        releaseCheck?.invalidate()
        releaseCheck = nil
    }
}
