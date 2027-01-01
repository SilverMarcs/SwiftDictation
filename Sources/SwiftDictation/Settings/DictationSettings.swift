import Foundation

/// The person's dictation choices: which provider, its API key, and whether
/// to transcribe live. Dictation is enabled once a key is saved.
///
/// Create one for the app and share it, such as through the SwiftUI
/// environment. Keys load in the background, so launch never waits on the
/// keychain.
@MainActor
@Observable
public final class DictationSettings {
    /// The provider dictation uses, and whose key `apiKey` is.
    public var provider: TranscriptionProvider {
        didSet {
            guard provider != oldValue else { return }
            defaults.set(provider.rawValue, forKey: Self.providerDefault)
            loadKey()
        }
    }

    /// Whether to transcribe while the person speaks, when the provider can.
    public var isLive: Bool {
        didSet { defaults.set(isLive, forKey: Self.liveDefault) }
    }

    /// The selected provider's key, or empty.
    public private(set) var apiKey = ""
    /// Why the last save failed.
    public var error: String?

    public var isEnabled: Bool { !apiKey.isEmpty }
    /// Whether the app offers live transcription at all.
    public let allowsLive: Bool
    public var usesLive: Bool { allowsLive && isLive && provider.supportsLive }

    /// What to pass to `Dictation.toggle`, once a key is saved.
    public var service: TranscriptionService? {
        isEnabled ? provider.service(apiKey: apiKey, live: usesLive) : nil
    }

    @ObservationIgnored private let keyStore: any DictationKeyStore
    @ObservationIgnored private let defaults: UserDefaults
    /// Bumped by each load and save, so an older read never replaces a newer key.
    @ObservationIgnored private var keyGeneration = 0

    private static let providerDefault = "dictation.provider"
    private static let liveDefault = "dictation.live"

    /// - Parameters:
    ///   - keyStore: Where keys are kept; the keychain by default.
    ///   - defaults: Where the provider and live choices are kept.
    ///   - allowsLive: Offers live transcription when the provider supports it.
    public init(
        keyStore: any DictationKeyStore = KeychainDictationKeyStore(),
        defaults: UserDefaults = .standard,
        allowsLive: Bool = true
    ) {
        self.keyStore = keyStore
        self.allowsLive = allowsLive
        self.defaults = defaults
        provider = defaults.string(forKey: Self.providerDefault).flatMap(TranscriptionProvider.init(rawValue:)) ?? .openAI
        isLive = defaults.bool(forKey: Self.liveDefault)
        loadKey()
    }

    /// Saves the selected provider's key; an empty one turns dictation off.
    public func save(_ value: String) async {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = provider
        keyGeneration += 1
        let generation = keyGeneration
        do {
            try await keyStore.setKey(key, for: provider)
            guard generation == keyGeneration, provider == self.provider else { return }
            apiKey = key
            error = nil
        } catch {
            guard generation == keyGeneration else { return }
            self.error = error.localizedDescription
        }
    }

    private func loadKey() {
        keyGeneration += 1
        let generation = keyGeneration
        let provider = provider
        apiKey = ""
        Task { [weak self, keyStore] in
            let key = await keyStore.key(for: provider)
            guard let self, generation == keyGeneration else { return }
            apiKey = key
        }
    }
}
