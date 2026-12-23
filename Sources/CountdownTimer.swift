import AppKit

/// The countdown. It remembers when it should end instead of counting ticks, so it can't
/// drift, and time spent asleep still counts.
final class CountdownTimer: ObservableObject {
    enum Phase: Equatable { case idle, running, paused, finished }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var secondsLeft = 0
    @Published var customMinutes = 10
    private(set) var minutes = 0
    /// Called when the phase changes, so the island can resize.
    var onChange: (() -> Void)?

    static let presets = [5, 15, 25]
    static let customRange = 1...180

    private let now: () -> TimeInterval
    private var endsAt: TimeInterval = 0
    private var remainingWhenPaused: TimeInterval = 0
    private var ticker: Timer?
    private var activity: NSObjectProtocol?

    /// Seconds since startup, including sleep, and unaffected by changing the Mac's clock.
    static func continuousTime() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    init(now: @escaping () -> TimeInterval = CountdownTimer.continuousTime) { self.now = now }

    var isActive: Bool { phase == .running || phase == .paused }

    func start(minutes: Int) {
        self.minutes = minutes
        begin(TimeInterval(minutes * 60))
    }

    func pause() {
        guard phase == .running else { return }
        remainingWhenPaused = max(endsAt - now(), 0)
        stopTicking()
        setPhase(.paused)
    }

    func resume() {
        guard phase == .paused else { return }
        begin(remainingWhenPaused)
    }

    /// Cancels a countdown or dismisses the finished alert.
    func cancel() {
        stopTicking()
        secondsLeft = 0
        setPhase(.idle)
    }

    /// Recalculates the display. Also called after waking.
    func tick() {
        guard phase == .running else { return }
        ticker?.invalidate()
        let remaining = endsAt - now()
        guard remaining > 0 else {
            stopTicking()
            secondsLeft = 0
            setPhase(.finished)
            return
        }
        let shown = Int(remaining.rounded(.up))
        if shown != secondsLeft { secondsLeft = shown }

        // Wake exactly when the displayed second changes.
        let next = Timer(timeInterval: max(remaining - Double(shown - 1), 0.01), repeats: false) { [weak self] _ in self?.tick() }
        next.tolerance = 0.03
        RunLoop.main.add(next, forMode: .common)
        ticker = next
    }

    /// One step of the custom length: single minutes up to 10, then fives, then tens past an hour.
    static func step(_ minutes: Int, up: Bool) -> Int {
        let reference = up ? minutes : minutes - 1
        let size = reference < 10 ? 1 : reference < 60 ? 5 : 10
        let next = up ? (minutes / size + 1) * size : ((minutes - 1) / size) * size
        return min(max(next, customRange.lowerBound), customRange.upperBound)
    }

    static func format(_ seconds: Int) -> String {
        let (h, m, s) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private func begin(_ duration: TimeInterval) {
        stopTicking()
        endsAt = now() + duration
        // Stops macOS slowing the countdown down in the background. The Mac can still sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Countdown running")
        phase = .running
        tick()
        onChange?()
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func setPhase(_ new: Phase) {
        guard new != phase else { return }
        phase = new
        onChange?()
    }
}

/// Rings a few times, or until dismissed.
final class Alarm {
    private var timer: Timer?
    private var sound: NSSound?

    var isRinging: Bool { timer?.isValid ?? false }

    func start() {
        stop()
        sound = NSSound(named: "Glass")
        sound?.play()
        var ringsLeft = 4
        timer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] timer in
            self?.sound?.stop()
            self?.sound?.play()
            ringsLeft -= 1
            if ringsLeft == 0 { timer.invalidate() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        sound?.stop()
    }
}
