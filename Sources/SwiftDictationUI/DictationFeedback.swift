import SwiftUI

/// A dictation moment worth a haptic. Distinct even when the same moment
/// happens twice in a row, so it can trigger `sensoryFeedback`.
public struct DictationFeedback: Equatable, Sendable {
    public enum Kind: Sendable {
        case recordingStarted, transcriptReady
    }

    public let kind: Kind
    private let id = UUID()

    public init(_ kind: Kind) {
        self.kind = kind
    }
}

#if os(iOS)
public extension DictationFeedback.Kind {
    var sensoryFeedback: SensoryFeedback {
        .impact(weight: .light, intensity: 0.8)
    }
}
#endif
