import AppKit

/// The dictation feature: the session and the keys that control it.
final class DictationController: ObservableObject {
    let session: DictationSession
    /// Why the shortcut isn't working, for Settings.
    @Published private(set) var shortcutProblem: Shortcut.Problem?
    /// Called when the phase changes, so the island can resize.
    var onChange: (() -> Void)?
    /// Dictation must never listen without the pill showing it.
    var canShow: () -> Bool = { true }

    /// Frees the current shortcut while a new one is being typed in Settings.
    var isShortcutPaused = false { didSet { registerShortcut() } }

    private var shortcut: Shortcut?
    private var toggleKey: HotKey?
    /// Exists only during a dictation, so Escape works normally the rest of the time.
    private var escapeKey: HotKey?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(session: DictationSession = .standard()) {
        self.session = session
        session.onChange = { [weak self] in
            guard let self else { return }
            if !self.session.isActive {
                self.escapeKey = nil
            } else if self.escapeKey == nil {
                self.escapeKey = HotKey(.escape) { [weak self] in self?.session.cancel() }
            }
            self.onChange?()
        }
    }

    /// Safe to call again whenever a setting changes.
    func start(shortcut: Shortcut) {
        guard shortcut != self.shortcut else { return }
        self.shortcut = shortcut
        registerShortcut()
        guard observers.isEmpty else { return }
        // Whenever the pill goes out of sight: sleep, a dark display, another user, or the lock screen.
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [(workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
                               (workspace, NSWorkspace.sessionDidResignActiveNotification),
                               (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"))] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.session.cancel() }))
        }
    }

    func stop() {
        session.cancel()
        shortcut = nil
        registerShortcut()
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }

    private func registerShortcut() {
        toggleKey = nil
        shortcutProblem = nil
        guard let shortcut, !isShortcutPaused else { return }
        shortcutProblem = shortcut.problem()
        guard shortcutProblem == nil else { return }
        toggleKey = HotKey(shortcut) { [weak self] in self?.toggle() }
        if toggleKey == nil { shortcutProblem = .refused }
    }

    func toggle() {
        if session.isActive || canShow() { session.toggle() } else { NSSound.beep() }
    }

    static func openSettings(for pane: PrivacyPane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") { NSWorkspace.shared.open(url) }
    }

    enum PrivacyPane: String { case microphone = "Privacy_Microphone", accessibility = "Privacy_Accessibility" }

    /// Adds the app to the Accessibility list, which macOS does only by showing its own prompt.
    static func requestAccessibility() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }
}

extension DictationSession {
    static func standard() -> DictationSession {
        var recognizer: SpeechRecognizing?
        if #available(macOS 26, *) { recognizer = OnDeviceRecognizer() }
        return DictationSession(recognizer: recognizer, microphone: Microphone(), inserter: TextInserter())
    }
}
