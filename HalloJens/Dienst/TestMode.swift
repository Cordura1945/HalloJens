#if DEBUG
import Foundation

/// Nur in der Testfassung enthalten, nicht in der IPA: verbindet mit einem nachgestellten Google-Server
/// auf dem Testrechner und ersetzt Mikrofon und Lautsprecher.
enum TestMode {
    static var server: URL? {
        UserDefaults.standard.string(forKey: "HJTestServer").flatMap(URL.init(string:))
    }
    static var isActive: Bool { server != nil }
    static var shouldReset: Bool { ProcessInfo.processInfo.arguments.contains("-HJReset") }
    static var isDark: Bool { ProcessInfo.processInfo.arguments.contains("-HJDark") }
    static var isPrepared: Bool { ProcessInfo.processInfo.arguments.contains("-HJPrepared") }
}

/// Spielt in Echtzeit ab und liefert dauerhaft ein künstliches Mikrofonsignal.
final class FakeAudio: CallAudio, @unchecked Sendable {
    let levels = SoundLevels()
    var onMic: ((Data) -> Void)?
    var onSpeaking: ((Bool) -> Void)?
    var onRoute: ((AudioRoute) -> Void)?
    var onInterruption: ((Bool) -> Void)?
    var onFailure: (() -> Void)?

    private var buffer = PlaybackBuffer()
    private var timer: Timer?
    private var ticks = 0
    private var muted = false
    private var speaker = true
    private var speaking = false
    private(set) var playedLoudFrames = 0
    private(set) var isRunning = false
    private(set) var flushes = 0

    var queuedSeconds: Double { buffer.seconds }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func start() async throws {
        await MainActor.run {
            isRunning = true
            let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            onRoute?(.speaker)
        }
    }

    func stop() {
        isRunning = false
        timer?.invalidate()
        timer = nil
        buffer.flush()
        levels.mic = 0
        levels.voice = 0
    }

    private func tick() {
        ticks += 1
        let frame = buffer.next(now: now)
        let level = frame.map { AudioMath.level($0) } ?? 0
        levels.voice = level
        if level > 0.05 { playedLoudFrames += 1 }
        if (level > 0.05) != speaking {
            speaking.toggle()
            onSpeaking?(speaking)
        }
        levels.mic = muted || speaking ? 0 : 0.25 + 0.25 * Float(abs(sin(Double(ticks) * 0.07)))
        if ticks % 5 == 0 {
            onMic?(muted ? MicConverter.silence : Data(repeating: 1, count: MicConverter.chunkBytes))
        }
    }

    func play(_ pcm: Data) { buffer.append(pcm, now: now) }
    func finishUtterance() { buffer.finishUtterance(now: now) }
    func flush() {
        flushes += 1
        buffer.flush()
    }
    func userTalksOver() { buffer.userTalksOver(now: now) }
    func setMuted(_ muted: Bool) { self.muted = muted }
    func toggleSpeaker() {
        speaker.toggle()
        onRoute?(speaker ? .speaker : .earpiece)
    }
}
#endif
