import SwiftDictation

/// What a dictation button shows. A failed recording offers Retry while
/// dictation is idle; an app sending a dictated draft can show `.sending`
/// while it waits for the transcript.
public enum DictationButtonState: Sendable, Equatable {
    case ready, starting, recording, transcribing, sending, retry

    @MainActor
    public init(dictation: Dictation, isSending: Bool = false) {
        if isSending {
            self = .sending
            return
        }
        switch dictation.phase {
        case .idle: self = dictation.canRetry ? .retry : .ready
        case .starting: self = .starting
        case .recording: self = .recording
        case .transcribing: self = .transcribing
        }
    }

    public var isEnabled: Bool {
        switch self {
        case .ready, .recording, .retry: true
        case .starting, .transcribing, .sending: false
        }
    }

    public var label: String {
        switch self {
        case .ready: "Dictate"
        case .starting: "Starting Microphone"
        case .recording: "Finish Dictation"
        case .transcribing: "Transcribing"
        case .sending: "Sending Dictation"
        case .retry: "Retry Transcription"
        }
    }

    public var value: String {
        switch self {
        case .ready: "Ready"
        case .recording: "Recording"
        case .starting, .transcribing, .sending: ""
        case .retry: "Recording available"
        }
    }
}
