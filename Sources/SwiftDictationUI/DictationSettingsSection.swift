import SwiftUI

/// A settings section for `DictationSettings`, which it reads from the
/// environment: the provider when there's a choice, its API key, and live
/// transcription.
public struct DictationSettingsSection: View {
    private let showsHeader: Bool
    private let usage: String
    @Environment(DictationSettings.self) private var settings
    @State private var key = ""

    /// - Parameters:
    ///   - showsHeader: Off on a page of its own, whose title already names it.
    ///   - usage: Begins the footer, such as "Enables dictation in the composer".
    public init(showsHeader: Bool = true, usage: String = "Enables dictation") {
        self.showsHeader = showsHeader
        self.usage = usage
    }

    public var body: some View {
        @Bindable var settings = settings
        Section {
            if TranscriptionProvider.allCases.count > 1 {
                Picker("Provider", selection: $settings.provider) {
                    ForEach(TranscriptionProvider.allCases) { Text($0.name).tag($0) }
                }
            }
            SecureField("\(settings.provider.name) API key", text: $key)
                .textContentType(.password)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            Button("Save API Key") { Task { await settings.save(key) } }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines) == settings.apiKey)
            if let error = settings.error {
                Text(error).foregroundStyle(.red)
            }
            if settings.allowsLive, settings.provider.supportsLive {
                Toggle("Live Transcription", isOn: $settings.isLive)
            }
        } header: {
            if showsHeader { Text("Dictation") }
        } footer: {
            Text(footer)
        }
        .onChange(of: settings.apiKey, initial: true) { key = settings.apiKey }
    }

    private var footer: String {
        let live = settings.usesLive
        let model = settings.provider.modelName(live: live)
        return live
            ? "\(usage) using \(model), which transcribes while you speak, so the text is ready as soon as you finish."
            : "\(usage) using \(model)"
    }
}
