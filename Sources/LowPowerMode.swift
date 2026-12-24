import AppKit

/// Low Power Mode. macOS keeps the real state, so it is always read back, never assumed here.
///
/// Only an administrator may switch it, so this relies on a rule the user can add to
/// /etc/sudoers.d (see README). It allows two exact commands, on and off, without a password.
/// Without the rule nothing is tried, and the button explains the setup instead.
final class LowPowerMode: ObservableObject {
    enum Message: Equatable { case needsSetup, failed(turningOn: Bool) }

    @Published private(set) var isOn = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var isSwitching = false
    /// Shown in the open pill for a few seconds.
    @Published private(set) var message: Message?

    private static let rule = "/etc/sudoers.d/neoisland-low-power"
    private static let setupPage = URL(string: "https://github.com/guestgituser67/NeoIsland#low-power-mode-button")!

    private var target = false
    private var deadline: DispatchWorkItem?
    private var messageEnd: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    /// Also called after waking.
    func refresh() {
        let new = ProcessInfo.processInfo.isLowPowerModeEnabled
        if new != isOn { isOn = new }
        if isSwitching, new == target { finish() }
    }

    func toggle() {
        guard !isSwitching else { return }
        refresh()
        show(nil)
        guard FileManager.default.fileExists(atPath: Self.rule) else { return show(.needsSetup) }

        target = !isOn
        isSwitching = true
        // macOS announces the change itself, and only that counts as success.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refresh()
            if self.isSwitching { self.finish(.failed(turningOn: self.target)) }
        }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)

        let on = target
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let problem = Self.set(on)
            DispatchQueue.main.async {
                // By now it may have been given up on.
                guard let self, let problem, self.deadline === work else { return }
                self.refresh()
                if self.isSwitching { self.finish(problem) }
            }
        }
    }

    func openSetupPage() {
        show(nil)
        NSWorkspace.shared.open(Self.setupPage)
    }

    func dismissMessage() { show(nil) }

    private func finish(_ problem: Message? = nil) {
        deadline?.cancel()
        deadline = nil
        isSwitching = false
        show(problem)
    }

    private func show(_ new: Message?) {
        messageEnd?.cancel()
        messageEnd = nil
        if message != new { message = new }
        guard let new else { return }
        let work = DispatchWorkItem { [weak self] in self?.show(nil) }
        messageEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (new == .needsSetup ? 8 : 4), execute: work)
    }

    /// Returns nil if the command ran. The arguments must match the rule exactly.
    private static func set(_ on: Bool) -> Message? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        // -n never asks for a password. -k ignores one typed earlier in Terminal, so only the rule counts.
        process.arguments = ["-n", "-k", "/usr/bin/pmset", "-a", "lowpowermode", on ? "1" : "0"]
        process.environment = ["LC_ALL": "C"]
        let errors = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        do { try process.run() } catch { return .failed(turningOn: on) }
        let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus == 0 { return nil }
        // sudo refused: the rule is there, but not for this user.
        return text.contains("sudo:") ? .needsSetup : .failed(turningOn: on)
    }
}
