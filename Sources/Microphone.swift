import AVFoundation

protocol SoundCapturing: AnyObject {
    @MainActor func requestAccess() async -> Bool
    @MainActor func start(into input: SpeechInput, onLevels: @escaping ([Float]) -> Void, onFailure: @escaping () -> Void) async throws
    func stop()
}

/// The default microphone. It is on only between `start` and `stop`, and nothing is recorded.
/// Sendable because its state is touched only on `queue`.
final class Microphone: SoundCapturing, @unchecked Sendable {
    /// Starting and stopping can take a few tenths of a second, so it is kept off the main thread.
    /// Being serial, it also guarantees that a stop always wins over an earlier start.
    private let queue = DispatchQueue(label: "NeoIsland.microphone", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    static var access: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    @MainActor func requestAccess() async -> Bool {
        Self.access == .notDetermined ? await AVCaptureDevice.requestAccess(for: .audio) : Self.access == .authorized
    }

    @MainActor func start(into input: SpeechInput, onLevels: @escaping ([Float]) -> Void, onFailure: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { done.resume(with: Result { try self.open(input, onLevels, onFailure) }) }
        }
    }

    func stop() { queue.async { self.close() } }

    private func open(_ input: SpeechInput, _ onLevels: @escaping ([Float]) -> Void, _ onFailure: @escaping () -> Void) throws {
        let engine = AVAudioEngine()
        // Without a microphone the format is empty, and installing a tap would crash.
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationProblem.noMicrophone }

        let converter = SoundConverter(to: input.format)
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in
            guard let converted = converter.convert(buffer) else { return }
            input.append(converted)
            let levels = SoundLevel.levels(of: converted)
            DispatchQueue.main.async { onLevels(levels) }
        }
        self.engine = engine
        // Sent when the microphone changes, for example when headphones connect. The engine has
        // then stopped, and must not be released from inside the notification.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self, weak engine] _ in
            self?.queue.async {
                guard let self, let engine, engine === self.engine, !engine.isRunning else { return }
                self.close()
                do { try self.open(input, onLevels, onFailure) } catch { DispatchQueue.main.async(execute: onFailure) }
            }
        }
        do { try engine.start() } catch {
            close()
            throw DictationProblem.noMicrophone
        }
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil // Releasing it is what turns off the microphone indicator in the menu bar.
    }
}

/// Converts whatever the microphone delivers into the format the recogniser wants.
final class SoundConverter {
    private let output: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to output: AVAudioFormat) { self.output = output }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: output)
            converter?.primeMethod = .none
            // Microphones with three or more channels would otherwise come out silent.
            if buffer.format.channelCount > 2 { converter?.channelMap = [0] }
        }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 512
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        var isUsed = false
        let status = converter.convert(to: result, error: nil) { _, status in
            status.pointee = isUsed ? .noDataNow : .haveData
            defer { isUsed = true }
            return isUsed ? nil : buffer
        }
        return status != .error && result.frameLength > 0 ? result : nil
    }
}

enum SoundLevel {
    private static let slicesPerSecond = 20.0
    private static let quietest: Float = -50, loudest: Float = -12 // decibels

    /// Loudness from 0 to 1 for each twentieth of a second.
    static func levels(of buffer: AVAudioPCMBuffer) -> [Float] {
        guard let samples = buffer.int16ChannelData?[0] else { return [] }
        let count = Int(buffer.frameLength), slice = Int(buffer.format.sampleRate / slicesPerSecond)
        return stride(from: 0, to: count, by: slice).filter { count - $0 > slice / 2 }.map { start in
            let part = UnsafeBufferPointer(start: samples + start, count: min(slice, count - start))
            let power = part.reduce(Float(0)) { $0 + Float($1) * Float($1) } / Float(part.count)
            let decibels = 10 * log10(max(power, 1) / (32768 * 32768))
            return min(max((decibels - quietest) / (loudest - quietest), 0), 1)
        }
    }
}
