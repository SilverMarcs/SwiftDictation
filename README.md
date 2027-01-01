# SwiftDictation

Dictation for iOS and macOS apps: record the microphone, transcribe with a provider such as OpenAI, and put the text where it belongs. Recorded or live.

- **`SwiftDictation`**: `Dictation` (recording, transcription, retry), providers, `DictationSettings`, text insertion. No UI.
- **`SwiftDictationUI`**: SwiftUI controls on top, and re-exports `SwiftDictation`.

Requires iOS 26 / macOS 26. Add `https://github.com/SilverMarcs/SwiftDictation` and link `SwiftDictationUI` (or only `SwiftDictation` in an extension).

The app needs `NSMicrophoneUsageDescription`, and on the Mac the `com.apple.security.device.audio-input` entitlement when sandboxed.

## Quick start

```swift
import SwiftDictationUI

@main struct MyApp: App {
    @State private var settings = DictationSettings()   // key in the keychain

    var body: some Scene {
        WindowGroup {
            ContentView().environment(settings)
        }
        Settings {
            Form { DictationSettingsSection() }.environment(settings)
        }
    }
}

struct NoteEditor: View {
    @State private var note = ""
    @State private var dictation = FieldDictation()

    var body: some View {
        TextField("Note", text: $note)
            .overlay(alignment: .trailing) {
                FieldDictationButton(dictation: dictation, field: "note", text: $note)
            }
            .fieldDictation(dictation)   // error alert, haptics, cancel on disappear
    }
}
```

## Your own control

`Dictation` is the engine. One per composer or field; `DictationMicrophone.shared` makes sure only one records, finishing another's recording when a new one starts.

```swift
let dictation = Dictation()

guard let service = settings.service else { return }
dictation.toggle(using: service) {
    // recording started: play a haptic
} deliver: { transcript in
    draft = DictationInsertion.insert(transcript, into: draft, at: selection)
}
```

- `toggle` starts, finishes and transcribes, or retries a failed transcription (`canRetry`).
- `phase`, `error`, `isRecording`, `isActive` drive UI. `DictationButtonState(dictation:)`, `DictationSymbol`, `.dictationControl(_:discard:)` and `.dictationErrorAlert(_:retry:)` are the pieces `FieldDictationButton` is built from.
- `finish(session:)` waits for the transcript, for a Send button pressed mid-recording. It returns false if the recording was cancelled or failed.
- Recordings finish on their own after `maximumDuration` (4 minutes by default). Silence is never sent.
- On iOS a recording keeps going in the background and survives interruptions. Set `DictationMicrophone.shared.willRecord` to stop your own media first.

## Live transcription

Pass a live service, or let the person turn on **Live Transcription** in `DictationSettingsSection`:

```swift
dictation.toggle(using: .openAI(apiKey: key, live: true), onLiveText: { partial in
    preview = partial
}) { final in
    draft = DictationInsertion.insert(final, into: draft)
}
```

Words arrive in `liveTranscript` (observable) and `onLiveText` while the person speaks. The final transcript still goes to `deliver`, ready the moment they stop. Dictation records the audio either way, so if the live connection drops, the whole recording goes to the ordinary transcriber and nothing is lost.

To type words into a field as they're spoken (for example, a keyboard's `textDocumentProxy`), `LiveTyping` gives only the new text each time:

```swift
var typing = LiveTyping(textBefore: proxy.documentContextBeforeInput)
dictation.toggle(using: service, onLiveText: { text in
    if let new = typing.newText(for: text) { proxy.insertText(new) }
}) { final in
    if let new = typing.newText(for: final) { proxy.insertText(new) }
}
```

## Providers

A `TranscriptionService` pairs a `Transcriber` (finished recordings) with an optional `LiveTranscriber`. OpenAI ships: `OpenAITranscriber` (`gpt-transcribe`) and `OpenAILiveTranscriber` (`gpt-live-transcribe` over the Realtime API).

To add one such as Gemini, implement `Transcriber` (and `LiveTranscriber` with a `LiveTranscription` session if it streams), then add a case to `TranscriptionProvider` so `DictationSettings` and its section offer it.

## Other audio sources

Keyboard extensions can't use `AVAudioEngine`. Conform any PCM source, such as a hidden web view's `getUserMedia`, to `DictationAudioInput` and pass it in: `Dictation(input: webMicrophone)`. A custom input handles its own permission and audio session.

## Settings and keys

`DictationSettings(keyStore:defaults:allowsLive:)` keeps the provider and live choice in user defaults and each key in a `DictationKeyStore`:

- `KeychainDictationKeyStore(service:accessGroup:)`: the default. Use an access group to share the key with an extension.
- `UserDefaultsDictationKeyStore(suiteName:)`: for debug builds or an app group.
- Your own, to keep keys where an app already has them.
