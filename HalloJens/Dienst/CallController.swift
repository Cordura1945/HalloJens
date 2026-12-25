import AVFoundation
import Observation
import UIKit

/// Steuert ein Telefonat von „Wählen“ bis „Auflegen“.
@MainActor
@Observable
final class CallController {
    enum Phase: Equatable {
        case idle
        case connecting
        case active
        case reconnecting
        case ended(EndReason)
    }

    enum EndReason: Equatable {
        case userHungUp
        case aiHungUp
        case silence
        case tooLong
        case problem(LiveProblem)
    }

    struct Setup {
        var key: String
        var preference: ModelPreference
        var voice: String
        var canRemember: Bool
        /// Baut die Anweisung. Der Parameter enthält die letzten Zeilen eines abgerissenen Gesprächs.
        var instruction: ([String]) -> String
        var userName: String
    }

    private(set) var phase: Phase = .idle
    /// Die KI ist gerade zu hören. Der Freiton beim Wählen zählt nicht.
    var isSpeaking: Bool { hearsOutput && startedAt != nil }
    private var hearsOutput = false
    private(set) var isMuted = false
    private(set) var isOnHold = false
    private(set) var asksIfStillThere = false
    private(set) var route: AudioRoute = .speaker
    private(set) var startedAt: Date?
    private(set) var model: LiveModel?
    private(set) var caption = ""
    private(set) var hasHeardAI = false

    var levels: SoundLevels { audio.levels }
    var transcript: [TranscriptLine] { builder.lines }

    // Anbindung an den Rest der App
    @ObservationIgnored var quota: () -> QuotaBook = { QuotaBook() }
    @ObservationIgnored var onCallCounted: (LiveModel) -> Void = { _ in }
    @ObservationIgnored var onLimitReached: (LiveModel) -> Void = { _ in }
    @ObservationIgnored var onRemember: (String) -> Bool = { _ in false }
    @ObservationIgnored var onFinished: (Date, Int, [TranscriptLine]) -> Void = { _, _, _ in }

    /// Grenzen, die ein vergessenes Gespräch von selbst beenden.
    struct Limits {
        var askAfterSilence: TimeInterval = 120
        var hangUpAfterSilence: TimeInterval = 180
        var longestCall: TimeInterval = 60 * 60
        var connectTimeout: TimeInterval = 12
        var reconnectDelays: [TimeInterval] = [0.3, 1, 2, 4, 8]
    }

    @ObservationIgnored private let audio: CallAudio
    @ObservationIgnored private let endpoint: URL
    @ObservationIgnored private let limits: Limits
    @ObservationIgnored private var socket: LiveSocket?
    @ObservationIgnored private var setup: Setup?
    @ObservationIgnored private var builder = TranscriptBuilder()
    @ObservationIgnored private var interactionID: String?
    @ObservationIgnored private var tried: Set<LiveModel> = []
    @ObservationIgnored private var useVoice = true
    @ObservationIgnored private var recent: [String] = []
    @ObservationIgnored private var lastProblem: LiveProblem?
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var lastSent = Date.distantPast
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private var hangUpRequested: Date?
    @ObservationIgnored private var lastSpoke = Date.distantPast
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var connectTimer: Task<Void, Never>?
    private var log: Diagnostics { Diagnostics.shared }

    init(audio: CallAudio, endpoint: URL = LiveSocket.endpoint, limits: Limits = Limits()) {
        self.audio = audio
        self.endpoint = endpoint
        self.limits = limits
        audio.onMic = { [weak self] data in MainActor.assumeIsolated { self?.sendMic(data) } }
        audio.onSpeaking = { [weak self] value in MainActor.assumeIsolated { self?.speakingChanged(value) } }
        audio.onRoute = { [weak self] value in MainActor.assumeIsolated { self?.route = value } }
        audio.onFailure = { [weak self] in
            MainActor.assumeIsolated {
                self?.log.log("Mikrofon liefert nichts")
                self?.end(.problem(.audio))
            }
        }
        audio.onInterruption = { [weak self] value in MainActor.assumeIsolated { self?.holdChanged(value) } }
    }

    var isRunning: Bool {
        switch phase {
        case .connecting, .active, .reconnecting: return true
        case .idle, .ended: return false
        }
    }

    // MARK: Bedienung

    func start(_ setup: Setup, continuing previous: [TranscriptLine] = []) {
        guard !isRunning else { return }
        self.setup = setup
        phase = .connecting
        hearsOutput = false
        isMuted = false
        isOnHold = false
        asksIfStillThere = false
        startedAt = nil
        caption = ""
        hasHeardAI = false
        builder = TranscriptBuilder()
        interactionID = nil
        tried = []
        useVoice = true
        recent = previous.suffix(8).map { line in
            (line.speaker == .user ? setup.userName : "Du") + ": " + line.text
        }
        lastProblem = nil
        reconnectAttempt = 0
        hangUpRequested = nil
        lastActivity = Date()
        UIApplication.shared.isIdleTimerDisabled = true

        Task {
            guard await allowMicrophone() else { return end(.problem(.microphoneDenied)) }
            guard phase == .connecting else { return }
            guard nextModel() != nil else { return end(.problem(.dayLimit)) }
            audio.setMuted(false)
            do {
                try await audio.start()
            } catch {
                log.log("Ton-Fehler: \(error.localizedDescription)")
                return end(.problem(.audio))
            }
            // Inzwischen aufgelegt? Dann Mikrofon sofort wieder freigeben.
            guard phase == .connecting else { return audio.stop() }
            audio.play(AudioMath.tone(frequency: 425, seconds: 0.45, gain: 0.07))
            startHeartbeat()
            dial()
        }
    }

    func hangUp() { end(.userHungUp) }

    func dismissEnd() {
        if case .ended = phase { phase = .idle }
    }

    func toggleMute() {
        isMuted.toggle()
        audio.setMuted(isMuted)
        lastActivity = Date()
        asksIfStillThere = false
    }

    func toggleSpeaker() { audio.toggleSpeaker() }

    private func allowMicrophone() async -> Bool {
        #if DEBUG
        if audio is FakeAudio { return true }
        #endif
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    // MARK: Verbinden

    private func nextModel() -> LiveModel? {
        guard let setup else { return nil }
        return quota().pick(setup.preference, excluding: tried, now: Date())
    }

    private func dial() {
        guard let setup, let model = nextModel() else { return end(.problem(lastProblem ?? .dayLimit)) }
        self.model = model
        interactionID = nil
        let config = LiveConfig(model: model, voice: useVoice ? setup.voice : nil,
                                instruction: setup.instruction(recent), canRemember: setup.canRemember)
        log.log("Wähle \(model.rawValue), Stimme \(config.voice ?? "Standard")")
        openSocket { [weak self] in
            guard let self else { return }
            self.onCallCounted(model)
            self.socket?.send(ClientMessage.create(config))
        }
    }

    private func openSocket(_ onOpen: @escaping () -> Void) {
        socket?.close()
        guard let setup else { return }
        let socket = LiveSocket(url: endpoint, key: setup.key)
        self.socket = socket
        socket.onOpen = { [weak self] in
            self?.log.log("Verbindung steht")
            onOpen()
        }
        socket.onMessage = { [weak self] message in self?.handle(message) }
        socket.onEnd = { [weak self] end in self?.socketEnded(end) }
        socket.open()

        connectTimer?.cancel()
        connectTimer = Task { [weak self, limits] in
            try? await Task.sleep(for: .seconds(limits.connectTimeout))
            guard let self, !Task.isCancelled else { return }
            if self.phase == .connecting || self.phase == .reconnecting {
                self.log.log("Zeitüberschreitung beim Verbinden")
                self.socket?.close()
                self.socketEnded(.failed(httpStatus: nil, message: "Zeitüberschreitung"))
            }
        }
    }

    private func handle(_ message: ServerMessage) {
        guard isRunning else { return }
        switch message {
        case .created(let id):
            log.log("Gespräch angelegt")
            interactionID = id
            // Ein noch laufender Freiton soll nicht als Stimme der KI erscheinen.
            audio.flush()
            becomeActive()
            if model?.acceptsText == true, let setup {
                socket?.send(ClientMessage.text(Persona.greetingCue(userName: setup.userName)))
            }
        case .connected:
            log.log("Wieder verbunden")
            becomeActive()
        case .audio(let pcm):
            audio.play(pcm)
        case .audioEnded:
            audio.finishUtterance()
        case .transcriptStart(let id, let speaker):
            builder.start(id, speaker)
        case .transcriptDelta(let id, let text, let interim):
            builder.delta(id, text, interim: interim)
            transcriptChanged(id)
        case .transcriptEnd(let id):
            builder.end(id)
        case .interrupted:
            log.log("Unterbrochen")
            audio.flush()
        case .toolCall(let id, let name, let arguments):
            runTool(id: id, name: name, arguments: arguments)
        case .reconnect:
            log.log("Google bittet um neue Verbindung")
            socket?.send(ClientMessage.detach)
            beginReconnect()
        case .finished:
            log.log("Google hat das Gespräch beendet")
            end(hangUpRequested == nil ? .problem(lastProblem ?? .connectionLost) : .aiHungUp)
        case .failure(let code, let message):
            let problem = LiveProblem.classify(code: code, message: message)
            log.log("Fehler \(code): \(message.prefix(300))")
            lastProblem = problem
            if phase == .connecting { connectFailed(problem) } else { runningCallFailed(problem) }
        case .status(let status):
            if status == "failed" || status == "budget_exceeded" {
                log.log("Status \(status)")
                end(.problem(lastProblem ?? (status == "budget_exceeded" ? .dayLimit : .connectionLost)))
            }
        case .ignored:
            break
        }
    }

    private func becomeActive() {
        connectTimer?.cancel()
        reconnectAttempt = 0
        lastProblem = nil
        lastActivity = Date()
        if startedAt == nil {
            startedAt = Date()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: "Verbunden")
        }
        phase = .active
    }

    private func socketEnded(_ end: SocketEnd) {
        guard isRunning else { return }
        var problem: LiveProblem?
        switch end {
        case .closed(let code, let reason):
            log.log("Verbindung geschlossen (\(code)) \(reason.prefix(300))")
            if !reason.isEmpty || code == 1011 || code == 1008 {
                problem = LiveProblem.classify(code: code == 1011 && reason.isEmpty ? "unavailable" : "\(code)", message: reason)
            }
        case .failed(let status, let message):
            log.log("Verbindung gestört\(status.map { " (HTTP \($0))" } ?? ""): \(message.prefix(300))")
            if let status, status >= 400 {
                problem = LiveProblem.classify(code: "\(status)", message: status == 400 ? "api key not valid" : "", httpStatus: status)
            }
        }
        problem = lastProblem ?? problem
        switch phase {
        case .connecting:
            connectFailed(problem ?? .offline)
        case .active, .reconnecting:
            if let problem, Self.isFinal(problem) {
                runningCallFailed(problem)
            } else {
                beginReconnect()
            }
        case .idle, .ended:
            break
        }
    }

    /// Bei diesen Fehlern hilft kein neuer Versuch. Besonders: Limit erreicht heißt aufhören.
    private static func isFinal(_ problem: LiveProblem) -> Bool {
        switch problem {
        case .dayLimit, .notFree, .invalidKey, .modelMissing, .badVoice: return true
        default: return false
        }
    }

    private func connectFailed(_ problem: LiveProblem) {
        guard phase == .connecting, let model else { return }
        socket?.close()
        connectTimer?.cancel()
        if problem == .badVoice, useVoice {
            log.log("Stimme nicht verfügbar, nehme die Standardstimme")
            useVoice = false
            lastProblem = nil
            return dial()
        }
        if problem == .dayLimit { onLimitReached(model) }
        tried.insert(model)
        if problem.suggestsOtherModel, nextModel() != nil {
            log.log("Weiche auf das andere kostenlose Modell aus")
            lastProblem = nil
            return dial()
        }
        end(.problem(problem))
    }

    private func runningCallFailed(_ problem: LiveProblem) {
        guard Self.isFinal(problem) else { return }
        if problem == .dayLimit, let model { onLimitReached(model) }
        end(.problem(problem))
    }

    private func beginReconnect() {
        guard interactionID != nil, isRunning else { return end(.problem(.connectionLost)) }
        connectTimer?.cancel()
        socket?.close()
        socket = nil
        phase = .reconnecting
        guard reconnectAttempt < limits.reconnectDelays.count else {
            return end(.problem(lastProblem ?? .connectionLost))
        }
        let delay = limits.reconnectDelays[reconnectAttempt]
        reconnectAttempt += 1
        log.log("Neuer Verbindungsversuch \(reconnectAttempt)")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.phase == .reconnecting, self.socket == nil, let id = self.interactionID else { return }
            // Dasselbe Gespräch wird fortgesetzt, es zählt nicht als neuer Anruf.
            self.openSocket { [weak self] in self?.socket?.send(ClientMessage.connect(id: id)) }
        }
    }

    // MARK: Während des Gesprächs

    private func sendMic(_ pcm: Data) {
        guard phase == .active else { return }
        lastSent = Date()
        socket?.send(ClientMessage.audio(pcm))
    }

    private func speakingChanged(_ value: Bool) {
        hearsOutput = value
        lastSpoke = Date()
        if isSpeaking { noteActivity() }
    }

    private func holdChanged(_ value: Bool) {
        isOnHold = value
        log.log(value ? "Ton unterbrochen (z. B. Telefonanruf)" : "Ton wieder da")
        lastActivity = Date()
    }

    private func noteActivity() {
        lastActivity = Date()
        if asksIfStillThere { asksIfStillThere = false }
    }

    private func transcriptChanged(_ id: String) {
        noteActivity()
        switch builder.speaker(of: id) {
        case .model:
            hasHeardAI = true
            let text = Caption.tail(builder.latestModelText)
            if text != caption { caption = text }
        case .user:
            // Ein kurzes „mhm“ ist keine Unterbrechung, zwei Wörter schon.
            if model?.reportsInterruption == false, builder.wordCount(of: id) >= 2 { audio.userTalksOver() }
        case nil:
            break
        }
    }

    private func runTool(id: String, name: String, arguments: [String: String]) {
        log.log("Werkzeug \(name)")
        switch name {
        case ToolName.remember:
            let ok = setup?.canRemember == true && onRemember(arguments["text"] ?? "")
            socket?.send(ClientMessage.toolResult(callID: id, name: name, ok: ok,
                                                  message: ok ? "Gespeichert." : "Konnte nicht gespeichert werden."))
        case ToolName.hangUp:
            hangUpRequested = Date()
            lastSpoke = Date()
            socket?.send(ClientMessage.toolResult(callID: id, name: name, ok: true, message: "Das Gespräch endet gleich."))
        default:
            socket?.send(ClientMessage.toolResult(callID: id, name: name, ok: false, message: "Unbekannt."))
        }
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                self.beat(Date())
            }
        }
    }

    private func beat(_ now: Date) {
        guard isRunning else { return }
        // Google braucht einen lückenlosen Strom. Liefert das Mikrofon nichts, senden wir Stille.
        if phase == .active, now.timeIntervalSince(lastSent) > 0.25 {
            lastSent = now
            socket?.send(ClientMessage.audio(MicConverter.silence))
        }
        if let hangUpRequested {
            let finishedTalking = !isSpeaking && now.timeIntervalSince(lastSpoke) > 1.5
            if finishedTalking || now.timeIntervalSince(hangUpRequested) > 12 { return end(.aiHungUp) }
        }
        if let startedAt, now.timeIntervalSince(startedAt) > limits.longestCall { return end(.tooLong) }
        let quiet = now.timeIntervalSince(lastActivity)
        if phase == .active, quiet > limits.hangUpAfterSilence { return end(.silence) }
        if phase == .active, quiet > limits.askAfterSilence, !asksIfStillThere { asksIfStillThere = true }
    }

    // MARK: Ende

    private func end(_ reason: EndReason) {
        guard isRunning else { return }
        log.log("Ende: \(reason)")
        phase = .ended(reason)
        audio.stop()
        heartbeat?.cancel()
        connectTimer?.cancel()
        hearsOutput = false
        asksIfStillThere = false
        UIApplication.shared.isIdleTimerDisabled = false

        if let socket {
            // Sauber abmelden, damit Google die Sitzung sofort schließt.
            socket.onMessage = nil
            socket.onEnd = nil
            socket.send(ClientMessage.complete)
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                socket.close()
            }
        }
        socket = nil

        if case .problem = reason {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        } else {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        if let startedAt {
            onFinished(startedAt, Int(Date().timeIntervalSince(startedAt).rounded()), builder.lines)
        }
    }
}
