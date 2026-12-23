import Foundation

/// The recent loudness, drawn as moving bars. Separate from the session so that the text isn't
/// laid out again each time a bar moves.
final class Waveform: ObservableObject {
    static let count = 34
    @Published private(set) var bars = [Float](repeating: 0, count: Waveform.count)

    func add(_ levels: [Float]) { bars = Array((bars + levels).suffix(Self.count)) }
    func reset() { bars = [Float](repeating: 0, count: Self.count) }
}

/// One dictation at a time: microphone to words to the text field that had the cursor.
/// Words and sound live only in memory, and are dropped when the dictation ends.
final class DictationSession: ObservableObject {
    enum Phase: Equatable {
        case idle, preparing, listening, finishing, inserting
        /// Messages, which go away by themselves.
        case copied(CopyReason), failed(DictationProblem)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var text = ""
    let waveform = Waveform()
    /// Called when the phase changes, so the island can resize.
    var onChange: (() -> Void)?

    /// The microphone hands over sound in tenths of a second, so the last word needs a moment.
    static let lastWordDelay: TimeInterval = 0.25
    static let finishLimit: TimeInterval = 5
    static let messageDuration: TimeInterval = 6

    private let recognizer: SpeechRecognizing?
    private let microphone: SoundCapturing
    private let inserter: TextInserting
    private let wait: @MainActor (TimeInterval) async -> Void
    private var work: Task<Void, Never>?
    private var transcript = Transcript()
    private var field: FocusedField?

    /// `recognizer` is nil where macOS has no on-device transcriber.
    init(recognizer: SpeechRecognizing?, microphone: SoundCapturing, inserter: TextInserting,
         wait: @escaping @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.recognizer = recognizer
        self.microphone = microphone
        self.inserter = inserter
        self.wait = wait
    }

    /// Whether the pill has something about dictation to show, if only a message.
    var isIdle: Bool { phase == .idle }

    /// Whether Escape should cancel, and the microphone may be on.
    var isActive: Bool { [.preparing, .listening, .finishing].contains(phase) }

    func toggle() {
        switch phase {
        case .idle, .copied, .failed:
            clear()
            setPhase(.preparing)
            run { await $0.listen() }
        case .preparing: cancel() // Nothing has been said yet.
        case .listening: stop()
        case .finishing, .inserting: break
        }
    }

    func cancel() {
        guard isActive else { return }
        microphone.stop()
        run { await $0.recognizer?.cancel() }
        clear()
        setPhase(.idle)
    }

    func dismissMessage() {
        switch phase {
        case .copied, .failed: setPhase(.idle)
        default: break
        }
    }

    // MARK: Steps

    private func stop() {
        setPhase(.finishing)
        run { await $0.finish() }
    }

    private func run(_ step: @escaping @MainActor (DictationSession) async -> Void) {
        work?.cancel()
        work = Task { @MainActor [weak self] in
            if let self { await step(self) }
        }
    }

    @MainActor private func listen() async {
        do {
            guard let recognizer else { throw DictationProblem.needsNewerMacOS }
            guard await microphone.requestAccess() else { throw DictationProblem.microphoneDenied }
            try Task.checkCancellation()
            let input = try await recognizer.start(onPart: { [weak self] in self?.heard($0) }, onFailure: { [weak self] in self?.interrupted() })
            try Task.checkCancellation()
            try await microphone.start(into: input, onLevels: { [weak self] in self?.waveform.add($0) }, onFailure: { [weak self] in self?.interrupted() })
            try Task.checkCancellation()
            field = inserter.currentField() // Now, not earlier: a permission prompt may have been in front.
            setPhase(.listening)
        } catch {
            guard !Task.isCancelled else { return } // `cancel` has already tidied up.
            await fail((error as? DictationProblem) ?? .interrupted)
        }
    }

    @MainActor private func finish() async {
        await wait(Self.lastWordDelay)
        guard !Task.isCancelled else { return }
        microphone.stop()

        // Give up waiting, but keep the words, if the recogniser gets stuck.
        let limit = Task { @MainActor [recognizer, wait] in
            await wait(Self.finishLimit)
            if !Task.isCancelled { await recognizer?.cancel() }
        }
        await recognizer?.finish()
        limit.cancel()
        guard !Task.isCancelled else { return }

        let words = transcript.text
        guard !words.isEmpty, let field else { clear(); return setPhase(.idle) }
        setPhase(.inserting)
        let reason = await inserter.insert(words, startedIn: field)
        clear()
        if let reason { await show(.copied(reason)) } else { setPhase(.idle) }
    }

    /// The microphone or the recogniser stopped by itself.
    private func interrupted() {
        guard phase == .preparing || phase == .listening else { return }
        // Don't throw away what was already said.
        if transcript.text.isEmpty { run { await $0.fail(.interrupted) } } else { stop() }
    }

    @MainActor private func fail(_ problem: DictationProblem) async {
        microphone.stop()
        await recognizer?.cancel()
        guard !Task.isCancelled else { return } // Cancelled meanwhile, perhaps to start again.
        clear()
        await show(.failed(problem))
    }

    @MainActor private func show(_ message: Phase) async {
        setPhase(message)
        await wait(Self.messageDuration)
        if !Task.isCancelled, phase == message { setPhase(.idle) }
    }

    private func heard(_ part: TranscriptPart) {
        guard isActive else { return }
        transcript.add(part)
        text = transcript.text
    }

    private func clear() {
        transcript = Transcript()
        text = ""
        field = nil
        waveform.reset()
    }

    private func setPhase(_ new: Phase) {
        guard new != phase else { return }
        phase = new
        onChange?()
    }
}
