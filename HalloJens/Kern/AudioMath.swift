import AVFoundation

enum AudioMath {
    /// Lautstärke von 0 bis 1, so gestaucht, dass normale Sprache gut sichtbar ist.
    static func level(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        let decibels = 20 * log10(max((sum / Float(samples.count)).squareRoot(), 0.000_01))
        return min(1, max(0, (decibels + 50) / 40))
    }

    static func level(_ samples: [Int16]) -> Float {
        let floats = samples.map { Float($0) / 32768 }
        return floats.withUnsafeBufferPointer { level($0) }
    }

    /// Ein weicher Freiton, damit sich das Verbinden wie ein Anruf anfühlt.
    static func tone(frequency: Double, seconds: Double, gain: Double = 0.12) -> Data {
        let rate = Double(PlaybackBuffer.sampleRate)
        let count = Int(seconds * rate)
        var data = Data(capacity: count * 2)
        for i in 0..<count {
            let edge = min(1, Double(min(i, count - i)) / (0.03 * rate))
            let value = Int16(sin(2 * .pi * frequency * Double(i) / rate) * gain * edge * 32767)
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }
}

/// Wandelt das Mikrofonsignal (jede Rate, jede Kanalzahl) in 16 kHz, 16 Bit, mono.
final class MicConverter {
    static let chunkBytes = 3_200 // 100 ms
    static let silence = Data(count: chunkBytes)

    private let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?
    private var inputRate: Double = 0
    private var pending = Data()

    /// Liefert fertige 100-ms-Stücke.
    func convert(_ buffer: AVAudioPCMBuffer) -> [Data] {
        let frames = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        guard frames > 0, rate > 0, let channels = buffer.floatChannelData,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)),
              let target = input.floatChannelData else { return [] }
        // Mit Echounterdrückung liefert iOS mehrere Kanäle; der bereinigte ist der erste.
        let stride = buffer.stride
        for i in 0..<frames { target[0][i] = channels[0][i * stride] }
        input.frameLength = AVAudioFrameCount(frames)

        if converter == nil || inputRate != rate {
            converter = AVAudioConverter(from: mono, to: output)
            inputRate = rate
        }
        let capacity = AVAudioFrameCount(Double(frames) * 16_000 / rate) + 64
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
        var delivered = false
        var error: NSError?
        converter.convert(to: result, error: &error) { _, status in
            if delivered {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, let samples = result.int16ChannelData else { return [] }
        pending.append(Data(bytes: samples[0], count: Int(result.frameLength) * 2))

        var chunks: [Data] = []
        while pending.count >= Self.chunkBytes {
            chunks.append(Data(pending.prefix(Self.chunkBytes)))
            pending = Data(pending.dropFirst(Self.chunkBytes))
        }
        return chunks
    }
}
