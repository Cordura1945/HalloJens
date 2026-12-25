import XCTest
@testable import HalloJens

/// Führt echte WebSocket-Gespräche mit dem nachgestellten Google-Server (TestServer/server.py).
@MainActor
final class CallTests: XCTestCase {
    private var audio = FakeAudio()
    private var quota = QuotaBook()
    private var remembered: [String] = []
    private var finished: (seconds: Int, lines: [TranscriptLine])?

    private func call(_ scenario: String, preference: ModelPreference = .automatic, key: String = "test",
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

    private func wait(_ seconds: Double = 10, _ what: String, line: UInt = #line, until condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Nicht eingetreten: \(what)\n\(Diagnostics.shared.text)", line: line)
    }

    private func report(_ scenario: String) async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://localhost:8766/\(scenario)")!)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["schemaErrors"] as? [String], [], "Abweichung vom offiziellen Google-Schema")
        return report
    }

    func testNormalesGespraech() async throws {
        let call = call("normal", preference: .live1Only)
        XCTAssertEqual(call.phase, .connecting)
        await wait("verbunden") { call.phase == .active }
        await wait("KI spricht") { call.isSpeaking }
        await wait("Mitlesen") { call.caption.contains("Hallo Jens") }
        await wait("KI hört zu") { !call.isSpeaking }
        await wait("Erinnerung") { self.remembered == ["Jens trinkt morgens gern Kaffee."] }
        await wait("zweite Antwort") { call.caption.contains("Kaffee") }
        call.toggleMute()
        try await Task.sleep(for: .seconds(1))
        call.hangUp()
        XCTAssertEqual(call.phase, .ended(.userHungUp))
        XCTAssertFalse(audio.isRunning, "Mikrofon muss nach dem Auflegen aus sein")
        XCTAssertEqual(finished?.lines.map(\.speaker), [.model, .user, .model])
        try await Task.sleep(for: .seconds(1))

        let report = try await report("normal")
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
        let call = call("unterbrechen", preference: .live1Only)
        await wait("KI spricht") { call.isSpeaking }
        await wait(2, "Rest verworfen") { self.audio.flushes > 0 && !call.isSpeaking }
        XCTAssertLessThan(audio.playedLoudFrames, 120, "Von 4 s Sprache darf nur der Anfang zu hören sein")
        call.hangUp()
    }

    func testDuplexLaesstSichUnterbrechen() async {
        let call = call("duplexunterbrechen", preference: .duplexOnly)
        await wait("KI spricht") { call.isSpeaking }
        await wait(3, "KI verstummt") { !call.isSpeaking }
        XCTAssertLessThan(audio.playedLoudFrames, 140, "Von 4 s Sprache darf nur der Anfang zu hören sein")
        call.hangUp()
    }

    func testDuplexRedetBeiZustimmungWeiter() async {
        let call = call("weiterreden", preference: .duplexOnly)
        await wait("KI spricht") { call.isSpeaking }
        await wait(6, "KI fertig") { !call.isSpeaking }
        XCTAssertGreaterThan(audio.playedLoudFrames, 165, "Alle 3,5 s müssen zu hören sein")
        call.hangUp()
    }

    func testKILegtNachVerabschiedungAuf() async throws {
        let call = call("tschuess")
        await wait("aufgelegt") { call.phase == .ended(.aiHungUp) }
        XCTAssertGreaterThan(audio.playedLoudFrames, 45, "Der Abschied wird noch ganz ausgesprochen")
        XCTAssertFalse(audio.isRunning)
        try await Task.sleep(for: .seconds(1))
        _ = try await report("tschuess")
    }

    func testNeuverbindenAufWunschVonGoogle() async throws {
        let call = call("neuverbinden")
        await wait("getrennt") { call.phase == .reconnecting }
        await wait("wieder da") { call.phase == .active && call.caption.contains("wieder") }
        call.hangUp()
        let report = try await report("neuverbinden")
        XCTAssertEqual(report["connects"] as? [String], ["int_test"])
        XCTAssertEqual((report["creates"] as? [Any])?.count, 1, "Neu verbinden darf kein zweites Gespräch verbrauchen")
        XCTAssertEqual(quota.remaining(.duplexOnly, now: Date()), 4)
    }

    func testVerbindungsabrissWirdRepariert() async throws {
        let call = call("abriss")
        await wait("getrennt") { call.phase == .reconnecting }
        await wait("wieder da") { call.phase == .active && call.caption.contains("wieder") }
        call.hangUp()
    }

    func testDauerhafterAbrissEndetVerstaendlich() async {
        let call = call("tot")
        await wait(15, "Ende") { call.phase == .ended(.problem(.connectionLost)) }
        XCTAssertFalse(audio.isRunning)
        XCTAssertNotNil(finished)
    }

    func testDuplexKontingentLeerWechseltZuLive1() async throws {
        let call = call("duplexvoll")
        await wait("verbunden") { call.phase == .active }
        XCTAssertEqual(call.model, .live1)
        XCTAssertEqual(quota.remaining(.duplexOnly, now: Date()), 0)
        call.hangUp()
        let report = try await report("duplexvoll")
        XCTAssertEqual((report["creates"] as? [[String: Any]])?.compactMap { $0["model"] as? String },
                       ["gemini-live-duplex-1", "gemini-live-1"])
    }

    func testAllesAufgebrauchtStoppt() async throws {
        let first = call("allesvoll")
        await wait("gestoppt") { first.phase == .ended(.problem(.dayLimit)) }
        XCTAssertFalse(audio.isRunning)
        XCTAssertEqual(quota.remaining(.automatic, now: Date()), 0)
        // Ein weiterer Versuch darf Google gar nicht erst erreichen.
        let second = call("allesvoll")
        await wait("gestoppt") { second.phase == .ended(.problem(.dayLimit)) }
        let report = try await report("allesvoll")
        XCTAssertEqual((report["creates"] as? [Any])?.count, 2)
    }

    func testLimitMittenImGespraechStopptOhneNeuenVersuch() async throws {
        let call = call("limitmittendrin")
        await wait("gestoppt") { call.phase == .ended(.problem(.dayLimit)) }
        try await Task.sleep(for: .seconds(1))
        let report = try await report("limitmittendrin")
        XCTAssertEqual((report["creates"] as? [Any])?.count, 1)
        XCTAssertEqual(report["connects"] as? [String], [])
    }

    func testBezahlpflichtigesModellStoppt() async {
        let call = call("bezahlt")
        await wait("gestoppt") { call.phase == .ended(.problem(.notFree)) }
    }

    func testUnbekannteStimmeNimmtStandard() async throws {
        let call = call("stimme")
        await wait("verbunden") { call.phase == .active }
        call.hangUp()
        let report = try await report("stimme")
        XCTAssertEqual((report["creates"] as? [Any])?.count, 2)
    }

    func testFalscherSchluessel() async {
        let call = call("normal", key: "falsch")
        await wait("gemeldet") { call.phase == .ended(.problem(.invalidKey)) }
    }

    func testKeineAntwortLaeuftNichtEwig() async {
        var limits = CallController.Limits()
        limits.connectTimeout = 1
        let call = call("stumm", limits: limits)
        await wait(5, "Zeitüberschreitung") { call.phase == .ended(.problem(.offline)) }
        XCTAssertFalse(audio.isRunning)
    }

    func testVergessenesGespraechFragtNachUndLegtAuf() async {
        var limits = CallController.Limits()
        limits.askAfterSilence = 1
        limits.hangUpAfterSilence = 2
        let call = call("neutral", limits: limits)
        await wait("fragt nach") { call.asksIfStillThere }
        await wait("legt auf") { call.phase == .ended(.silence) }
    }

    func testSofortWiederAuflegen() async throws {
        let call = call("neutral")
        call.hangUp()
        XCTAssertEqual(call.phase, .ended(.userHungUp))
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(audio.isRunning, "Mikrofon darf nicht nachträglich angehen")
        XCTAssertNil(finished)
    }
}
