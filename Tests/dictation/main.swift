@testable import NeoIslandCore
import AppKit
import AVFoundation
import Carbon.HIToolbox

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}

/// Runs async work while the main run loop keeps turning, as it does in the app.
func run(_ work: @escaping @MainActor () async -> Void) {
    var isDone = false
    Task { @MainActor in await work(); isDone = true }
    while !isDone { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
}

// The test starts itself again to play the part of another app reading the clipboard.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "read" {
    print(NSPasteboard(name: .init(CommandLine.arguments[2])).string(forType: .string) ?? "nothing")
    exit(0)
}
func readFromAnotherProcess(_ pasteboard: NSPasteboard) async -> String {
    await withCheckedContinuation { done in
        let process = Process(), pipe = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = ["read", pasteboard.name.rawValue]
        process.standardOutput = pipe
        process.terminationHandler = { _ in
            done.resume(returning: String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines))
        }
        try! process.run()
    }
}

/// Never the real clipboard.
let clipboard = NSPasteboard.withUniqueName()
let custom = NSPasteboard.PasteboardType("local.neoisland.test")
func fillClipboard() {
    let first = NSPasteboardItem(), second = NSPasteboardItem()
    first.setString("old text", forType: .string)
    first.setData(Data("{\\rtf1 old}".utf8), forType: .rtf)
    first.setData(Data([1, 2, 3]), forType: custom)
    second.setString("https://example.com", forType: .URL)
    clipboard.clearContents()
    clipboard.writeObjects([first, second])
}
var clipboardIsAsBefore: Bool {
    guard let items = clipboard.pasteboardItems, items.count == 2 else { return false }
    return items[0].types.first == .string && Set(items[0].types).isSuperset(of: [.string, .rtf, custom]) && items[0].string(forType: .string) == "old text"
        && items[0].data(forType: .rtf) == Data("{\\rtf1 old}".utf8) && items[0].data(forType: custom) == Data([1, 2, 3])
        && items[1].string(forType: .URL) == "https://example.com"
}

// MARK: Transcript
do {
    func text(_ parts: (String, Bool)...) -> String {
        var transcript = Transcript()
        for part in parts { transcript.add(TranscriptPart(text: part.0, isFinal: part.1)) }
        return transcript.text
    }
    check("tentative words are replaced, not added", text(("Hello", false), ("Hello there", false)) == "Hello there")
    check("a final phrase replaces the tentative one", text(("Hello there", false), ("Hello there.", true)) == "Hello there.")
    check("missing space between phrases (recorded from the real recogniser)",
          text((" Thanks.", true), ("and please", false), ("And please bring it.", true)) == "Thanks. And please bring it.")
    check("spaces aren't doubled", text(("One. ", true), (" Two.", true)) == "One. Two.")
    check("words still in progress count when the recording ends", text(("Hi.", true), (" How are", false)) == "Hi. How are")
    check("no space before punctuation", text(("Really", true), ("?", true)) == "Really?")
    check("Japanese gets no spaces", text(("今日は。", true), ("元気です", true)) == "今日は。元気です")
    check("line breaks can't reach a terminal", text(("ls\nrm", true)) == "ls rm")
}

// MARK: Clipboard
do {
    fillClipboard()
    let snapshot = ClipboardSnapshot(clipboard)!
    clipboard.clearContents()
    snapshot.restore(to: clipboard)
    check("every item and format is put back", clipboardIsAsBefore)

    clipboard.clearContents()
    let empty = ClipboardLoan("hi", on: clipboard)!
    empty.giveBack()
    check("an empty clipboard is empty again", clipboard.types?.isEmpty ?? true)

    fillClipboard()
    let loan = ClipboardLoan("dictated", on: clipboard)!
    check("marked so clipboard managers skip it", ClipboardLoan.markers.allSatisfy { clipboard.types!.contains($0) })
    check("looking at the types isn't reading", !loan.wasRead)
    var seen = ""
    run { seen = await readFromAnotherProcess(clipboard) }
    check("another app can read the text", seen == "dictated")
    check("and that is noticed", loan.wasRead)
    loan.giveBack()
    check("old contents are back after a paste", clipboardIsAsBefore)

    let interrupted = ClipboardLoan("dictated", on: clipboard)!
    clipboard.clearContents()
    clipboard.setString("copied meanwhile", forType: .string)
    interrupted.giveBack()
    check("something copied meanwhile is never overwritten", clipboard.string(forType: .string) == "copied meanwhile")
}

// MARK: Is it safe to insert?
do {
    let field = FocusedField(pid: 1, kind: .text, id: "a")
    func obstacle(_ start: FocusedField = field, _ now: FocusedField = field, allowed: Bool = true) -> CopyReason? {
        TextInserter.obstacle(mayPressKeys: allowed, start: start, now: now)
    }
    check("same field: insert", obstacle() == nil)
    check("no permission", obstacle(allowed: false) == .needsPermission)
    check("password field now", obstacle(field, FocusedField(pid: 1, kind: .password, id: "a")) == .passwordField)
    check("password field at the start", obstacle(FocusedField(pid: 1, kind: .password), field) == .passwordField)
    check("password field even without permission", obstacle(field, FocusedField(pid: 1, kind: .password), allowed: false) == .passwordField)
    check("another app", obstacle(field, FocusedField(pid: 2, kind: .text, id: "b")) == .cursorMoved)
    check("another field in the same app", obstacle(field, FocusedField(pid: 1, kind: .text, id: "b")) == .cursorMoved)
    check("unsure what has the keyboard: don't", obstacle(field, FocusedField(pid: 1, kind: .unknown)) == .unknownField)
    check("browser that described its field late", obstacle(FocusedField(pid: 1, kind: .other, id: "page"), field) == nil)
    check("spreadsheet cell", obstacle(FocusedField(pid: 1, kind: .other, id: "c"), FocusedField(pid: 1, kind: .other, id: "c")) == nil)
    let real = Focus.read()
    check("reading the real focus is harmless without permission", AXIsProcessTrusted() || [.unknown, .password].contains(real.kind))
}

// MARK: Inserting
do {
    let field = FocusedField(pid: 1, kind: .text, id: "a")
    let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 50))
    textView.string = "Say:  now"
    textView.setSelectedRange(NSRange(location: 5, length: 0))
    func insert(allowed: Bool = true, paste: @escaping () -> Void) -> CopyReason? {
        let inserter = TextInserter(pasteboard: clipboard, mayPressKeys: { allowed }, readFocus: { field }, pressPaste: paste)
        var result: CopyReason?
        run { result = await inserter.insert("hello", startedIn: field) }
        return result
    }

    fillClipboard()
    let pasted = insert { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { textView.readSelection(from: clipboard, type: .string) } }
    check("a real text view receives it at the cursor", pasted == nil && textView.string == "Say: hello now")
    check("and the clipboard is as before", clipboardIsAsBefore)

    fillClipboard()
    check("an app that ignores the paste is noticed", insert {} == .pasteIgnored)
    check("then the text stays on the clipboard", clipboard.string(forType: .string) == "hello" && clipboard.pasteboardItems?.count == 1)

    // A clipboard manager that ignores the markers and reads at once.
    func insertWatched(length: Int?, pasteAfter: Double?) -> CopyReason? {
        var field = field; field.length = length
        let inserter = TextInserter(pasteboard: clipboard, mayPressKeys: { true }, readFocus: { field }, pressPaste: {
            guard let pasteAfter else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + pasteAfter) { textView.string = clipboard.string(forType: .string) ?? ""; field.length = length.map { $0 + 5 } }
        })
        var result: CopyReason?
        let reader = Timer(timeInterval: 0.02, repeats: false) { _ in _ = clipboard.string(forType: .string) }
        RunLoop.main.add(reader, forMode: .common)
        run { result = await inserter.insert("hello", startedIn: field) }
        return result
    }
    fillClipboard(); textView.string = ""
    check("a slow app still gets the words, not the old clipboard", insertWatched(length: 0, pasteAfter: 0.8) == nil && textView.string == "hello" && clipboardIsAsBefore)
    fillClipboard()
    check("an ignored paste is noticed although something else read the clipboard",
          insertWatched(length: 0, pasteAfter: nil) == .pasteIgnored && clipboard.string(forType: .string) == "hello")

    var pressed = false
    fillClipboard()
    check("without permission it is copied", insert(allowed: false) { pressed = true } == .needsPermission && clipboard.string(forType: .string) == "hello")
    check("and no key is pressed", !pressed)

    let events = Keyboard.pasteEvents()
    check("paste is ⌘ and one key, down then up", events.map(\.type) == [.keyDown, .keyUp] && events.allSatisfy { $0.flags.contains(.maskCommand) && !$0.flags.contains(.maskControl) })
}

// MARK: Shortcut
do {
    check("shows as symbols", Shortcut.standard.display == "⌃⌥D")
    check("named keys", Shortcut(keyCode: kVK_Space, modifiers: optionKey | cmdKey).display == "⌥⌘Space" && Shortcut(keyCode: kVK_F5, modifiers: 0).display == "F5")
    check("saved and loaded", Shortcut(stored: Shortcut.standard.stored) == .standard && Shortcut(stored: [1]) == nil && Shortcut(stored: nil) == nil)
    let c = Shortcut(keyCode: kVK_ANSI_C, modifiers: cmdKey)
    check("⌘C and plain letters are refused", c.problem(systemShortcuts: []) == .needsModifier && Shortcut(keyCode: kVK_ANSI_C, modifiers: 0).problem(systemShortcuts: []) == .needsModifier)
    check("a function key alone is fine", Shortcut(keyCode: kVK_F5, modifiers: 0).problem(systemShortcuts: []) == nil)
    check("macOS's own shortcuts are refused", Shortcut.standard.problem(systemShortcuts: [.standard]) == .usedByMacOS)
    check("macOS reports its shortcuts", !Shortcut.usedByMacOS().isEmpty)
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option], timestamp: 0, windowNumber: 0, context: nil,
                                 characters: "d", charactersIgnoringModifiers: "d", isARepeat: false, keyCode: UInt16(kVK_ANSI_D))!
    check("read from a key press", Shortcut(event: event) == .standard)

    // An unlikely combination, held for a moment.
    let rare = Shortcut(keyCode: kVK_F19, modifiers: controlKey | optionKey | cmdKey | shiftKey)
    var presses = 0
    var key = HotKey(rare) { presses += 1 }
    check("registers", key != nil)
    check("the same shortcut twice is reported", HotKey(rare) {} == nil)
    func simulatePress(id: UInt32) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var hotKeyID = EventHotKeyID(signature: 0x4E49_534C, id: id)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &hotKeyID)
        SendEventToEventTarget(event, GetEventDispatcherTarget())
    }
    (1...3).forEach { simulatePress(id: $0) } // Only one of these is the live shortcut.
    check("a press runs its action once", presses == 1)
    key = nil
    check("released with its object", HotKey(rare) {} != nil)

    let recorder = ShortcutRecorder()
    var recorded: Shortcut?
    recorder.start { recorded = $0 }
    recorder.record(c)
    check("recorder explains a refusal and keeps listening", recorder.isRecording && recorder.problem == .needsModifier && recorded == nil)
    recorder.record(.escape)
    check("Escape stops recording", !recorder.isRecording && recorded == nil)
    recorder.start { recorded = $0 }
    recorder.record(rare)
    check("a good shortcut is recorded", !recorder.isRecording && recorded == rare)
}

// MARK: Keyboard layouts
do {
    func layout(_ id: String) -> TISInputSource? {
        (TISCreateInputSourceList([kTISPropertyInputSourceID: id] as CFDictionary, true).takeRetainedValue() as? [TISInputSource])?.first
    }
    check("V on a US keyboard", KeyboardLayout.pasteKey(in: layout("com.apple.keylayout.US")) == kVK_ANSI_V)
    check("V on Dvorak is another key", KeyboardLayout.pasteKey(in: layout("com.apple.keylayout.Dvorak")) == kVK_ANSI_Period)
    check("Dvorak that switches to QWERTY for ⌘", KeyboardLayout.pasteKey(in: layout("com.apple.keylayout.DVORAK-QWERTYCMD")) == kVK_ANSI_V)
    check("V with a Hebrew layout", KeyboardLayout.pasteKey(in: layout("com.apple.keylayout.Hebrew")) == kVK_ANSI_V)
}

// MARK: Session
final class FakeRecognizer: SpeechRecognizing {
    var log: [String] = []
    var problem: DictationProblem?
    var lastWords: String?
    var finishTakesForever = false
    private(set) var onPart: ((TranscriptPart) -> Void)?
    private(set) var onFailure: (() -> Void)?
    private var stuck: CheckedContinuation<Void, Never>?

    @MainActor func start(onPart: @escaping (TranscriptPart) -> Void, onFailure: @escaping () -> Void) async throws -> SpeechInput {
        log.append("start")
        if let problem { throw problem }
        (self.onPart, self.onFailure) = (onPart, onFailure)
        return SpeechInput(format: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!) { _ in }
    }
    @MainActor func finish() async {
        log.append("finish")
        if let lastWords { onPart?(TranscriptPart(text: lastWords, isFinal: true)) }
        if finishTakesForever { await withCheckedContinuation { stuck = $0 } }
    }
    var isSlowToCancel = false
    private var cancelling: CheckedContinuation<Void, Never>?
    func finishCancelling() { cancelling?.resume(); cancelling = nil }
    @MainActor func cancel() async {
        log.append("cancel")
        if isSlowToCancel { isSlowToCancel = false; await withCheckedContinuation { cancelling = $0 } }
        stuck?.resume()
        stuck = nil
    }
}
final class FakeMicrophone: SoundCapturing {
    var isOn = false, starts = 0, allows = true
    var problem: DictationProblem?
    var beforeAnswer: (() -> Void)?
    var onFailure: (() -> Void)?
    @MainActor func requestAccess() async -> Bool { beforeAnswer?(); return allows }
    @MainActor func start(into input: SpeechInput, onLevels: @escaping ([Float]) -> Void, onFailure: @escaping () -> Void) async throws {
        if let problem { throw problem }
        (isOn, self.onFailure) = (true, onFailure)
        starts += 1
        onLevels([0.5, 1])
    }
    func stop() { isOn = false }
}
final class FakeInserter: TextInserting {
    var inserted: [String] = []
    var reason: CopyReason?
    var during: (() -> Void)?
    func currentField() -> FocusedField { FocusedField(pid: 1, kind: .text, id: "a") }
    @MainActor func insert(_ text: String, startedIn start: FocusedField) async -> CopyReason? { inserted.append(text); during?(); return reason }
}
final class Rig {
    let recognizer = FakeRecognizer(), microphone = FakeMicrophone(), inserter = FakeInserter()
    var phases: [DictationSession.Phase] = []
    var waits: [TimeInterval] = []
    /// Waits of this length or longer never end by themselves.
    var patience: TimeInterval = 1
    let session: DictationSession

    init() {
        weak var rig: Rig?
        session = DictationSession(recognizer: recognizer, microphone: microphone, inserter: inserter, wait: { seconds in
            rig?.waits.append(seconds)
            while seconds >= rig?.patience ?? 0, !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
        })
        rig = self
        session.onChange = { [unowned self] in phases.append(session.phase) }
    }
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
    func toggle() { session.toggle(); settle() }
    func say(_ text: String, isFinal: Bool = true) { recognizer.onPart?(TranscriptPart(text: text, isFinal: isFinal)) }
}
do {
    let rig = Rig()
    rig.toggle()
    check("starts listening", rig.phases == [.preparing, .listening] && rig.microphone.isOn)
    check("levels reach the waveform", rig.session.waveform.bars.suffix(2) == [0.5, 1] && rig.session.waveform.bars.count == Waveform.count)
    rig.say("Hello there.")
    rig.say(" How are", isFinal: false)
    check("live text", rig.session.text == "Hello there. How are")
    rig.recognizer.lastWords = " How are you?"
    rig.toggle()
    check("finishes and inserts once, with the last words", rig.inserter.inserted == ["Hello there. How are you?"])
    check("phases in order", rig.phases == [.preparing, .listening, .finishing, .inserting, .idle])
    check("the microphone stayed on a moment for the last word, then stopped", rig.waits.first == DictationSession.lastWordDelay && !rig.microphone.isOn)
    check("nothing is kept", rig.session.text.isEmpty && rig.session.waveform.bars.allSatisfy { $0 == 0 })
    rig.say("late")
    check("late words are ignored", rig.session.text.isEmpty)
    rig.toggle()
    check("can start again", rig.session.phase == .listening && rig.microphone.starts == 2)
    rig.session.cancel(); rig.settle()
    check("cancel inserts nothing and stops the microphone", rig.session.phase == .idle && rig.inserter.inserted.count == 1 && !rig.microphone.isOn && rig.recognizer.log.last == "cancel")
}
do {
    let rig = Rig()
    rig.microphone.beforeAnswer = { rig.session.cancel() }
    rig.toggle()
    check("cancelled during the permission prompt: the microphone never starts", rig.microphone.starts == 0 && rig.session.phase == .idle)
    rig.microphone.beforeAnswer = nil
    rig.session.toggle(); rig.session.toggle(); rig.settle()
    check("two quick presses cancel out", rig.session.phase == .idle && !rig.microphone.isOn)
    rig.toggle(); rig.toggle()
    check("silence inserts nothing", rig.inserter.inserted.isEmpty && rig.session.phase == .idle)
}
do {
    let rig = Rig()
    rig.recognizer.finishTakesForever = true
    rig.patience = 5
    rig.toggle(); rig.say("Hello."); rig.toggle()
    check("still finishing", rig.session.phase == .finishing && !rig.microphone.isOn)
    rig.session.cancel(); rig.settle()
    check("can cancel while finishing", rig.session.phase == .idle && rig.inserter.inserted.isEmpty)
    rig.patience = 100
    rig.toggle(); rig.say("Hello."); rig.toggle()
    check("a stuck recogniser doesn't lose the words", rig.inserter.inserted == ["Hello."] && rig.session.phase == .idle)
}
do {
    let rig = Rig()
    rig.inserter.reason = .cursorMoved
    rig.inserter.during = { rig.session.cancel(); rig.session.toggle() }
    rig.toggle(); rig.say("Hello."); rig.toggle()
    check("nothing interrupts the insertion", rig.inserter.inserted == ["Hello."])
    check("says when text was copied instead", rig.session.phase == .copied(.cursorMoved))
    rig.session.dismissMessage()
    check("message can be dismissed", rig.session.phase == .idle)
    rig.patience = 100
    rig.inserter.during = nil
    rig.toggle(); rig.say("Hello."); rig.toggle()
    check("message goes away by itself", rig.waits.contains(DictationSession.messageDuration) && rig.session.phase == .idle)
}
do {
    let rig = Rig()
    rig.microphone.allows = false
    rig.toggle()
    check("denied microphone", rig.session.phase == .failed(.microphoneDenied) && rig.recognizer.log == ["cancel"])
    rig.microphone.allows = true
    rig.recognizer.problem = .missingModel("English")
    rig.toggle()
    check("missing model: the microphone never starts", rig.session.phase == .failed(.missingModel("English")) && rig.microphone.starts == 0)
    rig.recognizer.problem = nil
    rig.microphone.problem = .noMicrophone
    rig.toggle()
    check("no microphone", rig.session.phase == .failed(.noMicrophone))
    rig.microphone.problem = nil
    rig.toggle()
    rig.microphone.onFailure?(); rig.settle()
    check("microphone lost before any words", rig.session.phase == .failed(.interrupted) && !rig.microphone.isOn)
    rig.toggle(); rig.say("Hello.")
    rig.microphone.onFailure?(); rig.settle()
    check("microphone lost after some words: they are inserted", rig.inserter.inserted == ["Hello."] && rig.session.phase == .idle)
    let old = DictationSession(recognizer: nil, microphone: rig.microphone, inserter: rig.inserter)
    old.toggle(); rig.settle()
    check("older macOS", old.phase == .failed(.needsNewerMacOS))
}

// MARK: Cancelling while a failure is being tidied up
do {
    let rig = Rig()
    rig.toggle()
    rig.recognizer.isSlowToCancel = true
    rig.microphone.onFailure?(); rig.settle()
    rig.session.cancel(); rig.toggle()
    check("starting again after a failure listens", rig.session.phase == .listening && rig.microphone.isOn)
    rig.recognizer.finishCancelling(); rig.settle()
    check("and the old failure doesn't disturb it", rig.session.phase == .listening && rig.microphone.isOn)
    rig.session.cancel(); rig.settle()
    check("Escape turns the microphone off", rig.session.isIdle && !rig.microphone.isOn)
}

// MARK: Escape and the shortcut
do {
    let rig = Rig()
    let controller = DictationController(session: rig.session)
    func escapeIsFree() -> Bool { HotKey(.escape) {} != nil }
    check("Escape is untouched when idle", escapeIsFree())
    controller.toggle(); rig.settle()
    check("Escape belongs to dictation while listening", !escapeIsFree())
    rig.session.cancel()
    check("and is free again at once", escapeIsFree())
    rig.settle()
    rig.inserter.during = { check("Escape is free while inserting", escapeIsFree()) }
    controller.toggle(); rig.settle(); rig.say("Hi."); controller.toggle(); rig.settle()
    let rare = Shortcut(keyCode: kVK_F19, modifiers: controlKey | optionKey | cmdKey | shiftKey)
    controller.start(shortcut: rare)
    check("shortcut registered", controller.shortcutProblem == nil && HotKey(rare) {} == nil)
    controller.isShortcutPaused = true
    check("freed while recording a new one", HotKey(rare) {} != nil)
    controller.isShortcutPaused = false
    let taken = HotKey(Shortcut(keyCode: kVK_F18, modifiers: rare.modifiers)) {}
    controller.start(shortcut: Shortcut(keyCode: kVK_F18, modifiers: rare.modifiers))
    check("a refused shortcut is reported", taken != nil && controller.shortcutProblem == .refused)
    controller.toggle(); rig.settle()
    controller.stop(); rig.settle()
    check("switching the feature off stops everything", rig.session.phase == .idle && !rig.microphone.isOn && escapeIsFree() && controller.shortcutProblem == nil)
}

// MARK: Sound
do {
    let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    func tone(channels: UInt32, rate: Double, loudness: Float = 0.5) -> AVAudioPCMBuffer {
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!
        let format = channels <= 2 ? AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)! : AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 10))!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = loudness * sin(Float(i) * 2 * .pi * 440 / Float(rate)) }
        return buffer
    }
    let converter = SoundConverter(to: output)
    for (channels, rate) in [(1, 48000), (2, 44100), (3, 48000), (9, 48000), (1, 24000)] as [(UInt32, Double)] {
        let converted = (0..<50).compactMap { _ in converter.convert(tone(channels: channels, rate: rate)) }
        let frames = converted.reduce(0) { $0 + Int($1.frameLength) }
        let loudest = converted.flatMap(SoundLevel.levels).max() ?? 0
        check("\(channels) channels at \(Int(rate)) Hz become 16 kHz mono (\(frames) frames)", abs(frames - 80000) < 600 && loudest > 0.9)
    }
    let quiet = SoundLevel.levels(of: SoundConverter(to: output).convert(tone(channels: 1, rate: 48000, loudness: 0.0001))!)
    check("silence is flat and a tenth of a second gives two bars", quiet.count == 2 && quiet.allSatisfy { $0 == 0 })
}

// MARK: The real recogniser
/// Speech made by `say`, handed over as a microphone would. No microphone, no permission, no network.
if #available(macOS 26, *), CommandLine.arguments.count == 2 {
    final class SpokenFile: SoundCapturing {
        let file: AVAudioFile
        init(_ path: String) throws { file = try AVAudioFile(forReading: URL(fileURLWithPath: path)) }
        @MainActor func requestAccess() async -> Bool { true }
        @MainActor func start(into input: SpeechInput, onLevels: @escaping ([Float]) -> Void, onFailure: @escaping () -> Void) async throws {
            let converter = SoundConverter(to: input.format)
            while file.framePosition < file.length {
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4800)!
                try file.read(into: buffer)
                if let sound = converter.convert(buffer) { input.append(sound); onLevels(SoundLevel.levels(of: sound)) }
            }
        }
        func stop() {}
    }
    let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 50))
    let field = FocusedField(pid: 1, kind: .text, id: "a")
    let inserter = TextInserter(pasteboard: clipboard, mayPressKeys: { true }, readFocus: { field }, pressPaste: {
        DispatchQueue.main.async { textView.readSelection(from: clipboard, type: .string) }
    })
    fillClipboard()
    let session = DictationSession(recognizer: OnDeviceRecognizer(), microphone: try SpokenFile(CommandLine.arguments[1]), inserter: inserter)
    func wait(_ limit: TimeInterval, until done: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: limit)
        while !done(), Date() < deadline { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
    }
    session.toggle()
    wait(10) { session.phase == .listening }
    session.toggle()
    wait(20) { session.phase == .idle || session.phase == .failed(.interrupted) }
    print("     heard:", textView.string)
    let words = textView.string.lowercased()
    check("speech to text to text field, with punctuation", words.hasPrefix("hello there. this is a test of dictation on my computer.") && words.hasSuffix("thanks. and please bring the blue folder."))
    check("clipboard is as before", clipboardIsAsBefore)
    session.toggle()
    session.cancel()
    wait(1) { false }
    session.toggle()
    wait(10) { session.phase == .listening }
    check("starts again straight after a cancel", session.phase == .listening)
    session.cancel()
    wait(1) { false }
}

clipboard.releaseGlobally()
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
