import SwiftUI

/// The microphone, or what dictation is doing instead: a spinner while
/// starting or transcribing, and a retry arrow for a failed transcription.
public struct DictationSymbol: View {
    let state: DictationButtonState
    let scale: CGFloat
    @ScaledMetric(relativeTo: .body) private var size = 20

    #if os(iOS)
    /// The microphone's stand hangs a little below its frame's center, which
    /// shows beside round controls. Lifting it centers it.
    private let microphoneLift: CGFloat = 0.45
    #else
    private let microphoneLift: CGFloat = 0
    #endif

    /// - Parameter scale: Scales the microphone glyph. Animate this, rather
    ///   than its font, to resize it with surrounding layout, such as a
    ///   composer growing with the keyboard.
    public init(state: DictationButtonState, scale: CGFloat = 1) {
        self.state = state
        self.scale = scale
    }

    public var body: some View {
        Group {
            switch state {
            case .starting, .transcribing:
                ProgressView()
                    #if os(iOS)
                    .controlSize(.regular)
                    #else
                    .controlSize(.small)
                    #endif
            case .ready, .recording, .sending:
                Group {
                    if state == .recording {
                        RecordingMic()
                    } else {
                        Image(systemName: "mic")
                    }
                }
                .font(.body.weight(.medium))
                .offset(y: -microphoneLift)
                .scaleEffect(scale)
            case .retry:
                Image(systemName: "arrow.clockwise")
            }
        }
        .imageScale(.large)
        .frame(width: size, height: size)
    }
}

/// A pulsing filled microphone, for anywhere that shows a recording, such as
/// a list row whose draft is being dictated.
public struct RecordingMic: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        Image(systemName: "mic.fill")
            .symbolEffect(.pulse, isActive: !reduceMotion)
    }
}
