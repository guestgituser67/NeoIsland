import Foundation
import ServiceManagement

/// The user's choices, saved as they change.
final class Settings: ObservableObject {
    static let widthRange: ClosedRange<Double> = 120...300
    static let topInsetRange: ClosedRange<Double> = 0...60
    static let classReminders = [0, 3, 5, 10]
    static let claudeFinishedChoices = [15, 30, 60, 90]
    static let defaultClaudeFinishedSeconds = 60
    static let defaultWidth = 180.0, defaultTopInset = 2.0

    @Published var pillWidth: Double { didSet { save(pillWidth, "pillWidth") } }
    @Published var topInset: Double { didSet { save(topInset, "topInset") } }
    @Published var liquidEffects: LiquidEffects { didSet { save(liquidEffects.rawValue, "liquidEffects") } }
    @Published var showsMusic: Bool { didSet { save(showsMusic, "showsMusic") } }
    @Published var showsBattery: Bool { didSet { save(showsBattery, "showsBattery") } }
    /// Whether the battery is a button for Low Power Mode.
    @Published var switchesLowPower: Bool { didSet { save(switchesLowPower, "switchesLowPower") } }
    @Published var showsTimer: Bool { didSet { save(showsTimer, "showsTimer") } }
    @Published var showsCalendar: Bool { didSet { save(showsCalendar, "showsCalendar") } }
    @Published var showsClasses: Bool { didSet { save(showsClasses, "showsClasses") } }
    /// Minutes before a class. 0 is off.
    @Published var classReminder: Int { didSet { save(classReminder, "classReminder") } }
    @Published var showsDictation: Bool { didSet { save(showsDictation, "showsDictation") } }
    @Published var dictationShortcut: Shortcut { didSet { save(dictationShortcut.stored, "dictationShortcut") } }
    @Published var showsClaude: Bool { didSet { save(showsClaude, "showsClaude") } }
    /// How long "Finished" stays, counted from when Claude finished.
    @Published var claudeFinishedSeconds: Int { didSet { save(claudeFinishedSeconds, "claudeFinishedSeconds") } }
    @Published var showsShelf: Bool { didSet { save(showsShelf, "showsShelf") } }
    @Published var hidesInFullScreen: Bool { didSet { save(hidesInFullScreen, "hidesInFullScreen") } }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            let value = defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
            return min(max(value, range.lowerBound), range.upperBound).rounded()
        }
        func flag(_ key: String) -> Bool { defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key) }
        pillWidth = number("pillWidth", Self.defaultWidth, Self.widthRange)
        topInset = number("topInset", Self.defaultTopInset, Self.topInsetRange)
        liquidEffects = defaults.string(forKey: "liquidEffects").flatMap(LiquidEffects.init) ?? .subtle
        showsMusic = flag("showsMusic")
        showsBattery = flag("showsBattery")
        switchesLowPower = flag("switchesLowPower")
        showsTimer = flag("showsTimer")
        showsCalendar = flag("showsCalendar")
        showsClasses = flag("showsClasses")
        classReminder = (defaults.object(forKey: "classReminder") as? Int).flatMap { Self.classReminders.contains($0) ? $0 : nil } ?? 5
        showsDictation = flag("showsDictation")
        dictationShortcut = Shortcut(stored: defaults.object(forKey: "dictationShortcut")) ?? .standard
        showsClaude = flag("showsClaude")
        claudeFinishedSeconds = (defaults.object(forKey: "claudeFinishedSeconds") as? Int)
            .flatMap { Self.claudeFinishedChoices.contains($0) ? $0 : nil } ?? Self.defaultClaudeFinishedSeconds
        showsShelf = flag("showsShelf")
        hidesInFullScreen = flag("hidesInFullScreen")
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }
}

/// Launch at login. macOS keeps the real setting, so it is always read back, never remembered here.
final class LoginItem: ObservableObject {
    @Published private(set) var isOn = false
    @Published private(set) var needsApproval = false
    @Published private(set) var problem: String?

    init() { refresh() }

    func refresh() {
        let status = SMAppService.mainApp.status
        needsApproval = status == .requiresApproval
        isOn = status == .enabled || needsApproval
    }

    func set(_ on: Bool) {
        problem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = error.localizedDescription
        }
        refresh()
    }
}
