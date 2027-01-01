import AVFoundation

/// One recording under way, whatever captures it.
@MainActor
protocol Recording: AnyObject {
    /// Whether the recording is still too short to hold a word: a second
    /// tap straight after the first.
    var isTooShort: Bool { get }
    func resume()
    /// Stops the microphone.
    func stop()
    /// What was recorded, once stopped; nil when it's empty or silent.
    func audio() async throws -> DictationAudio?
    /// Stops and throws the recording away.
    func discard()
}

/// Records AAC into an M4A file: small to upload, for services that
/// transcribe a finished recording.
@MainActor
final class FileRecording: Recording {
    private let recorder: AVAudioRecorder

    init() throws {
        let url = URL.temporaryDirectory.appending(path: "dictation-\(UUID().uuidString).m4a")
        recorder = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
    }

    var isTooShort: Bool { recorder.isRecording && recorder.currentTime < 0.1 }

    func resume() {
        guard !recorder.isRecording else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        recorder.record()
    }

    func stop() { recorder.stop() }

    func audio() async throws -> DictationAudio? {
        try await Self.read(recorder.url)
    }

    func discard() {
        recorder.stop()
        try? FileManager.default.removeItem(at: recorder.url)
    }

    @concurrent
    private static func read(_ url: URL) async throws -> DictationAudio? {
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { return nil }
        // If local analysis fails, let the transcriber try the original audio.
        return (try? Silence.isSilent(file: url)) == true ? nil : .m4a(data)
    }
}

/// Collects PCM from an input, passing each chunk on as it arrives, for live
/// transcription or a custom input.
@MainActor
final class StreamRecording: Recording {
    private let input: any DictationAudioInput
    private let sampleRate: Double
    private var pcm = Data()
    private var hasSound = false
    private var isStopped = false
    private var consumer: Task<Void, Never>?

    /// - Parameters:
    ///   - onAudio: Given each chunk, including any that arrive while stopping.
    ///   - onEnd: Called when the input ends the recording on its own.
    init(
        input: any DictationAudioInput,
        sampleRate: Double,
        onAudio: @escaping (Data) -> Void,
        onEnd: @escaping () -> Void
    ) async throws {
        self.input = input
        self.sampleRate = sampleRate
        let stream = try await input.start(sampleRate: sampleRate)
        consumer = Task { [weak self] in
            do {
                for try await chunk in stream {
                    guard let self else { return }
                    pcm.append(chunk)
                    if !hasSound { hasSound = Silence.hasSound(pcm: chunk) }
                    onAudio(chunk)
                }
            } catch {}
            guard let self, !isStopped else { return }
            onEnd()
        }
    }

    var isTooShort: Bool { Double(pcm.count) / 2 / sampleRate < 0.1 }

    func resume() { input.resume() }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        input.stop()
    }

    func audio() async throws -> DictationAudio? {
        await consumer?.value
        guard hasSound else { return nil }
        return .wav(pcm: pcm, sampleRate: sampleRate)
    }

    func discard() {
        stop()
        consumer?.cancel()
        pcm = Data()
    }
}
