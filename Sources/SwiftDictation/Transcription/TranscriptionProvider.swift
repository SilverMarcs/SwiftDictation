import Foundation

/// The services an app can offer in its settings. Add a case, with its
/// transcribers, to offer another.
public enum TranscriptionProvider: String, CaseIterable, Identifiable, Sendable {
    case openAI = "openai"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .openAI: "OpenAI"
        }
    }

    /// Whether it can transcribe while the person speaks.
    public var supportsLive: Bool {
        switch self {
        case .openAI: true
        }
    }

    /// The model it transcribes with, for settings to name.
    public func modelName(live: Bool) -> String {
        switch self {
        case .openAI: live ? "gpt-live-transcribe" : "gpt-transcribe"
        }
    }

    public func service(apiKey: String, live: Bool) -> TranscriptionService {
        switch self {
        case .openAI: .openAI(apiKey: apiKey, live: live && supportsLive)
        }
    }
}
