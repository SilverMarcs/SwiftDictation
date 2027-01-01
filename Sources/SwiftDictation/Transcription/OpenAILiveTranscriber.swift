import Foundation

/// Streams audio to OpenAI's `gpt-live-transcribe` over the Realtime API and
/// reports words while the person speaks.
public struct OpenAILiveTranscriber: LiveTranscriber {
    public let apiKey: String
    public let model: String
    public var sampleRate: Double { 24_000 }

    public init(apiKey: String, model: String = "gpt-live-transcribe") {
        self.apiKey = apiKey
        self.model = model
    }

    @MainActor
    public func start() -> any LiveTranscription {
        OpenAILiveTranscription(apiKey: apiKey, model: model, sampleRate: Int(sampleRate))
    }
}

/// One Realtime transcription session. Words arrive as deltas that only ever
/// append; committing the audio at the end releases the final transcript.
@MainActor
final class OpenAILiveTranscription: LiveTranscription {
    var onText: ((String) -> Void)?
    private var text = ""
    private var failure: DictationError?
    private var socket: URLSessionWebSocketTask?
    private var finalTranscript: CheckedContinuation<String, any Error>?

    /// How long `finish` waits for the final transcript after committing.
    private static let finalTimeout = Duration.seconds(5)

    init(apiKey: String, model: String, sampleRate: Int) {
        var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        socket.resume()
        // Sends queue until the connection opens, so audio can follow straight away.
        send([
            "type": "session.update",
            "session": [
                "type": "transcription",
                "audio": [
                    "input": [
                        "format": ["type": "audio/pcm", "rate": sampleRate],
                        "transcription": ["model": model],
                        // One commit at the end instead of server-side turns.
                        "turn_detection": NSNull(),
                    ],
                ],
            ],
        ])
        Task { [weak self] in
            do {
                while true {
                    let message = try await socket.receive()
                    guard let self, self.socket === socket else { return }
                    self.handle(message)
                }
            } catch {
                guard let self, self.socket === socket else { return }
                let status = (socket.response as? HTTPURLResponse)?.statusCode
                self.fail(status == 401 ? "OpenAI rejected the API key." : "Lost the connection to OpenAI.")
            }
        }
    }

    func append(_ audio: Data) {
        guard failure == nil else { return }
        send(["type": "input_audio_buffer.append", "audio": audio.base64EncodedString()])
    }

    func finish() async throws -> String {
        defer { close() }
        if let failure { throw failure }
        guard socket != nil else { throw CancellationError() }
        send(["type": "input_audio_buffer.commit"])
        let timeout = Task { [weak self] in
            try await Task.sleep(for: Self.finalTimeout)
            self?.resolve(.failure(DictationError("OpenAI didn't finish the live transcript in time.")))
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { finalTranscript = $0 }
    }

    func cancel() {
        resolve(.failure(CancellationError()))
        close()
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        guard case .string(let string) = message,
              let event = try? JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any],
              let type = event["type"] as? String else { return }
        switch type {
        case "conversation.item.input_audio_transcription.delta":
            guard let delta = event["delta"] as? String, !delta.isEmpty else { return }
            text += delta
            onText?(text)
        case "conversation.item.input_audio_transcription.completed":
            let transcript = event["transcript"] as? String ?? text
            if transcript != text {
                text = transcript
                onText?(text)
            }
            resolve(.success(transcript))
        case "conversation.item.input_audio_transcription.failed":
            fail("OpenAI couldn't transcribe the recording.")
        case "error":
            let message = (event["error"] as? [String: Any])?["message"] as? String ?? "OpenAI reported an error."
            // OpenAI's key error is long and echoes part of the key.
            fail(message.localizedCaseInsensitiveContains("API key") ? "OpenAI rejected the API key." : message)
        default:
            break
        }
    }

    private func send(_ event: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in
                guard let self, self.socket === socket else { return }
                self.fail("Lost the connection to OpenAI.")
            }
        }
    }

    private func fail(_ message: String) {
        guard failure == nil else { return }
        let failure = DictationError(message)
        self.failure = failure
        resolve(.failure(failure))
        close()
    }

    private func resolve(_ result: Result<String, any Error>) {
        finalTranscript?.resume(with: result)
        finalTranscript = nil
    }

    private func close() {
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
    }
}
