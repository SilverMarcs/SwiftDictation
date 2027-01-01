import AVFoundation
#if os(iOS)
import UIKit
#endif

/// The microphone makes one recording at a time, whichever `Dictation` it's
/// for: starting one finishes any other. It also prepares the built-in
/// microphone: permission, and on iOS the audio session and interruptions.
@MainActor
@Observable
public final class DictationMicrophone {
    public static let shared = DictationMicrophone()

    /// The dictation recording, or starting to, if any.
    public internal(set) var owner: Dictation?

    /// Runs just before the built-in microphone takes the audio session, for
    /// example to stop media the app is playing.
    @ObservationIgnored public var willRecord: (@MainActor () -> Void)?

    #if os(iOS)
    /// The audio session's options while recording with the built-in microphone.
    @ObservationIgnored public var sessionOptions: AVAudioSession.CategoryOptions = [.duckOthers, .allowBluetoothA2DP, .defaultToSpeaker]
    @ObservationIgnored private var interruptionObserver: (any NSObjectProtocol)?
    /// Whether the built-in microphone set up the audio session, and so
    /// restores it; a custom input's session is its own.
    @ObservationIgnored private var ownsSession = false
    #endif

    private init() {}

    /// Whether `dictation` is the one recording.
    public func isRecording(_ dictation: Dictation) -> Bool {
        owner === dictation && dictation.isRecording
    }

    /// Another dictation's recording ends where this one starts: one still
    /// recording is transcribed, one still starting is dropped.
    func take(for dictation: Dictation) {
        if let other = owner, other !== dictation {
            if other.isRecording { other.finishRecording() } else { other.cancel() }
        }
        owner = dictation
    }

    /// Only the recording dictation gives up the audio session, so another's
    /// cancel can't stop its recording.
    func release(from dictation: Dictation) {
        guard owner === dictation else { return }
        owner = nil
        #if os(iOS)
        guard ownsSession else { return }
        ownsSession = false
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        // Restore the default so later app sounds don't duck music again.
        try? session.setCategory(.soloAmbient, mode: .default)
        #endif
    }

    /// Asks for permission and readies the built-in microphone.
    func prepareBuiltIn() async throws {
        #if os(macOS)
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        #else
        let allowed = await AVAudioApplication.requestRecordPermission()
        #endif
        guard allowed else { throw DictationError("Allow microphone access in Settings to dictate.") }
        try Task.checkCancellation()
        willRecord?()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        ownsSession = true
        try session.setCategory(.playAndRecord, mode: .default, options: sessionOptions)
        // Recording otherwise suppresses haptics while the session is active.
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
        observeInterruptions()
        #endif
    }

    #if os(iOS)
    /// A call, Siri or another app's recording pauses the recording; it picks
    /// up where it was once the system says it can.
    private func observeInterruptions() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            guard let type = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: type) == .ended,
                  let options = info?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) else { return }
            MainActor.assumeIsolated {
                guard let owner = self?.owner, owner.isRecording else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                owner.resumeAfterInterruption()
            }
        }
    }
    #endif
}
