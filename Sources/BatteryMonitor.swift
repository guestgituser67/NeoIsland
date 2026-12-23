import Foundation
import IOKit.ps

struct BatteryState: Equatable {
    var percent: Int
    var isPluggedIn: Bool
    var isCharging: Bool

    var isLow: Bool { percent <= BatteryEventDetector.lowLevel && !isPluggedIn }
}

enum BatteryEvent: Equatable {
    case pluggedIn, unplugged, low
}

/// Turns a stream of battery readings into the few moments worth a pop-up.
struct BatteryEventDetector {
    static let lowLevel = 20
    private var last: BatteryState?
    private var hasWarned = false

    mutating func event(for new: BatteryState) -> BatteryEvent? {
        defer { last = new }
        // The first reading is only a starting point; launching the app isn't news.
        guard let last else { hasWarned = new.isLow; return nil }

        if new.isPluggedIn != last.isPluggedIn {
            hasWarned = new.isLow // The unplugged pop-up already shows the low level.
            return new.isPluggedIn ? .pluggedIn : .unplugged
        }
        if new.isLow, !hasWarned {
            hasWarned = true
            return .low
        }
        if !new.isLow { hasWarned = false }
        return nil
    }
}

/// Reads the battery when macOS says something changed. There is no polling.
final class BatteryMonitor: ObservableObject {
    /// nil on a Mac without a battery, or when the feature is off.
    @Published var state: BatteryState?
    var onEvent: ((BatteryEvent) -> Void)?

    private var detector = BatteryEventDetector()
    private var source: CFRunLoopSource?

    func start() {
        guard source == nil else { return }
        detector = BatteryEventDetector()
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue().refresh()
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        refresh()
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        state = nil
    }

    deinit { stop() }

    /// Also called after waking, in case the charger changed while asleep.
    func refresh() {
        guard source != nil else { return }
        let new = Self.read()
        if new != state { state = new }
        if let new, let event = detector.event(for: new) { onEvent?(event) }
    }

    static func read() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for item in list {
            guard let d = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return BatteryState(percent: Int((Double(current) / Double(max) * 100).rounded()),
                                isPluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                                isCharging: d[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }
}
