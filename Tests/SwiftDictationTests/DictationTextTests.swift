import Foundation
import Testing
@testable import SwiftDictation

@Suite struct DictationInsertionTests {
    @Test func appendsWithASpaceAfterAWord() {
        #expect(DictationInsertion.insert("world", into: "Hello") == "Hello world")
    }

    @Test func addsNoSpaceAfterWhitespaceOrBeforePunctuation() {
        #expect(DictationInsertion.insert("world", into: "Hello ") == "Hello world")
        #expect(DictationInsertion.insert(", world", into: "Hello") == "Hello, world")
    }

    @Test func insertsAtTheSelectionWithSpacesOnBothSides() {
        let draft = "onetwo"
        let result = DictationInsertion.insert("and", into: draft, at: NSRange(location: 3, length: 0))
        #expect(result == "one and two")
    }

    @Test func replacesTheSelection() {
        let result = DictationInsertion.insert("big", into: "a small dog", at: NSRange(location: 2, length: 5))
        #expect(result == "a big dog")
    }
}

@Suite struct LiveTypingTests {
    @Test func typesOnlyWhatsNew() {
        var typing = LiveTyping(textBefore: "Hi")
        #expect(typing.newText(for: "there") == " there")
        #expect(typing.newText(for: "there, friend") == ", friend")
        #expect(typing.newText(for: "there, friend") == nil)
    }

    @Test func leavesARevisedTranscriptAsTyped() {
        var typing = LiveTyping(textBefore: nil)
        #expect(typing.newText(for: "their") == "their")
        #expect(typing.newText(for: "there it is") == nil)
    }
}

@Suite struct AudioTests {
    @Test func wavHeaderDescribesMonoPCM16() {
        let pcm = Data(repeating: 0, count: 480)
        let wav = WAV.file(pcm: pcm, sampleRate: 24_000)
        #expect(wav.count == 44 + 480)
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<16], as: UTF8.self) == "WAVEfmt ")
        let rate = wav[24..<28].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(UInt32(littleEndian: rate) == 24_000)
    }

    @Test func silenceHasNoSoundButSpeechDoes() {
        let silence = Data(repeating: 0, count: 4096)
        #expect(!Silence.hasSound(pcm: silence))
        var tone = [Int16](repeating: 0, count: 2048)
        for i in tone.indices { tone[i] = Int16(8000 * sin(Double(i) / 10)) }
        let speech = tone.withUnsafeBufferPointer { Data(buffer: $0) }
        #expect(Silence.hasSound(pcm: speech))
    }
}

@MainActor
@Suite struct SettingsTests {
    final class MemoryStore: DictationKeyStore, @unchecked Sendable {
        var keys: [TranscriptionProvider: String] = [:]
        func key(for provider: TranscriptionProvider) async -> String { keys[provider] ?? "" }
        func setKey(_ key: String, for provider: TranscriptionProvider) async throws { keys[provider] = key }
    }

    @Test func enablesOnceAKeyIsSavedAndOffersLive() async {
        let defaults = UserDefaults(suiteName: "SwiftDictationTests.\(UUID())")!
        let settings = DictationSettings(keyStore: MemoryStore(), defaults: defaults)
        #expect(settings.service == nil)
        await settings.save("  sk-test \n")
        #expect(settings.apiKey == "sk-test")
        #expect(settings.service?.isLive == false)
        settings.isLive = true
        #expect(settings.service?.isLive == true)
        #expect(DictationSettings(keyStore: MemoryStore(), defaults: defaults).isLive)
    }

    @Test func appsCanTurnLiveOff() async {
        let defaults = UserDefaults(suiteName: "SwiftDictationTests.\(UUID())")!
        defaults.set(true, forKey: "dictation.live")
        let settings = DictationSettings(keyStore: MemoryStore(), defaults: defaults, allowsLive: false)
        await settings.save("sk-test")
        #expect(settings.service?.isLive == false)
    }
}
