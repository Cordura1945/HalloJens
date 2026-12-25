import AVFoundation
import XCTest
@testable import HalloJens

final class QuotaTests: XCTestCase {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    func testWechseltNachFuenfDuplexGespraechenUndStopptDanach() {
        var book = QuotaBook()
        let now = date("2026-12-25T12:00:00Z")
        XCTAssertEqual(book.remaining(.automatic, now: now), 25)
        for _ in 0..<5 {
            XCTAssertEqual(book.pick(.automatic, now: now), .duplex)
            book.recordCall(.duplex, now: now)
        }
        for _ in 0..<20 {
            XCTAssertEqual(book.pick(.automatic, now: now), .live1)
            book.recordCall(.live1, now: now)
        }
        XCTAssertNil(book.pick(.automatic, now: now))
        XCTAssertEqual(book.remaining(.automatic, now: now), 0)
    }

    func testNeuesKontingentUmMitternachtInKalifornien() {
        var book = QuotaBook()
        let before = date("2026-12-26T07:59:00Z")
        book.block(.duplex, now: before)
        XCTAssertEqual(book.remaining(.duplexOnly, now: before), 0)
        XCTAssertNil(book.pick(.duplexOnly, now: before))
        let reset = QuotaBook.nextReset(after: before)
        XCTAssertEqual(reset, date("2026-12-26T08:00:00Z"))
        XCTAssertEqual(book.remaining(.duplexOnly, now: reset), 5)
    }

    func testFesteModellwahlWeichtNichtAus() {
        var book = QuotaBook()
        let now = Date()
        book.block(.live1, now: now)
        XCTAssertNil(book.pick(.live1Only, now: now))
        XCTAssertEqual(book.pick(.automatic, excluding: [.duplex], now: now), nil)
    }
}

final class ProblemTests: XCTestCase {
    func testEinordnung() {
        func check(_ code: String, _ message: String, _ status: Int? = nil) -> LiveProblem {
            LiveProblem.classify(code: code, message: message, httpStatus: status)
        }
        XCTAssertEqual(check("quota_exceeded", ""), .dayLimit)
        XCTAssertEqual(check("RESOURCE_EXHAUSTED", "Quota exceeded: requests per day"), .dayLimit)
        XCTAssertEqual(check("RESOURCE_EXHAUSTED", "Quota exceeded: requests per minute"), .busy)
        XCTAssertEqual(check("rate_limit_exceeded", ""), .busy)
        XCTAssertEqual(check("too_many_requests", "concurrent sessions"), .busy)
        XCTAssertEqual(check("429", "", 429), .busy)
        XCTAssertEqual(check("400", "API key not valid. Please pass a valid API key."), .invalidKey)
        XCTAssertEqual(check("PERMISSION_DENIED", "requires the paid tier"), .notFree)
        XCTAssertEqual(check("INVALID_ARGUMENT", "Unknown voice name"), .badVoice)
        XCTAssertEqual(check("NOT_FOUND", "model"), .modelMissing)
        XCTAssertEqual(check("INTERNAL", "boom"), .server("boom"))
    }
}

final class ProtocolTests: XCTestCase {
    private func parse(_ json: String) -> ServerMessage? { ServerMessage.parse(Data(json.utf8)) }

    func testServerNachrichten() {
        XCTAssertEqual(parse(#"{"event_type":"interaction.created","interaction_id":"int_1"}"#), .created(id: "int_1"))
        XCTAssertEqual(parse(#"{"event_type":"output.audio.append","data":"AQI="}"#), .audio(Data([1, 2])))
        XCTAssertEqual(parse(#"{"event_type":"output.transcript.delta","transcript_id":"t","text":"Hal","transcription_type":"interim"}"#),
                       .transcriptDelta(id: "t", text: "Hal", interim: true))
        XCTAssertEqual(parse(#"{"event_type":"function_call","call_id":"c","name":"merken","arguments":{"text":"x"}}"#),
                       .toolCall(id: "c", name: "merken", arguments: ["text": "x"]))
        XCTAssertEqual(parse(#"{"event_type":"error","error":{"code":"quota_exceeded","message":"m"}}"#),
                       .failure(code: "quota_exceeded", message: "m"))
        XCTAssertEqual(parse(#"{"event_type":"step.delta"}"#), .ignored("step.delta"))
        XCTAssertNil(parse("kein json"))
    }

    func testDuplexLehntMinimalAb() {
        let config = LiveConfig(model: .duplex, voice: "Fola", instruction: "x", canRemember: false)
        let generation = ClientMessage.create(config)["generation_config"] as? [String: Any]
        XCTAssertEqual(generation?["thinking_level"] as? String, "low")
        XCTAssertEqual((ClientMessage.create(config)["tools"] as? [Any])?.count, 1)
    }
}

final class PersonaTests: XCTestCase {
    func testAnweisungEnthaeltAllesWichtige() {
        let now = ISO8601DateFormatter().date(from: "2026-12-25T13:44:00Z")!
        let text = Persona.instruction(userName: "Jens", aiName: "Klara", about: "Mag Fußball.", slow: true,
                                       canRemember: true, memories: ["Enkelin heißt Mia"], recent: ["Jens: Hallo"], now: now,
                                       timeZone: TimeZone(identifier: "Europe/Berlin")!)
        for part in ["Klara", "Jens", "Mag Fußball.", "Enkelin heißt Mia", "112", "langsamer", "Freitag, 25. Dezember 2026, 14:44 Uhr", "Jens: Hallo"] {
            XCTAssertTrue(text.contains(part), part)
        }
        // Kurz halten: Sehr lange Anweisungen machen die Stimme träge und instabil.
        XCTAssertLessThan(text.count, 4_000)
        let without = Persona.instruction(userName: "Jens", aiName: "Klara", about: "", slow: false, canRemember: false,
                                          memories: ["Geheim"], recent: [], now: now)
        XCTAssertFalse(without.contains("Geheim"))
        XCTAssertFalse(without.contains("merken“"))
    }
}

final class TranscriptTests: XCTestCase {
    func testGleichzeitigesSprechen() {
        var builder = TranscriptBuilder()
        builder.start("a", .model)
        builder.start("b", .user)
        builder.delta("a", "Guten ", interim: false)
        builder.delta("b", "Hal", interim: true)
        builder.delta("a", "Tag", interim: false)
        builder.delta("b", "Hallo", interim: false)
        XCTAssertEqual(builder.lines.map(\.text), ["Guten Tag", "Hallo"])
        XCTAssertEqual(builder.speaker(of: "b"), .user)
        XCTAssertEqual(builder.latestModelText, "Guten Tag")
    }

    func testMitlesenWirdAmWortGekuerzt() {
        let long = String(repeating: "Wort ", count: 60)
        XCTAssertTrue(Caption.tail(long).hasPrefix("… Wort"))
        XCTAssertLessThanOrEqual(Caption.tail(long).count, 112)
    }
}

final class PlaybackTests: XCTestCase {
    private func pcm(_ frames: Int, _ value: Int16) -> Data {
        var data = Data()
        for _ in 0..<(frames * PlaybackBuffer.frameSize) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    func testUngeradeStueckeGehenNichtVerloren() {
        var buffer = PlaybackBuffer()
        let data = pcm(3, 1000)
        buffer.append(data.prefix(7), now: 0)
        buffer.append(data.dropFirst(7), now: 0)
        XCTAssertEqual(buffer.count, 3)
        XCTAssertEqual(buffer.next(now: 0), [Int16](repeating: 1000, count: 480))
    }

    func testUnterbrechungLeertSofort() {
        var buffer = PlaybackBuffer()
        buffer.append(pcm(100, 1000), now: 0)
        buffer.flush()
        XCTAssertNil(buffer.next(now: 0))
    }

    func testDuplexGibtDasWortAb() {
        var buffer = PlaybackBuffer()
        buffer.append(pcm(100, 1000), now: 0)
        buffer.userTalksOver(now: 1)
        XCTAssertNotNil(buffer.next(now: 1.1))
        XCTAssertEqual(buffer.count, 99)
        // Nach dem Verstummen beginnt die KI eine neue Antwort: Die darf nicht mitgelöscht werden.
        buffer.append(pcm(20, 2000), now: 1.6)
        XCTAssertNotNil(buffer.next(now: 1.6))
        XCTAssertEqual(buffer.count, 5 + 20)
        for _ in 0..<5 { _ = buffer.next(now: 1.6) }
        XCTAssertEqual(buffer.next(now: 1.6)?.first, 2000)
    }

    func testDuplexRedetBewusstWeiter() {
        var buffer = PlaybackBuffer()
        buffer.append(pcm(100, 1000), now: 0)
        buffer.userTalksOver(now: 1)
        buffer.append(pcm(5, 1000), now: 1.2)
        XCTAssertNotNil(buffer.next(now: 2))
        XCTAssertEqual(buffer.count, 104)
    }

    func testLangeStilleWirdUebersprungenKurzeBleibt() {
        var buffer = PlaybackBuffer()
        buffer.append(pcm(150, 0) + pcm(20, 1000), now: 0)
        var silent = 0
        while let frame = buffer.next(now: 0), frame[0] == 0 { silent += 1 }
        XCTAssertEqual(silent, PlaybackBuffer.comfortFrames)

        var short = PlaybackBuffer()
        short.append(pcm(10, 0) + pcm(30, 1000), now: 0)
        var kept = 0
        while let frame = short.next(now: 0), frame[0] == 0 { kept += 1 }
        XCTAssertEqual(kept, 10)
    }

    func testLangesGespraechVerbrauchtKeinenWachsendenSpeicher() {
        var buffer = PlaybackBuffer()
        for i in 0..<2_000 {
            buffer.append(pcm(1, 1000), now: Double(i))
            XCTAssertNotNil(buffer.next(now: Double(i)))
        }
        XCTAssertTrue(buffer.isEmpty)
    }
}

final class MicTests: XCTestCase {
    /// iPhone (48 kHz), Bluetooth (16 und 24 kHz) und mehrkanalige Eingänge ergeben alle sauberes 16-kHz-Mono.
    func testUmwandlung() throws {
        for (rate, channels) in [(48_000.0, 1), (44_100.0, 2), (24_000.0, 1), (16_000.0, 1)] {
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels))!
            let converter = MicConverter()
            var output = Data()
            var phase = 0.0
            for _ in 0..<Int(rate / 1024 * 2) {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
                buffer.frameLength = 1024
                for i in 0..<1024 {
                    buffer.floatChannelData![0][i] = Float(sin(phase) * 0.5)
                    phase += 2 * .pi * 440 / rate
                }
                for chunk in converter.convert(buffer) {
                    XCTAssertEqual(chunk.count, 3_200)
                    output.append(chunk)
                }
            }
            let samples = output.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            XCTAssertEqual(Double(samples.count), 32_000, accuracy: 3_500, "\(rate)")
            // 440 Hz: rund 880 Nulldurchgänge pro Sekunde
            let crossings = zip(samples, samples.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            XCTAssertEqual(Double(crossings) / (Double(samples.count) / 16_000), 880, accuracy: 15, "\(rate)")
            XCTAssertEqual(Double(samples.dropFirst(2_000).max()!), 16_384, accuracy: 800, "\(rate)")
        }
    }
}

@MainActor
final class StorageTests: XCTestCase {
    func testVerlaufUndErinnerungenUeberlebenNeustartUndSindLoeschbar() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LocalStore(folder: folder)
        XCTAssertTrue(store.addMemory("  Enkelin heißt Mia "))
        XCTAssertTrue(store.addMemory("enkelin heißt mia"))
        XCTAssertFalse(store.addMemory("   "))
        store.addCall(CallRecord(date: Date(), seconds: 12, lines: [TranscriptLine(speaker: .user, text: "Hallo")]))

        let again = LocalStore(folder: folder)
        XCTAssertEqual(again.memories.map(\.text), ["Enkelin heißt Mia"])
        XCTAssertEqual(again.calls.count, 1)
        again.deleteAllMemories()
        again.deleteCall(again.calls[0].id)

        let empty = LocalStore(folder: folder)
        XCTAssertTrue(empty.memories.isEmpty)
        XCTAssertTrue(empty.calls.isEmpty)
    }

    func testSchluesselbund() {
        let old = KeyStore.load()
        XCTAssertTrue(KeyStore.save("abc"))
        XCTAssertEqual(KeyStore.load(), "abc")
        KeyStore.delete()
        XCTAssertNil(KeyStore.load())
        if let old { KeyStore.save(old) }
        XCTAssertEqual(KeyStore.clean(" AQ.x y\n z"), "AQ.xyz")
    }
}
