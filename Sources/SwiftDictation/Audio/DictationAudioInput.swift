import AVFoundation

/// A source of microphone audio other than the built-in one, such as a
/// keyboard extension's web view, which can record where `AVAudioEngine` can't.
///
/// A custom input asks for microphone permission and sets up any audio
/// session itself; `Dictation` does both only for the built-in microphone.
@MainActor
public protocol DictationAudioInput: AnyObject {
    /// Starts capturing mono little-endian PCM16 at `sampleRate`. The stream
    /// ends when `stop` is called, or on its own when capture can't go on;
    /// dictation then transcribes what it has.
    func start(sampleRate: Double) async throws -> AsyncThrowingStream<Data, any Error>
    func stop()
    /// Picks up again after an audio interruption, such as a call, ends.
    func resume()
}

public extension DictationAudioInput {
    func resume() {}
}

/// The device microphone through `AVAudioEngine`, converted to PCM16.
@MainActor
public final class MicrophoneInput: DictationAudioInput {
    private var engine: AVAudioEngine?
    private var continuation: AsyncThrowingStream<Data, any Error>.Continuation?
    private var configurationObserver: (any NSObjectProtocol)?

    public init() {}

    public func start(sampleRate: Double) async throws -> AsyncThrowingStream<Data, any Error> {
        stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: format) else {
            throw DictationError("No usable microphone is available.")
        }
        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream(bufferingPolicy: .bufferingOldest(512))
        self.engine = engine
        self.continuation = continuation
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat,
                         block: Self.tap(converter: converter, from: inputFormat, to: format, continuation: continuation))
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { @Sendable _ in
            // A device change, such as AirPods connecting, ends the
            // recording; what was said is still transcribed.
            continuation.finish()
        }
        do {
            engine.prepare()
            try engine.start()
            return stream
        } catch {
            stop()
            throw error
        }
    }

    public func stop() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        continuation?.finish()
        continuation = nil
    }

    public func resume() {
        guard let engine, !engine.isRunning else { return }
        try? engine.start()
    }

    /// Runs on the audio thread, away from the main actor.
    private nonisolated static func tap(
        converter: AVAudioConverter,
        from inputFormat: AVAudioFormat,
        to format: AVAudioFormat,
        continuation: AsyncThrowingStream<Data, any Error>.Continuation
    ) -> AVAudioNodeTapBlock {
        return { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / inputFormat.sampleRate + 1024)
            guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            nonisolated(unsafe) var consumed = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if consumed {
                    status.pointee = .noDataNow
                    return nil
                }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            if let error {
                continuation.finish(throwing: error)
                return
            }
            guard converted.frameLength > 0, let samples = converted.int16ChannelData?[0] else { return }
            let data = Data(bytes: samples, count: Int(converted.frameLength) * MemoryLayout<Int16>.size)
            if case .dropped = continuation.yield(data) {
                continuation.finish(throwing: DictationError("Dictation couldn't keep up. Try recording again."))
            }
        }
    }
}
