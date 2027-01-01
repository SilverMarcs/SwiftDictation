#if os(iOS)
import AVFAudio
import Testing
@testable import SwiftDictation

@MainActor
struct DictationMicrophoneTests {
    @Test func preservesExternalPlayback() {
        let outputs: [AVAudioSession.Port?] = [.bluetoothA2DP, .bluetoothLE, .headphones, .usbAudio, nil]
        for output in outputs {
            let options = DictationMicrophone.defaultSessionOptions(for: output)
            #expect(options == [.duckOthers, .allowBluetoothA2DP])
        }
    }

    @Test func prefersSpeakerForBuiltInPlayback() {
        for output in [AVAudioSession.Port.builtInSpeaker, .builtInReceiver] {
            let options = DictationMicrophone.defaultSessionOptions(for: output)
            #expect(options == [.duckOthers, .allowBluetoothA2DP, .defaultToSpeaker])
        }
    }
}
#endif
