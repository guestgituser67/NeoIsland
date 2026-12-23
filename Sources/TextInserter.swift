import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Where the keyboard was pointing at one moment.
struct FocusedField: Equatable {
    enum Kind { case text, password, other, unknown }
    var pid: pid_t
    var kind: Kind
    /// Tells two fields in the same app apart.
    var id: AnyHashable?
    /// How much text is in it, if the app says.
    var length: Int?
}

/// Why dictated text was copied instead of inserted.
enum CopyReason: Equatable {
    case needsPermission, passwordField, cursorMoved, unknownField, clipboardUnreadable, pasteIgnored
}

protocol TextInserting: AnyObject {
    func currentField() -> FocusedField
    /// Returns nil once the text is in, or the reason it was copied instead.
    @MainActor func insert(_ text: String, startedIn start: FocusedField) async -> CopyReason?
}

/// Inserts text by pasting, the one method that works the same in native apps, browsers,
/// Electron apps and Terminal.
final class TextInserter: TextInserting {
    private static let pasteTimeout: TimeInterval = 1.5
    /// Long enough for the app to finish pasting, and for a clipboard manager that looked first.
    private static let holdAfterRead: TimeInterval = 0.4

    private let pasteboard: NSPasteboard
    private let mayPressKeys: () -> Bool
    private let readFocus: () -> FocusedField
    private let pressPaste: () -> Void

    init(pasteboard: NSPasteboard = .general, mayPressKeys: @escaping () -> Bool = { AXIsProcessTrusted() },
         readFocus: @escaping () -> FocusedField = Focus.read, pressPaste: @escaping () -> Void = Keyboard.pressPaste) {
        self.pasteboard = pasteboard
        self.mayPressKeys = mayPressKeys
        self.readFocus = readFocus
        self.pressPaste = pressPaste
    }

    func currentField() -> FocusedField { readFocus() }

    /// Decides whether pasting is safe. When in doubt, the answer is no.
    static func obstacle(mayPressKeys: Bool, start: FocusedField, now: FocusedField) -> CopyReason? {
        if start.kind == .password || now.kind == .password { return .passwordField }
        if !mayPressKeys { return .needsPermission }
        if now.pid != start.pid { return .cursorMoved }
        if now.kind == .unknown { return .unknownField }
        // Chrome and Electron describe their fields only a moment after the first question, so a
        // start that wasn't recognised as a field proves nothing.
        if start.kind == .text, start.id != now.id { return .cursorMoved }
        return nil
    }

    @MainActor func insert(_ text: String, startedIn start: FocusedField) async -> CopyReason? {
        await Keyboard.modifiersReleased()
        let field = readFocus()
        if let reason = Self.obstacle(mayPressKeys: mayPressKeys(), start: start, now: field) { return copy(text, reason) }
        guard let loan = ClipboardLoan(text, on: pasteboard) else { return copy(text, .clipboardUnreadable) }
        // Some clipboard managers look at once. Then a read says nothing about the paste.
        try? await Task.sleep(nanoseconds: 100_000_000)
        let wasReadByOthers = loan.wasRead
        pressPaste()
        let deadline = Date(timeIntervalSinceNow: Self.pasteTimeout)
        while !loan.wasRead || wasReadByOthers, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        guard loan.wasRead else { return copy(text, .pasteIgnored) }
        if wasReadByOthers, let before = field.length, readFocus().length == before { return copy(text, .pasteIgnored) }
        try? await Task.sleep(nanoseconds: UInt64(Self.holdAfterRead * 1e9))
        loan.giveBack()
        return nil
    }

    private func copy(_ text: String, _ reason: CopyReason) -> CopyReason {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
        return reason
    }
}

enum Focus {
    /// Asks macOS what has the keyboard. Never shows a permission prompt.
    static func read() -> FocusedField {
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        // Password fields in native apps, Safari, Chrome, Electron and Firefox all switch this on.
        let isSecure = IsSecureEventInputEnabled()
        guard AXIsProcessTrusted() else { return FocusedField(pid: frontmost, kind: isSecure ? .password : .unknown) }

        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3) // For every request: a stuck app must not freeze the island.
        let app = AXUIElementCreateApplication(frontmost)
        _ = attribute(app, kAXRoleAttribute) // Chrome and Electron describe their contents only once asked this.
        guard let found = attribute(system, kAXFocusedUIElementAttribute) ?? attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(found) == AXUIElementGetTypeID() else {
            return FocusedField(pid: frontmost, kind: isSecure ? .password : .unknown)
        }
        let element = found as! AXUIElement
        var pid = frontmost
        AXUIElementGetPid(element, &pid) // Spotlight, for one, has the keyboard without being frontmost.
        let role = attribute(element, kAXRoleAttribute) as? String
        let kind: FocusedField.Kind
        if isSecure || attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
            kind = .password
        } else if let role {
            kind = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) ? .text : .other
        } else {
            kind = .unknown
        }
        return FocusedField(pid: pid, kind: kind, id: AnyHashable(element), length: attribute(element, kAXNumberOfCharactersAttribute) as? Int)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

enum Keyboard {
    /// Presses ⌘V. macOS ignores this unless the app is allowed under Accessibility.
    static func pressPaste() {
        for event in pasteEvents() { event.post(tap: .cgSessionEventTap) }
    }

    static func pasteEvents() -> [CGEvent] {
        let source = CGEventSource(stateID: .privateState) // So keys the user is touching don't join in.
        let key = CGKeyCode(KeyboardLayout.pasteKey())
        return [true, false].compactMap { isDown in
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            return event
        }
    }

    /// The shortcut that ended dictation may still be held down, which would turn ⌘V into ⌃⌥⌘V.
    @MainActor static func modifiersReleased() async {
        let deadline = Date(timeIntervalSinceNow: 1)
        while !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: [.maskControl, .maskAlternate, .maskShift, .maskCommand]),
              Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
