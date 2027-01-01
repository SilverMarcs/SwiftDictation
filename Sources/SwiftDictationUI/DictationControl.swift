import SwiftUI

public enum DictationButtonMetrics {
    /// A dictation button's width beside text: a comfortable touch target on iOS.
    #if os(macOS)
    public static let width: CGFloat = 36
    #else
    public static let width: CGFloat = 44
    #endif

    /// The microphone's scale beside a line of body text.
    #if os(macOS)
    public static let inlineScale: CGFloat = 13.0 / 18
    #else
    public static let inlineScale: CGFloat = 18.0 / 23
    #endif
}

public extension View {
    /// Colors, describes and enables a dictation button for its state, and
    /// offers to discard a recording waiting to be retried.
    func dictationControl(_ state: DictationButtonState, isEnabled: Bool = true, discard: @escaping () -> Void) -> some View {
        let color: Color = switch state {
        case .recording: .accentColor
        case .retry: .orange
        default: .secondary
        }
        return foregroundStyle(color)
            .tint(color)
            .disabled(!isEnabled || !state.isEnabled)
            .accessibilityLabel(state.label)
            .accessibilityValue(state.value)
            .help(state == .recording ? "Finish dictation and transcribe" : state.label)
            .contextMenu {
                if state == .retry {
                    Button("Discard Recording", systemImage: "trash", role: .destructive, action: discard)
                }
            }
    }

    /// Explains a failed recording, and offers to try a kept one again.
    func dictationErrorAlert(_ dictation: Dictation, retry: @escaping () -> Void) -> some View {
        modifier(DictationErrorAlert(dictation: dictation, retry: retry))
    }
}

private struct DictationErrorAlert: ViewModifier {
    let dictation: Dictation
    let retry: () -> Void

    func body(content: Content) -> some View {
        content
            .alert(dictation.canRetry ? "Couldn’t Transcribe" : "Couldn’t Dictate", isPresented: Binding(
                get: { dictation.error != nil },
                set: { if !$0 { dictation.error = nil } }
            )) {
                if dictation.canRetry {
                    Button("Retry", action: retry)
                    Button("Cancel", role: .cancel) {}
                } else {
                    Button("OK") {}
                }
            } message: {
                if !dictation.canRetry, let error = dictation.error {
                    Text(error)
                }
            }
    }
}
