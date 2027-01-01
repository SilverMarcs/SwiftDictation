import SwiftUI

/// Dictates into a form's text fields, one field at a time, adding each
/// transcript to the end of the field's text.
///
/// ```swift
/// @State private var dictation = FieldDictation()
///
/// TextField("Reply", text: $reply)
///     .overlay(alignment: .trailing) {
///         FieldDictationButton(dictation: dictation, field: "reply", text: $reply)
///     }
/// // On the form:
/// .fieldDictation(dictation)
/// ```
@MainActor
@Observable
public final class FieldDictation {
    public let dictation: Dictation
    /// The field the recording, or a recording to retry, is for.
    private var field: AnyHashable?
    @ObservationIgnored private var text: Binding<String>?
    public private(set) var feedback: DictationFeedback?

    public init(dictation: Dictation = Dictation()) {
        self.dictation = dictation
    }

    /// Whether a recording is starting, under way or being transcribed.
    public var isActive: Bool { dictation.isActive }

    public func cancel() { dictation.cancel() }

    /// Whether a recording for another field is under way, or waiting to be retried.
    public func isBusy(elsewhere field: AnyHashable) -> Bool {
        dictation.hasSession && self.field != field
    }

    public func toggle(_ field: AnyHashable, text: Binding<String>, using settings: DictationSettings) {
        guard let service = settings.service, !isBusy(elsewhere: field) else { return }
        self.field = field
        self.text = text
        dictation.toggle(using: service) { [weak self] in
            self?.feedback = DictationFeedback(.recordingStarted)
        } deliver: { [weak self] transcript in
            guard let self, let text = self.text else { return }
            text.wrappedValue = DictationInsertion.insert(transcript, into: text.wrappedValue)
            feedback = DictationFeedback(.transcriptReady)
        }
    }

    public func retry(using settings: DictationSettings) {
        guard let field, let text else { return }
        toggle(field, text: text, using: settings)
    }
}

/// Dictates into the text field beside it, once a key is saved in
/// `DictationSettings`, which it reads from the environment.
public struct FieldDictationButton: View {
    let dictation: FieldDictation
    let field: AnyHashable
    @Binding var text: String
    @Environment(DictationSettings.self) private var settings

    public init(dictation: FieldDictation, field: AnyHashable, text: Binding<String>) {
        self.dictation = dictation
        self.field = field
        _text = text
    }

    public var body: some View {
        if settings.isEnabled {
            let isBusyElsewhere = dictation.isBusy(elsewhere: field)
            let state = isBusyElsewhere ? DictationButtonState.ready : DictationButtonState(dictation: dictation.dictation)
            let width = DictationButtonMetrics.width
            Button {
                dictation.toggle(field, text: $text, using: settings)
            } label: {
                // A full touch target, reaching past the symbol without
                // pushing the field or the row out.
                DictationSymbol(state: state, scale: DictationButtonMetrics.inlineScale)
                    .frame(width: width)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                    .padding(.horizontal, -(width - 20) / 2)
                    .padding(.vertical, -8)
            }
            .buttonStyle(.borderless)
            .dictationControl(state, isEnabled: !isBusyElsewhere) { dictation.cancel() }
        }
    }
}

public extension View {
    /// Ends a form's recording with the form, explains one that fails, and
    /// plays its haptics.
    func fieldDictation(_ dictation: FieldDictation) -> some View {
        modifier(FieldDictationLifecycle(dictation: dictation))
    }

    /// Plays dictation's haptics on iOS: a tap when recording starts and when
    /// a transcript lands, and an error when it fails.
    func dictationHaptics(_ feedback: DictationFeedback?, error: String?) -> some View {
        #if os(iOS)
        self
            .sensoryFeedback(trigger: feedback) { _, event in event?.kind.sensoryFeedback }
            .sensoryFeedback(.error, trigger: error) { _, error in error != nil }
        #else
        self
        #endif
    }
}

private struct FieldDictationLifecycle: ViewModifier {
    let dictation: FieldDictation
    @Environment(DictationSettings.self) private var settings

    func body(content: Content) -> some View {
        content
            .onChange(of: settings.isEnabled) {
                if !settings.isEnabled { dictation.cancel() }
            }
            .onDisappear { dictation.cancel() }
            .dictationErrorAlert(dictation.dictation) { dictation.retry(using: settings) }
            .dictationHaptics(dictation.feedback, error: dictation.dictation.error)
    }
}
