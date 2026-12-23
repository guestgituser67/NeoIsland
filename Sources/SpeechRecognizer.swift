import AVFoundation
import Speech

enum DictationProblem: Error, Equatable {
    case needsNewerMacOS, microphoneDenied, noMicrophone, interrupted
    /// The language's name, for the message.
    case unsupportedLanguage(String), missingModel(String)
}

/// Where the microphone delivers its sound, and in which format.
struct SpeechInput {
    let format: AVAudioFormat
    /// Called on the audio thread.
    let append: @Sendable (AVAudioPCMBuffer) -> Void
}

protocol SpeechRecognizing: AnyObject {
    @MainActor func start(onPart: @escaping (TranscriptPart) -> Void, onFailure: @escaping () -> Void) async throws -> SpeechInput
    /// Returns once every part has been delivered.
    @MainActor func finish() async
    @MainActor func cancel() async
}

/// Apple's on-device transcriber. Unlike SFSpeechRecognizer it has no online mode at all, so
/// sound can't leave the Mac, and it needs only the microphone permission.
@available(macOS 26, *)
final class OnDeviceRecognizer: SpeechRecognizing {
    private var analyzer: SpeechAnalyzer?
    private var sound: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?

    @MainActor func start(onPart: @escaping (TranscriptPart) -> Void, onFailure: @escaping () -> Void) async throws -> SpeechInput {
        let transcriber = SpeechTranscriber(locale: try await Self.locale(), preset: .progressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw DictationProblem.interrupted
        }
        try Task.checkCancellation()

        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .whileInUse))
        // The stream holds on to sound that arrives while the model is loading, so no words are lost.
        let (stream, sound) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.analyzer = analyzer
        self.sound = sound
        results = Task { @MainActor in
            do {
                for try await result in transcriber.results {
                    if Task.isCancelled { return }
                    onPart(TranscriptPart(text: String(result.text.characters), isFinal: result.isFinal))
                }
            } catch {
                if !Task.isCancelled { onFailure() }
            }
        }
        try await analyzer.start(inputSequence: stream)
        return SpeechInput(format: format) { sound.yield(AnalyzerInput(buffer: $0)) }
    }

    @MainActor func finish() async {
        sound?.finish()
        let analyzer = analyzer
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await results?.value
        if self.analyzer === analyzer { self.analyzer = nil } // Lets macOS unload the model.
    }

    @MainActor func cancel() async {
        results?.cancel()
        sound?.finish()
        let analyzer = analyzer
        self.analyzer = nil // Before waiting, because the next dictation may start meanwhile.
        await analyzer?.cancelAndFinishNow()
    }

    /// The Mac's first language, if its model is already here. Nothing is ever downloaded.
    private static func locale() async throws -> Locale {
        let wanted = Locale(identifier: Locale.preferredLanguages.first ?? "en-US")
        let name = Locale.current.localizedString(forLanguageCode: wanted.language.languageCode?.identifier ?? "") ?? wanted.identifier
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw DictationProblem.unsupportedLanguage(name)
        }
        // AssetInventory.status says "supported", not "installed", for a model that another app
        // installed, although it works. This list is right in both cases.
        guard await SpeechTranscriber.installedLocales.contains(where: { $0.identifier == locale.identifier }) else {
            throw DictationProblem.missingModel(name)
        }
        return locale
    }
}
