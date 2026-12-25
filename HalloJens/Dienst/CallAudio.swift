import AVFoundation

/// Was gerade zu hören ist. Wird bei jedem Bild der Animation gelesen, deshalb ohne Beobachtung.
final class SoundLevels: @unchecked Sendable {
    private let lock = NSLock()
    private var micValue: Float = 0
    private var voiceValue: Float = 0

    var mic: Float {
        get { lock.lock(); defer { lock.unlock() }; return micValue }
        set { lock.lock(); micValue = newValue; lock.unlock() }
    }
    var voice: Float {
        get { lock.lock(); defer { lock.unlock() }; return voiceValue }
        set { lock.lock(); voiceValue = newValue; lock.unlock() }
    }
}

enum AudioRoute: Equatable {
    case speaker
    case earpiece
    case external(name: String, bluetooth: Bool)

    var label: String {
        switch self {
        case .speaker: return "Lautsprecher"
        case .earpiece: return "Am Ohr"
        case .external(let name, let bluetooth): return bluetooth ? name : "Kopfhörer"
        }
    }

    var symbol: String {
        switch self {
        case .speaker: return "speaker.wave.3.fill"
        case .earpiece: return "ear.fill"
        case .external: return "headphones"
        }
    }
}

/// Ton-Schnittstelle des Gesprächs. In den automatischen Tests ersetzt sie ein nachgestelltes Telefon.
/// Alle Rückrufe kommen auf dem Hauptprogramm an.
protocol CallAudio: AnyObject {
    var levels: SoundLevels { get }
    var onMic: ((Data) -> Void)? { get set }
    var onSpeaking: ((Bool) -> Void)? { get set }
    var onRoute: ((AudioRoute) -> Void)? { get set }
    var onInterruption: ((Bool) -> Void)? { get set }
    /// Das Mikrofon bleibt auch nach mehreren Neustarts tot.
    var onFailure: (() -> Void)? { get set }

    func start() async throws
    func stop()
    func play(_ pcm: Data)
    func finishUtterance()
    func flush()
    func userTalksOver()
    func setMuted(_ muted: Bool)
    func toggleSpeaker()
}

enum AudioFailure: Error {
    case noInput
}

/// Mikrofon und Lautsprecher des iPhones mit Apples Echounterdrückung für Telefonate.
final class PhoneAudio: NSObject, CallAudio, @unchecked Sendable {
    let levels = SoundLevels()
    var onMic: ((Data) -> Void)?
    var onSpeaking: ((Bool) -> Void)?
    var onRoute: ((AudioRoute) -> Void)?
    var onInterruption: ((Bool) -> Void)?
    var onFailure: (() -> Void)?

    /// Alles außer dem Mikrofon-Rückruf läuft auf dieser Warteschlange.
    private let queue = DispatchQueue(label: "HalloJens.Ton", qos: .userInteractive)
    private let session = AVAudioSession.sharedInstance()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(PlaybackBuffer.sampleRate), channels: 1)!
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var timer: DispatchSourceTimer?
    private var buffer = PlaybackBuffer()
    private var scheduled = 0
    private var generation = 0
    private var waitingSince: TimeInterval?
    private var speaking = false
    private var quietTicks = 0
    private var running = false
    private var interrupted = false
    private var speakerOn = true
    private var rebuild: DispatchWorkItem?

    private var micRestarts = 0
    /// Nach so vielen Sekunden ohne Mikrofonsignal wird der Ton neu gestartet.
    private static let micPatience: TimeInterval = 3

    private let muteLock = NSLock()
    private var mutedValue = false
    private var lastMicValue: TimeInterval = 0
    private var lastMic: TimeInterval {
        get { muteLock.lock(); defer { muteLock.unlock() }; return lastMicValue }
        set { muteLock.lock(); lastMicValue = newValue; muteLock.unlock() }
    }
    private var muted: Bool {
        get { muteLock.lock(); defer { muteLock.unlock() }; return mutedValue }
        set { muteLock.lock(); mutedValue = newValue; muteLock.unlock() }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Starten und Beenden

    func start() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.startOnQueue()
                    done.resume()
                } catch {
                    self.stopOnQueue()
                    done.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async { self.stopOnQueue() }
    }

    private func startOnQueue() throws {
        guard !running else { return }
        running = true
        interrupted = false
        micRestarts = 0
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
        try? session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: session)
        center.addObserver(self, selector: #selector(interruptionChanged), name: AVAudioSession.interruptionNotification, object: session)
        center.addObserver(self, selector: #selector(mediaReset), name: AVAudioSession.mediaServicesWereResetNotification, object: session)
        // Verbundene Kopfhörer oder Hörgeräte gehen vor, sonst laut über den Lautsprecher.
        if case .external = currentRoute() { speakerOn = false } else { speakerOn = true }
        applyRoute()
        try buildEngine()
        startTimer()
    }

    private func stopOnQueue() {
        guard running else { return }
        running = false
        NotificationCenter.default.removeObserver(self)
        rebuild?.cancel()
        timer?.cancel()
        timer = nil
        tearDownEngine()
        buffer.flush()
        levels.mic = 0
        levels.voice = 0
        setSpeaking(false)
        // Gibt das Mikrofon frei. Der orange Punkt am oberen Bildschirmrand verschwindet.
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func buildEngine() throws {
        tearDownEngine()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        input.isVoiceProcessingAGCEnabled = true
        input.voiceProcessingOtherAudioDuckingConfiguration =
            AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)

        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)

        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { throw AudioFailure.noInput }
        let converter = MicConverter()
        input.installTap(onBus: 0, bufferSize: 1_024, format: inputFormat) { [weak self] buffer, _ in
            self?.handleMic(buffer, converter)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(engineChanged),
                                               name: .AVAudioEngineConfigurationChange, object: engine)
        engine.prepare()
        try engine.start()
        player.play()
        lastMic = now
        self.engine = engine
        self.player = player
    }

    private func tearDownEngine() {
        generation += 1
        scheduled = 0
        guard let engine else { return }
        NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange, object: engine)
        engine.inputNode.removeTap(onBus: 0)
        player?.stop()
        engine.stop()
        self.engine = nil
        player = nil
    }

    // MARK: Mikrofon

    private func handleMic(_ buffer: AVAudioPCMBuffer, _ converter: MicConverter) {
        let isMuted = muted
        lastMic = now
        if let channel = buffer.floatChannelData?[0], buffer.stride == 1 {
            let level = AudioMath.level(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            levels.mic = isMuted ? 0 : level
        }
        for chunk in converter.convert(buffer) {
            // Stumm heißt: Es geht nur noch Stille hinaus, kein Ton verlässt das iPhone.
            let data = isMuted ? MicConverter.silence : chunk
            DispatchQueue.main.async { self.onMic?(data) }
        }
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        if muted { levels.mic = 0 }
    }

    // MARK: Wiedergabe

    func play(_ pcm: Data) {
        queue.async {
            guard self.running else { return }
            self.buffer.append(pcm, now: self.now)
        }
    }

    func finishUtterance() {
        queue.async { self.buffer.finishUtterance(now: self.now) }
    }

    func flush() {
        queue.async {
            self.buffer.flush()
            self.generation += 1
            self.scheduled = 0
            self.waitingSince = nil
            self.player?.stop()
            if self.engine?.isRunning == true { self.player?.play() }
            self.levels.voice = 0
            self.setSpeaking(false)
        }
    }

    func userTalksOver() {
        queue.async { self.buffer.userTalksOver(now: self.now) }
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    /// Hält immer etwa 120 ms Vorsprung im Abspieler, der Rest bleibt verwerfbar im eigenen Puffer.
    private func tick() {
        guard let player, let engine, engine.isRunning, !interrupted else { return }
        if now - lastMic > Self.micPatience {
            lastMic = now
            micRestarts += 1
            guard micRestarts <= 3 else {
                DispatchQueue.main.async { self.onFailure?() }
                return
            }
            return scheduleRebuild(attempt: 1)
        }
        if scheduled == 0, !buffer.isEmpty, buffer.count < 5 {
            // Kurz sammeln, damit der Satzanfang nicht stottert.
            if waitingSince == nil { waitingSince = now }
            if now - (waitingSince ?? now) < 0.12 { return }
        }
        waitingSince = nil
        while scheduled < 6, let samples = buffer.next(now: now) { schedule(samples, on: player) }

        if scheduled == 0 { levels.voice = 0 }
        quietTicks += 1
        if quietTicks > 40 { setSpeaking(false) }
    }

    private func schedule(_ samples: [Int16], on player: AVAudioPlayerNode) {
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = pcm.floatChannelData?[0] else { return }
        for i in 0..<samples.count { channel[i] = Float(samples[i]) / 32768 }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        let level = AudioMath.level(samples)
        let current = generation
        scheduled += 1
        player.scheduleBuffer(pcm, completionCallbackType: .dataConsumed) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard current == self.generation else { return }
                self.scheduled -= 1
                self.levels.voice = level
                if level > 0.05 {
                    self.quietTicks = 0
                    self.setSpeaking(true)
                }
            }
        }
    }

    private func setSpeaking(_ value: Bool) {
        guard value != speaking else { return }
        speaking = value
        DispatchQueue.main.async { self.onSpeaking?(value) }
    }

    // MARK: Lautsprecher, Bluetooth, Unterbrechungen

    func toggleSpeaker() {
        queue.async {
            self.speakerOn = self.currentRoute() != .speaker
            self.applyRoute()
        }
    }

    private func currentRoute() -> AudioRoute {
        guard let output = session.currentRoute.outputs.first else { return .speaker }
        switch output.portType {
        case .builtInSpeaker: return .speaker
        case .builtInReceiver: return .earpiece
        case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .carAudio:
            return .external(name: output.portName, bluetooth: true)
        default: return .external(name: output.portName, bluetooth: false)
        }
    }

    private func applyRoute() {
        try? session.overrideOutputAudioPort(speakerOn ? .speaker : .none)
        reportRoute()
    }

    private func reportRoute() {
        let route = currentRoute()
        DispatchQueue.main.async { self.onRoute?(route) }
    }

    @objc private func routeChanged(_ note: Notification) {
        let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
        let reason = AVAudioSession.RouteChangeReason(rawValue: raw) ?? .unknown
        queue.async {
            guard self.running else { return }
            switch reason {
            case .newDeviceAvailable:
                // Hörgerät, Kopfhörer oder Auto verbunden: dorthin wechseln.
                self.speakerOn = false
                self.applyRoute()
            case .oldDeviceUnavailable:
                self.speakerOn = true
                self.applyRoute()
            default:
                self.reportRoute()
            }
        }
    }

    @objc private func engineChanged(_ note: Notification) {
        queue.async { self.scheduleRebuild() }
    }

    /// iOS hält den Ton bei Gerätewechseln an. Kurz warten, dann mit neuer Einstellung weiter.
    private func scheduleRebuild(attempt: Int = 0) {
        rebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running, !self.interrupted else { return }
            // Läuft der Ton noch, war die Meldung harmlos. Sonst würde er endlos neu gestartet.
            if attempt == 0, self.engine?.isRunning == true { return }
            do {
                try self.buildEngine()
                self.reportRoute()
            } catch {
                self.tearDownEngine()
                if attempt < 5 { self.scheduleRebuild(attempt: attempt + 1) }
            }
        }
        rebuild = work
        queue.asyncAfter(deadline: .now() + (attempt == 0 ? 0.25 : 0.8), execute: work)
    }

    @objc private func interruptionChanged(_ note: Notification) {
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
        let began = AVAudioSession.InterruptionType(rawValue: raw) == .began
        queue.async {
            guard self.running else { return }
            self.interrupted = began
            if began {
                self.levels.mic = 0
                self.levels.voice = 0
                self.tearDownEngine()
            } else {
                try? self.session.setActive(true)
                self.applyRoute()
                self.scheduleRebuild()
            }
            DispatchQueue.main.async { self.onInterruption?(began) }
        }
    }

    @objc private func mediaReset(_ note: Notification) {
        queue.async {
            guard self.running else { return }
            self.engine = nil
            self.player = nil
            try? self.session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            try? self.session.setActive(true)
            self.applyRoute()
            self.scheduleRebuild()
        }
    }
}
