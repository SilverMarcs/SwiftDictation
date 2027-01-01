import Foundation
#if os(iOS)
import UIKit
#endif

/// What dictation asks of the app around it on iOS. Nothing in an app
/// extension, such as a keyboard, which has no `UIApplication`.
@MainActor
enum AppLifecycle {
    #if os(iOS)
    static let application: UIApplication? =
        Bundle.main.bundleURL.pathExtension == "appex" ? nil : UIApplication.shared
    #endif

    /// Keeps the screen on while recording.
    static func setRecording(_ isRecording: Bool) {
        #if os(iOS)
        application?.isIdleTimerDisabled = isRecording
        #endif
    }
}

/// Keeps the iOS app running for a while after it leaves the screen, so a
/// transcription under way can finish. Does nothing on the Mac.
@MainActor
final class BackgroundHold {
    #if os(iOS)
    private var task = UIBackgroundTaskIdentifier.invalid
    #endif

    init(_ name: String) {
        #if os(iOS)
        // Held strongly, so time running out always ends the task.
        task = AppLifecycle.application?.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { self.end() }
        } ?? .invalid
        #endif
    }

    func end() {
        #if os(iOS)
        guard task != .invalid else { return }
        AppLifecycle.application?.endBackgroundTask(task)
        task = .invalid
        #endif
    }
}
