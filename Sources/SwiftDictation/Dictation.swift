import Foundation

/// Records the microphone and turns what was said into text, one recording at
/// a time. Give each text field or composer that dictates its own `Dictation`;
/// `DictationMicrophone` makes sure only one of them records.
///
/// `toggle` starts a recording, and called again finishes it and delivers the
/// transcript. A transcription that fails keeps its recording, so the same
/// call can try it again (`canRetry`) until it's cancelled.
///
/// With a live service, words arrive in `liveTranscript` while the person
/// speaks, and the final transcript is delivered the moment they finish.
@MainActor
@Observable
public final class Dictation {
    public enum Phase: Sendable {
        case idle, starting, recording, transcribing
    }

    public private(set) var phase: Phase = .idle {
        didSet {
            guard isRecording != (oldValue == .recording) else { return }
            AppLifecycle.setRecording(isRecording)
        }
    }

    /// Why the last recording or transcription failed. Clear it once shown.
    public var error: String?

    /// What a live service has heard so far in this recording, else empty.
    public private(set) var liveTranscript = ""

    /// Changes with every recording, so a caller waiting on one can tell it
    /// was cancelled or replaced.
    public private(set) var sessionID = UUID()

    /// A recording finishes on its own after this long, and is transcribed
    /// like one finished by hand.
    public let maximumDuration: Duration

    public var isRecording: Bool { phase == .recording }
    /// Recording or waiting on a transcript.
    public var isActive: Bool { phase != .idle }
    /// Starting the microphone or transcribing, when `toggle` does nothing.
    public var isBusy: Bool { phase == .starting || phase == .transcribing }
    /// A failed transcription's recording is kept for another try.
    public var canRetry: Bool { pendingAudio != nil && !isActive }
    /// A recording under way, or one kept for retry, still belongs here.
    public var hasSession: Bool { isActive || pendingAudio != nil }

    private var pendingAudio: DictationAudio?
    @ObservationIgnored private let input: (any DictationAudioInput)?
    @ObservationIgnored private var recording: (any Recording)?
    @ObservationIgnored private var live: (any LiveTranscription)?
    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var limit: Task<Void, Never>?

    private struct Request {
        let service: TranscriptionService
        let deliver: @MainActor (String) -> Void
    }

    /// - Parameters:
    ///   - input: Where audio comes from; the device microphone by default.
    ///   - maximumDuration: When a recording finishes on its own.
    public init(input: (any DictationAudioInput)? = nil, maximumDuration: Duration = .seconds(4 * 60)) {
        self.input = input
        self.maximumDuration = maximumDuration
    }

    /// Starts recording; finishes a recording and transcribes it; or tries a
    /// failed transcription again. Does nothing while starting or transcribing.
    /// - Parameters:
    ///   - service: How to transcribe. A recording keeps the service it started with.
    ///   - onStart: Called once the microphone is recording, for a haptic or sound.
    ///   - onLiveText: Given the live transcript so far whenever it changes.
    ///   - deliver: Given the final transcript, trimmed and never empty.
    public func toggle(
        using service: TranscriptionService,
        onStart: @escaping @MainActor () -> Void = {},
        onLiveText: (@MainActor (String) -> Void)? = nil,
        deliver: @escaping @MainActor (String) -> Void
    ) {
        guard !isBusy else { return }
        error = nil
        let request = Request(service: service, deliver: deliver)
        if isRecording {
            finishRecording()
        } else if canRetry {
            transcribe(request, recording: nil)
        } else {
            start(request, onStart: onStart, onLiveText: onLiveText)
        }
    }

    /// Stops recording if necessary, then waits until the transcript is
    /// delivered. False when the session was cancelled or replaced, or
    /// transcription failed, so a caller never sends a partial draft.
    public func finish(session: UUID) async -> Bool {
        guard session == sessionID else { return false }
        // Permission and microphone startup may still be in flight.
        if isBusy, let operation { await operation.value }
        guard session == sessionID, error == nil else { return false }
        if isRecording { finishRecording() }
        if let operation { await operation.value }
        return session == sessionID && error == nil && !hasSession
    }

    /// Stops and forgets the recording and any transcription under way.
    /// - Parameter keepingAudio: Keeps a failed recording for retry.
    public func cancel(keepingAudio: Bool = false) {
        if !keepingAudio { pendingAudio = nil }
        error = nil
        sessionID = UUID()
        request = nil
        operation?.cancel()
        operation = nil
        recording?.discard()
        recording = nil
        live?.cancel()
        live = nil
        liveTranscript = ""
        phase = .idle
        recordingEnded()
    }

    /// Stops recording and transcribes what was recorded.
    func finishRecording() {
        guard isRecording, let recording, let request else { return }
        // A quick second tap can leave a recording with only a header.
        guard !recording.isTooShort else {
            cancel()
            return
        }
        recording.stop()
        self.recording = nil
        recordingEnded()
        transcribe(request, recording: recording)
    }

    func resumeAfterInterruption() {
        recording?.resume()
    }

    private func start(_ request: Request, onStart: @escaping @MainActor () -> Void, onLiveText: (@MainActor (String) -> Void)?) {
        sessionID = UUID()
        DictationMicrophone.shared.take(for: self)
        self.request = request
        phase = .starting
        let showLiveText: (String) -> Void = { [weak self] text in
            self?.liveTranscript = text
            onLiveText?(text)
        }
        let inputEnded: () -> Void = { [weak self] in self?.finishRecording() }
        operation = Task {
            do {
                if input == nil { try await DictationMicrophone.shared.prepareBuiltIn() }
                try Task.checkCancellation()
                let session = request.service.live?.start()
                if let session {
                    session.onText = showLiveText
                    live = session
                }
                let recording: any Recording = if session != nil || input != nil {
                    try await StreamRecording(
                        input: input ?? MicrophoneInput(),
                        sampleRate: request.service.live?.sampleRate ?? 24_000,
                        onAudio: { session?.append($0) },
                        onEnd: inputEnded
                    )
                } else {
                    try FileRecording()
                }
                guard !Task.isCancelled else {
                    recording.discard()
                    return
                }
                self.recording = recording
                phase = .recording
                recordingStarted()
                onStart()
            } catch {
                guard !Task.isCancelled else { return }
                cancel()
                self.error = error.localizedDescription
            }
        }
    }

    /// Transcribes a finished recording, or the kept one when `recording` is nil.
    private func transcribe(_ request: Request, recording: (any Recording)?) {
        let live = recording == nil ? nil : self.live
        phase = .transcribing
        // Leaving the app right after finishing still gets the transcript.
        let hold = BackgroundHold("Transcribe Dictation")
        operation = Task {
            defer {
                // A cancelled task may finish after another recording starts.
                if !Task.isCancelled {
                    phase = .idle
                    self.live = nil
                    liveTranscript = ""
                }
                hold.end()
            }
            do {
                let audio = if let recording { try await recording.audio() } else { pendingAudio }
                try Task.checkCancellation()
                guard let audio else {
                    // Nothing was said. Invalidate any waiting send so it
                    // leaves the draft alone.
                    cancel()
                    return
                }
                pendingAudio = audio
                // A live session that failed along the way leaves the whole
                // recording to the ordinary transcriber.
                var text: String? = nil
                if let live { text = try? await live.finish() }
                try Task.checkCancellation()
                if text == nil { text = try await request.service.transcriber.transcribe(audio) }
                try Task.checkCancellation()
                let transcript = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !transcript.isEmpty else {
                    cancel()
                    return
                }
                pendingAudio = nil
                request.deliver(transcript)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func recordingStarted() {
        let session = sessionID
        let duration = maximumDuration
        limit = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard let self, !Task.isCancelled, sessionID == session else { return }
            finishRecording()
        }
    }

    private func recordingEnded() {
        limit?.cancel()
        limit = nil
        DictationMicrophone.shared.release(from: self)
    }
}
