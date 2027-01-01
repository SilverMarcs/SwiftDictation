import Foundation
import Testing
@testable import SwiftDictation

/// Plays audio it's given instead of the microphone.
@MainActor
final class FakeInput: DictationAudioInput {
    private var continuation: AsyncThrowingStream<Data, any Error>.Continuation?
    private(set) var sampleRate: Double?

    func start(sampleRate: Double) async throws -> AsyncThrowingStream<Data, any Error> {
        self.sampleRate = sampleRate
        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        self.continuation = continuation
        return stream
    }

    func stop() {
        continuation?.finish()
        continuation = nil
    }

    func speak(seconds: Double = 0.5) {
        let count = Int((sampleRate ?? 24_000) * seconds)
        let samples = (0..<count).map { Int16(8000 * sin(Double($0) / 10)) }
        continuation?.yield(samples.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    func hush(seconds: Double = 0.5) {
        continuation?.yield(Data(count: Int((sampleRate ?? 24_000) * seconds) * 2))
    }

    /// Ends capture as a device change would.
    func end() { continuation?.finish() }
}

actor FakeTranscriber: Transcriber {
    var results: [Result<String, DictationError>]
    private(set) var received: [DictationAudio] = []

    init(_ results: [Result<String, DictationError>]) { self.results = results }

    func transcribe(_ audio: DictationAudio) async throws -> String {
        received.append(audio)
        return try results.removeFirst().get()
    }
}

struct FakeLiveTranscriber: LiveTranscriber {
    let session: FakeLiveSession
    var sampleRate: Double { 16_000 }
    @MainActor func start() -> any LiveTranscription { session }
}

@MainActor
final class FakeLiveSession: LiveTranscription {
    var onText: ((String) -> Void)?
    var fails = false
    private(set) var bytes = 0
    private(set) var isCancelled = false

    func append(_ audio: Data) {
        bytes += audio.count
        onText?("hello")
    }

    func finish() async throws -> String {
        if fails { throw DictationError("socket closed") }
        return " hello world "
    }

    func cancel() { isCancelled = true }
}

@MainActor
@Suite(.serialized) struct DictationTests {
    /// Lets the dictation's tasks run.
    func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
    }

    func record(_ dictation: Dictation, _ input: FakeInput, service: TranscriptionService, delivered: @escaping @MainActor (String) -> Void) async {
        dictation.toggle(using: service, deliver: delivered)
        await settle()
        #expect(dictation.isRecording)
    }

    @Test func recordsAndDeliversTheTranscript() async throws {
        let input = FakeInput()
        let dictation = Dictation(input: input)
        let transcriber = FakeTranscriber([.success("  Hello there \n")])
        var delivered: [String] = []
        await record(dictation, input, service: TranscriptionService(transcriber: transcriber)) { delivered.append($0) }
        input.speak()
        await settle()
        dictation.toggle(using: TranscriptionService(transcriber: transcriber)) { _ in }
        await settle()
        #expect(delivered == ["Hello there"])
        #expect(dictation.phase == .idle)
        #expect(!dictation.hasSession)
        let audio = try #require(await transcriber.received.first)
        #expect(audio.contentType == "audio/wav")
        #expect(audio.data.count == 44 + 24_000)
    }

    @Test func silenceDeliversNothing() async {
        let input = FakeInput()
        let dictation = Dictation(input: input)
        let transcriber = FakeTranscriber([.success("never")])
        var delivered: [String] = []
        await record(dictation, input, service: TranscriptionService(transcriber: transcriber)) { delivered.append($0) }
        input.hush()
        await settle()
        dictation.toggle(using: TranscriptionService(transcriber: transcriber)) { _ in }
        await settle()
        #expect(delivered.isEmpty)
        #expect(await transcriber.received.isEmpty)
        #expect(!dictation.hasSession)
    }

    @Test func aFailedTranscriptionCanBeRetried() async {
        let input = FakeInput()
        let dictation = Dictation(input: input)
        let transcriber = FakeTranscriber([.failure(DictationError("offline")), .success("second time")])
        let service = TranscriptionService(transcriber: transcriber)
        var delivered: [String] = []
        await record(dictation, input, service: service) { delivered.append($0) }
        input.speak()
        await settle()
        dictation.toggle(using: service) { _ in }
        await settle()
        #expect(dictation.error == "offline")
        #expect(dictation.canRetry)
        dictation.toggle(using: service) { delivered.append($0) }
        await settle()
        #expect(delivered == ["second time"])
        #expect(!dictation.canRetry)
        #expect(dictation.error == nil)
    }

    @Test func liveServiceStreamsAndDeliversItsTranscript() async {
        let input = FakeInput()
        let dictation = Dictation(input: input)
        let session = FakeLiveSession()
        let transcriber = FakeTranscriber([])
        let service = TranscriptionService(transcriber: transcriber, live: FakeLiveTranscriber(session: session))
        var delivered: [String] = []
        var live: [String] = []
        dictation.toggle(using: service, onLiveText: { live.append($0) }) { delivered.append($0) }
        await settle()
        #expect(input.sampleRate == 16_000)
        input.speak()
        await settle()
        #expect(dictation.liveTranscript == "hello")
        #expect(live == ["hello"])
        #expect(session.bytes == 16_000)
        dictation.toggle(using: service) { _ in }
        await settle()
        #expect(delivered == ["hello world"])
        #expect(dictation.liveTranscript.isEmpty)
        #expect(await transcriber.received.isEmpty)
    }

    @Test func aFailedLiveSessionFallsBackToTheWholeRecording() async {
        let input = FakeInput()
        let dictation = Dictation(input: input)
        let session = FakeLiveSession()
        session.fails = true
        let transcriber = FakeTranscriber([.success("from the file")])
        let service = TranscriptionService(transcriber: transcriber, live: FakeLiveTranscriber(session: session))
        var delivered: [String] = []
        await record(dictation, input, service: service) { delivered.append($0) }
        input.speak()
        await settle()
        dictation.toggle(using: service) { _ in }
        await settle()
        #expect(delivered == ["from the file"])
        #expect(await transcriber.received.count == 1)
    }

    @Test func inputEndingOnItsOwnFinishesTheRecording() async {
        let input = FakeInput()
        let dictation = Dictation(input: input)
        let transcriber = FakeTranscriber([.success("cut short")])
        var delivered: [String] = []
        await record(dictation, input, service: TranscriptionService(transcriber: transcriber)) { delivered.append($0) }
        input.speak()
        input.end()
        await settle()
        #expect(delivered == ["cut short"])
    }

    @Test func startingAnotherDictationFinishesTheFirst() async {
        let firstInput = FakeInput(), secondInput = FakeInput()
        let first = Dictation(input: firstInput), second = Dictation(input: secondInput)
        let transcriber = FakeTranscriber([.success("first")])
        let service = TranscriptionService(transcriber: transcriber)
        var delivered: [String] = []
        await record(first, firstInput, service: service) { delivered.append($0) }
        firstInput.speak()
        await settle()
        await record(second, secondInput, service: service) { delivered.append($0) }
        await settle()
        #expect(delivered == ["first"])
        #expect(DictationMicrophone.shared.owner === second)
        #expect(DictationMicrophone.shared.isRecording(second))
        second.cancel()
        #expect(DictationMicrophone.shared.owner == nil)
    }

    @Test func finishWaitsForTheTranscriptAndCancelInvalidatesIt() async {
        let input = FakeInput()
        let dictation = Dictation(input: input)
        let transcriber = FakeTranscriber([.success("sent")])
        var delivered: [String] = []
        await record(dictation, input, service: TranscriptionService(transcriber: transcriber)) { delivered.append($0) }
        input.speak()
        await settle()
        #expect(await dictation.finish(session: dictation.sessionID))
        #expect(delivered == ["sent"])

        await record(dictation, input, service: TranscriptionService(transcriber: transcriber)) { delivered.append($0) }
        let session = dictation.sessionID
        dictation.cancel()
        #expect(await dictation.finish(session: session) == false)
    }
}
