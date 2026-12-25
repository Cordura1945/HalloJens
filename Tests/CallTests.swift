import XCTest
@testable import HalloJens

/// Führt echte WebSocket-Gespräche mit dem nachgestellten Google-Server (TestServer/server.py).
@MainActor
final class CallTests: XCTestCase {
    private var audio = FakeAudio()
    private var quota = QuotaBook()
    private var remembered: [String] = []
    private var finished: (seconds: Int, lines: [TranscriptLine])?

    private func dial(_ scenario: String, preference: ModelPreference = .automatic, key: String = "test",
                      limits: CallController.Limits? = nil) -> CallController {
        audio = FakeAudio()
        var chosen = limits ?? CallController.Limits()
        if limits == nil { chosen.reconnectDelays = [0.1, 0.2, 0.3] }
        let call = CallController(audio: audio, endpoint: URL(string: "ws://localhost:8765/\(scenario)")!, limits: chosen)
        call.quota = { self.quota }
        call.onCallCounted = { self.quota.recordCall($0, now: Date()) }
        call.onLimitReached = { self.quota.block($0, now: Date()) }
        call.onRemember = { self.remembered.append($0); return true }
        call.onFinished = { _, seconds, lines in self.finished = (seconds, lines) }
        call.start(CallController.Setup(key: key, preference: preference, voice: "Fola", canRemember: true,
                                        instruction: { _ in "Du bist Klara." }, userName: "Jens"))
        return call
    }

    private func expect(_ what: String, within seconds: Double = 30, line: UInt = #line, until condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return }
            let before = Date()
            try? await Task.sleep(for: .milliseconds(20))
            let lag = Date().timeIntervalSince(before)
            if lag > 0.5 { print("HJ-TON App-Hauptprogramm stockte \(lag) s") }
        }
        XCTFail("Nicht eingetreten: \(what)\n\(Diagnostics.shared.text)", line: line)
    }

    private func fetchReport(_ scenario: String) async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://localhost:8766/\(scenario)")!)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["schemaErrors"] as? [String], [], "Abweichung vom offiziellen Google-Schema")
        return report
    }

    func testNormalesGespraech() async throws {
        let call = dial("normal", preference: .live1Only)
        XCTAssertEqual(call.phase, .connecting)
        await expect("verbunden") { call.phase == .active }
        await expect("KI spricht") { call.isSpeaking }
        await expect("Mitlesen") { call.caption.contains("Hallo Jens") }
        await expect("KI hört zu") { !call.isSpeaking }
        await expect("Erinnerung") { self.remembered == ["Jens trinkt morgens gern Kaffee."] }
        await expect("zweite Antwort") { call.caption.contains("Kaffee") }
        call.toggleMute()
        try await Task.sleep(for: .seconds(1))
        call.hangUp()
        XCTAssertEqual(call.phase, .ended(.userHungUp))
        XCTAssertFalse(audio.isRunning, "Mikrofon muss nach dem Auflegen aus sein")
        XCTAssertEqual(finished?.lines.map(\.speaker), [.model, .user, .model])
        try await Task.sleep(for: .seconds(1))

        let report = try await fetchReport("normal")
        XCTAssertEqual(report["key"] as? String, "test")
        XCTAssertEqual(report["completed"] as? Int, 1)
        XCTAssertEqual(report["badSize"] as? Int, 0)
        XCTAssertGreaterThan(report["audio"] as? Int ?? 0, 30)
        XCTAssertGreaterThanOrEqual(report["silent"] as? Int ?? 0, 8, "Stumm sendet nur Stille")
        XCTAssertEqual((report["texts"] as? [String])?.count, 1, "Live 1 soll zuerst grüßen")
        XCTAssertEqual((report["results"] as? [Any])?.count, 1)
        let create = try XCTUnwrap((report["creates"] as? [[String: Any]])?.first)
        XCTAssertEqual(create["model"] as? String, "gemini-live-1")
        XCTAssertEqual(create["store"] as? Bool, false)
        XCTAssertEqual(quota.remaining(.live1Only, now: Date()), 19)
    }

    func testLive1LaesstSichUnterbrechen() async {
        let call = dial("unterbrechen", preference: .live1Only)
        await expect("KI spricht") { call.isSpeaking }
        let before = audio.flushes
        await expect("Rest verworfen", within: 30) { self.audio.flushes > before && !call.isSpeaking }
        XCTAssertLessThan(audio.playedLoudFrames, 150, "Von 4 s Sprache darf nur der Anfang zu hören sein")
        call.hangUp()
    }

    func testDuplexLaesstSichUnterbrechen() async {
        let call = dial("duplexunterbrechen", preference: .duplexOnly)
        await expect("KI spricht") { call.isSpeaking }
        await expect("KI verstummt", within: 30) { !call.isSpeaking }
        XCTAssertLessThan(audio.playedLoudFrames, 160, "Von 4 s Sprache darf nur der Anfang zu hören sein")
        call.hangUp()
    }

    func testDuplexRedetBeiZustimmungWeiter() async {
        let call = dial("weiterreden", preference: .duplexOnly)
        await expect("KI spricht") { call.isSpeaking }
        await expect("KI fertig", within: 6) { !call.isSpeaking }
        XCTAssertGreaterThan(audio.playedLoudFrames, 165, "Alle 3,5 s müssen zu hören sein")
        call.hangUp()
    }

    func testKILegtNachVerabschiedungAuf() async throws {
        let call = dial("tschuess")
        await expect("aufgelegt") { call.phase == .ended(.aiHungUp) }
        XCTAssertGreaterThan(audio.playedLoudFrames, 45, "Der Abschied wird noch ganz ausgesprochen")
        XCTAssertFalse(audio.isRunning)
        try await Task.sleep(for: .seconds(1))
        _ = try await fetchReport("tschuess")
    }

    func testNeuverbindenAufWunschVonGoogle() async throws {
        let call = dial("neuverbinden")
        await expect("getrennt") { call.phase == .reconnecting }
        await expect("wieder da") { call.phase == .active && call.caption.contains("wieder") }
        call.hangUp()
        let report = try await fetchReport("neuverbinden")
        XCTAssertEqual(report["connects"] as? [String], ["int_test"])
        XCTAssertEqual((report["creates"] as? [Any])?.count, 1, "Neu verbinden darf kein zweites Gespräch verbrauchen")
        XCTAssertEqual(quota.remaining(.duplexOnly, now: Date()), 4)
    }

    func testVerbindungsabrissWirdRepariert() async throws {
        let call = dial("abriss")
        await expect("getrennt") { call.phase == .reconnecting }
        await expect("wieder da") { call.phase == .active && call.caption.contains("wieder") }
        call.hangUp()
    }

    func testDauerhafterAbrissEndetVerstaendlich() async {
        let call = dial("tot")
        await expect("Ende", within: 15) { call.phase == .ended(.problem(.connectionLost)) }
        XCTAssertFalse(audio.isRunning)
        XCTAssertNotNil(finished)
    }

    func testDuplexKontingentLeerWechseltZuLive1() async throws {
        let call = dial("duplexvoll")
        await expect("verbunden") { call.phase == .active }
        XCTAssertEqual(call.model, .live1)
        XCTAssertEqual(quota.remaining(.duplexOnly, now: Date()), 0)
        call.hangUp()
        let report = try await fetchReport("duplexvoll")
        XCTAssertEqual((report["creates"] as? [[String: Any]])?.compactMap { $0["model"] as? String },
                       ["gemini-live-duplex-1", "gemini-live-1"])
    }

    func testAllesAufgebrauchtStoppt() async throws {
        let first = dial("allesvoll")
        await expect("gestoppt") { first.phase == .ended(.problem(.dayLimit)) }
        XCTAssertFalse(audio.isRunning)
        XCTAssertEqual(quota.remaining(.automatic, now: Date()), 0)
        // Ein weiterer Versuch darf Google gar nicht erst erreichen.
        let second = dial("allesvoll")
        await expect("gestoppt") { second.phase == .ended(.problem(.dayLimit)) }
        let report = try await fetchReport("allesvoll")
        XCTAssertEqual((report["creates"] as? [Any])?.count, 2)
    }

    func testLimitMittenImGespraechStopptOhneNeuenVersuch() async throws {
        let call = dial("limitmittendrin")
        await expect("gestoppt") { call.phase == .ended(.problem(.dayLimit)) }
        try await Task.sleep(for: .seconds(1))
        let report = try await fetchReport("limitmittendrin")
        XCTAssertEqual((report["creates"] as? [Any])?.count, 1)
        XCTAssertEqual(report["connects"] as? [String], [])
    }

    func testBezahlpflichtigesModellStoppt() async {
        let call = dial("bezahlt")
        await expect("gestoppt") { call.phase == .ended(.problem(.notFree)) }
    }

    func testUnbekannteStimmeNimmtStandard() async throws {
        let call = dial("stimme")
        await expect("verbunden") { call.phase == .active }
        call.hangUp()
        let report = try await fetchReport("stimme")
        XCTAssertEqual((report["creates"] as? [Any])?.count, 2)
    }

    func testFalscherSchluessel() async {
        let call = dial("normal", key: "falsch")
        await expect("gemeldet") { call.phase == .ended(.problem(.invalidKey)) }
    }

    func testKeineAntwortLaeuftNichtEwig() async {
        var limits = CallController.Limits()
        limits.connectTimeout = 1
        let call = dial("stumm", limits: limits)
        await expect("Zeitüberschreitung", within: 5) { call.phase == .ended(.problem(.offline)) }
        XCTAssertFalse(audio.isRunning)
    }

    func testVergessenesGespraechFragtNachUndLegtAuf() async {
        var limits = CallController.Limits()
        limits.askAfterSilence = 1
        limits.hangUpAfterSilence = 2
        let call = dial("neutral", limits: limits)
        await expect("fragt nach") { call.asksIfStillThere }
        await expect("legt auf") { call.phase == .ended(.silence) }
    }

    func testSofortWiederAuflegen() async throws {
        let call = dial("neutral")
        call.hangUp()
        XCTAssertEqual(call.phase, .ended(.userHungUp))
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(audio.isRunning, "Mikrofon darf nicht nachträglich angehen")
        XCTAssertNil(finished)
    }
}
