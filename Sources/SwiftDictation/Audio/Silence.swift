import AVFoundation
import Accelerate

/// Finds whether a recording holds any sound at all, checking small windows so
/// pauses don't dilute a quiet word.
enum Silence {
    /// -60 dBFS.
    static let threshold: Float = 0.001
    static let window = 1024

    static func isSilent(file url: URL) throws -> Bool {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(window)),
              let samples = buffer.floatChannelData?[0] else { return false }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            let window = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
            if vDSP.rootMeanSquare(window) > threshold { return false }
        }
        return true
    }

    /// Whether mono little-endian PCM16 has any window above the threshold.
    static func hasSound(pcm: Data) -> Bool {
        pcm.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            var start = 0
            while start < samples.count {
                let end = min(start + window, samples.count)
                let floats = vDSP.integerToFloatingPoint(UnsafeBufferPointer(rebasing: samples[start..<end]), floatingPointType: Float.self)
                if vDSP.rootMeanSquare(floats) / Float(Int16.max) > threshold { return true }
                start = end
            }
            return false
        }
    }
}
