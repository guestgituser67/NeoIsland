import AppKit
import AVFoundation
import SwiftUI

/// Listens for the next key press in the Settings window and turns it into a shortcut.
final class ShortcutRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var problem: Shortcut.Problem?

    private let whileRecording: (Bool) -> Void
    private var monitor: Any?
    private var focusObserver: NSObjectProtocol?
    private var onChange: ((Shortcut) -> Void)?

    /// `whileRecording` is told when recording starts and stops, to free the current shortcut meanwhile.
    init(whileRecording: @escaping (Bool) -> Void = { _ in }) { self.whileRecording = whileRecording }

    func start(onChange: @escaping (Shortcut) -> Void) {
        stop()
        problem = nil
        self.onChange = onChange
        isRecording = true
        whileRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.record(Shortcut(event: event))
            return nil // Otherwise ⌘W, for one, would close the window.
        }
        focusObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stop()
        }
    }

    func record(_ shortcut: Shortcut) {
        if shortcut == .escape { return stop() }
        problem = shortcut.problem()
        guard problem == nil else { return } // Keep listening for another try.
        let onChange = onChange
        stop()
        onChange?(shortcut)
    }

    func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        monitor = nil
        focusObserver = nil
        onChange = nil
        isRecording = false
        whileRecording(false)
    }

    deinit { stop() }
}

/// The current permissions. macOS keeps the real settings, so they are always read back.
final class DictationPermissions: ObservableObject {
    @Published private(set) var microphone = AVAuthorizationStatus.notDetermined
    @Published private(set) var canInsert = false

    init() { refresh() }

    func refresh() {
        microphone = Microphone.access
        canInsert = AXIsProcessTrusted()
    }
}

/// The dictation section of the Settings window.
struct DictationSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var dictation: DictationController
    @ObservedObject var recorder: ShortcutRecorder
    @ObservedObject var permissions: DictationPermissions

    var body: some View {
        Section {
            LabeledContent("Shortcut") {
                Button(recorder.isRecording ? "Type a shortcut…" : settings.dictationShortcut.display) {
                    recorder.isRecording ? recorder.stop() : recorder.start { settings.dictationShortcut = $0 }
                }
            }
            if let problem = recorder.problem ?? (recorder.isRecording ? nil : dictation.shortcutProblem) {
                Text(problem.message).foregroundStyle(.red)
            }
            permission("Microphone", granted: permissions.microphone == .authorized,
                       missing: permissions.microphone == .notDetermined ? "Asked for on first use" : nil) {
                DictationController.openSettings(for: .microphone)
            }
            permission("Insert text in other apps", granted: permissions.canInsert, missing: nil) {
                DictationController.requestAccessibility()
            }
        } header: {
            Text("Dictation")
        } footer: {
            Text("Your voice is turned into text on this Mac. Press the shortcut to start and again to insert the text, or Escape to cancel.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func permission(_ title: String, granted: Bool, missing: String?, allow: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            if granted {
                Text("Allowed").foregroundStyle(.secondary)
            } else if let missing {
                Text(missing).foregroundStyle(.secondary)
            } else {
                Button("Allow…", action: allow)
            }
        }
    }
}

extension Shortcut.Problem {
    var message: String {
        switch self {
        case .needsModifier: return "Include Control or Option, or use a function key."
        case .usedByMacOS: return "macOS already uses this shortcut. Choose another."
        case .refused: return "macOS didn't accept this shortcut. Choose another."
        }
    }
}
