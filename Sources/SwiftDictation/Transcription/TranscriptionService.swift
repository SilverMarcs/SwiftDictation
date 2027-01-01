import Foundation

/// Turns a finished recording into text.
public protocol Transcriber: Sendable {
    func transcribe(_ audio: DictationAudio) async throws -> String
}

/// Transcribes while the person speaks, from mono PCM16 audio streamed to it.
public protocol LiveTranscriber: Sendable {
    /// The sample rate of the audio a session takes.
    var sampleRate: Double { get }
    /// Opens a session. Audio can be appended straight away; it's sent once
    /// the connection opens.
    @MainActor func start() -> any LiveTranscription
}

/// One live transcription, from the first word to the final transcript.
@MainActor
public protocol LiveTranscription: AnyObject {
    /// Called with the whole transcript so far whenever it changes.
    var onText: ((String) -> Void)? { get set }
    /// Mono little-endian PCM16 at the transcriber's sample rate.
    func append(_ audio: Data)
    /// Ends the audio and returns the final transcript. Throws when the
    /// session failed along the way; the recording is then transcribed whole.
    func finish() async throws -> String
    func cancel()
}

/// What dictation transcribes with: a transcriber for finished recordings,
/// and optionally a live one that transcribes while the person speaks.
///
/// A live service still records everything: when the live session fails, the
/// whole recording goes to `transcriber` instead, and so does a retry.
public struct TranscriptionService: Sendable {
    public var transcriber: any Transcriber
    public var live: (any LiveTranscriber)?

    public init(transcriber: any Transcriber, live: (any LiveTranscriber)? = nil) {
        self.transcriber = transcriber
        self.live = live
    }

    public var isLive: Bool { live != nil }
}

public extension TranscriptionService {
    /// OpenAI's `gpt-transcribe`, or `gpt-live-transcribe` over the Realtime API when `live`.
    static func openAI(apiKey: String, live: Bool = false) -> TranscriptionService {
        TranscriptionService(
            transcriber: OpenAITranscriber(apiKey: apiKey),
            live: live ? OpenAILiveTranscriber(apiKey: apiKey) : nil
        )
    }
}

/// A recording to upload, with the name and type a provider needs for it.
public struct DictationAudio: Sendable, Equatable {
    public var data: Data
    public var fileName: String
    public var contentType: String

    public init(data: Data, fileName: String, contentType: String) {
        self.data = data
        self.fileName = fileName
        self.contentType = contentType
    }

    public static func m4a(_ data: Data) -> DictationAudio {
        DictationAudio(data: data, fileName: "dictation.m4a", contentType: "audio/mp4")
    }

    /// Wraps mono little-endian PCM16 in a WAV header.
    public static func wav(pcm: Data, sampleRate: Double) -> DictationAudio {
        DictationAudio(data: WAV.file(pcm: pcm, sampleRate: Int(sampleRate)), fileName: "dictation.wav", contentType: "audio/wav")
    }
}

/// An error whose message is meant for the person dictating.
public struct DictationError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
