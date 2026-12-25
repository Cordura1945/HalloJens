import Foundation

/// Wartende Sprachausgabe (24 kHz, 16 Bit, mono), zerlegt in Häppchen von 20 ms.
///
/// Google liefert schneller als Echtzeit, bis zu etwa drei Sekunden voraus. Ohne Gegenmaßnahme
/// würde die KI nach einer Unterbrechung noch sekundenlang weiterreden. Deshalb gilt:
/// - Bei einer gemeldeten Unterbrechung wird sofort geleert (`flush`).
/// - Duplex meldet nichts. Redet der Mensch dazwischen und kommt danach keine neue Sprache mehr,
///   hat die KI das Wort abgegeben. Dann wird der alte Rest kurz ausgeblendet und verworfen.
/// - Lange Stille im Vorrat wird übersprungen, damit sich keine Verzögerung ansammelt.
struct PlaybackBuffer {
    static let sampleRate = 24_000
    static let frameSize = 480
    static let frameDuration = Double(frameSize) / Double(sampleRate)
    /// Rund 250 ms, Googles Empfehlung für die Tiefe des Puffers.
    static let comfortFrames = 12
    static let yieldDelay: TimeInterval = 0.5
    private static let loudPeak: Int16 = 150

    struct Frame {
        var samples: [Int16]
        var loud: Bool
    }

    private struct YieldWatch {
        let since: TimeInterval
        let mark: Int
    }

    private var frames: [Frame] = []
    private var head = 0
    private var partial: [Int16] = []
    private var oddByte: UInt8?
    private var appended = 0
    private var silentRun = 0
    private var watch: YieldWatch?

    var count: Int { frames.count - head }
    var isEmpty: Bool { count == 0 }
    var seconds: Double { Double(count) * Self.frameDuration }
    var hasSpeech: Bool { frames[head...].contains { $0.loud } }

    mutating func append(_ pcm: Data, now: TimeInterval) {
        var bytes = [UInt8]()
        bytes.reserveCapacity(pcm.count + 1)
        if let odd = oddByte { bytes.append(odd) }
        bytes.append(contentsOf: pcm)
        oddByte = bytes.count % 2 == 1 ? bytes.removeLast() : nil
        var i = 0
        while i + 1 < bytes.count {
            partial.append(Int16(bitPattern: UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8))
            i += 2
        }
        var start = 0
        while partial.count - start >= Self.frameSize {
            push(Array(partial[start..<(start + Self.frameSize)]), now: now)
            start += Self.frameSize
        }
        partial.removeFirst(start)
    }

    /// Ende einer Äußerung: letztes angefangenes Häppchen mit Stille auffüllen.
    mutating func finishUtterance(now: TimeInterval) {
        guard !partial.isEmpty else { return }
        let rest = partial + [Int16](repeating: 0, count: Self.frameSize - partial.count)
        partial = []
        push(rest, now: now)
    }

    private mutating func push(_ samples: [Int16], now: TimeInterval) {
        let loud = samples.contains { $0 > Self.loudPeak || $0 < -Self.loudPeak }
        // Die KI redet trotz Zwischenruf bewusst weiter: nichts verwerfen.
        if loud, let current = watch, now - current.since < Self.yieldDelay { watch = nil }
        frames.append(Frame(samples: samples, loud: loud))
        appended += 1
    }

    /// Der Mensch redet erkennbar dazwischen.
    mutating func userTalksOver(now: TimeInterval) {
        guard watch == nil, count > Self.comfortFrames, hasSpeech else { return }
        watch = YieldWatch(since: now, mark: appended)
    }

    mutating func next(now: TimeInterval) -> [Int16]? {
        if let current = watch, now - current.since >= Self.yieldDelay {
            watch = nil
            dropOldSpeech(before: current.mark)
        }
        while count > Self.comfortFrames, silentRun >= Self.comfortFrames, !frames[head].loud { head += 1 }
        guard head < frames.count else {
            compact()
            return nil
        }
        let frame = frames[head]
        head += 1
        silentRun = frame.loud ? 0 : silentRun + 1
        compact()
        return frame.samples
    }

    mutating func flush() {
        frames = []
        head = 0
        partial = []
        oddByte = nil
        silentRun = 0
        watch = nil
    }

    private mutating func dropOldSpeech(before mark: Int) {
        let newer = appended - mark
        let old = count - newer
        let fade = 6
        guard old > fade else { return }
        for step in 0..<fade {
            let from = Float(fade - step) / Float(fade)
            let to = Float(fade - step - 1) / Float(fade)
            for i in 0..<Self.frameSize {
                let gain = from + (to - from) * Float(i) / Float(Self.frameSize)
                frames[head + step].samples[i] = Int16(Float(frames[head + step].samples[i]) * gain)
            }
        }
        frames.removeSubrange((head + fade)..<(head + old))
    }

    private mutating func compact() {
        if head > 256 {
            frames.removeFirst(head)
            head = 0
        }
    }
}
