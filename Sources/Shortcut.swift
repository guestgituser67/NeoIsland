import AppKit
import Carbon.HIToolbox

/// A key with modifiers, such as ⌃⌥D.
struct Shortcut: Equatable {
    enum Problem: Equatable {
        case needsModifier, usedByMacOS, refused
    }

    var keyCode: Int
    /// Carbon's modifier bits, because that is what registering a shortcut needs.
    var modifiers: Int

    static let standard = Shortcut(keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey)
    static let escape = Shortcut(keyCode: kVK_Escape, modifiers: 0)

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init(event: NSEvent) {
        let flags: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        self.init(keyCode: Int(event.keyCode), modifiers: flags.reduce(0) { event.modifierFlags.contains($1.0) ? $0 | $1.1 : $0 })
    }

    // MARK: Saving

    init?(stored: Any?) {
        guard let pair = stored as? [Int], pair.count == 2 else { return nil }
        self.init(keyCode: pair[0], modifiers: pair[1])
    }

    var stored: [Int] { [keyCode, modifiers] }

    // MARK: Checking

    /// A global shortcut takes its key away from every app, so ordinary typing and app
    /// shortcuts such as ⌘C or ⇧⌘S are not allowed.
    func problem(systemShortcuts: [Shortcut] = Shortcut.usedByMacOS()) -> Problem? {
        if Self.functionKeys[keyCode] == nil, modifiers & (controlKey | optionKey) == 0 { return .needsModifier }
        return systemShortcuts.contains(self) ? .usedByMacOS : nil
    }

    /// Registering one of these succeeds but the shortcut then never arrives, so ask first.
    static func usedByMacOS() -> [Shortcut] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            return Shortcut(keyCode: code, modifiers: modifiers & (controlKey | optionKey | shiftKey | cmdKey))
        }
    }

    // MARK: Showing

    var display: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        let key = Self.functionKeys[keyCode] ?? Self.namedKeys[keyCode] ?? KeyboardLayout.character(keyCode)?.uppercased() ?? "Key \(keyCode)"
        return symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }

    private static let functionKeys: [Int: String] = Dictionary(uniqueKeysWithValues: [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ].enumerated().map { ($1, "F\($0 + 1)") })

    private static let namedKeys = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    ]
}

/// A system-wide shortcut. It needs no permission, and takes the key away from other apps only
/// for as long as this object exists.
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static let signature: OSType = 0x4E49_534C // "NISL"
    private static let handler: Void = {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard id.signature == HotKey.signature, let action = HotKey.actions[id.id] else { return OSStatus(eventNotHandledErr) }
            action()
            return noErr
        }, 1, &pressed, nil, nil)
    }()

    private let id: UInt32
    private var reference: EventHotKeyRef?

    /// Returns nil if macOS refuses the shortcut.
    init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        _ = Self.handler
        id = Self.nextID
        Self.nextID += 1
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers),
                                         EventHotKeyID(signature: Self.signature, id: id), GetEventDispatcherTarget(), 0, &reference)
        guard status == noErr else { return nil }
        Self.actions[id] = action
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        Self.actions[id] = nil
    }
}

enum KeyboardLayout {
    /// What a key types in the current layout, or in its Latin counterpart for layouts such as Hebrew.
    static func character(_ keyCode: Int, withCommand: Bool = false, in layout: TISInputSource? = nil) -> String? {
        guard let source = layout ?? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        // The source owns this data, so it must outlive it.
        let data = withExtendedLifetime(source) { Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data }
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDown),
                           UInt32(withCommand ? cmdKey >> 8 : 0), UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                           &deadKeys, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0, characters[0] > 32 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }

    /// The key that means V while ⌘ is held. It isn't the same key on a Dvorak keyboard, for example.
    static func pasteKey(in layout: TISInputSource? = nil) -> Int {
        (0..<128).first { character($0, withCommand: true, in: layout)?.lowercased() == "v" } ?? kVK_ANSI_V
    }
}
