import AVFoundation
import XCTest
@testable import HalloJens

/// Startet den echten Tonweg, soweit der Testrechner einen hat.
/// Echounterdrückung und Bluetooth lassen sich nur auf einem echten iPhone beurteilen.
@MainActor
final class PhoneAudioTests: XCTestCase {
    func testStartenAbspielenStoppen() async throws {
        let audio = PhoneAudio()
        var chunks = 0
        var spoke = false
        audio.onMic = { _ in chunks += 1 }
        audio.onSpeaking = { if $0 { spoke = true } }
        do {
            try await audio.start()
        } catch {
            throw XCTSkip("Kein Tongerät auf diesem Rechner: \(error)")
        }
        audio.play(AudioMath.tone(frequency: 425, seconds: 1, gain: 0.3))
        try await Task.sleep(for: .seconds(2))
        audio.toggleSpeaker()
        audio.flush()
        try await Task.sleep(for: .seconds(1))
        audio.stop()
        try await Task.sleep(for: .milliseconds(500))
        let after = chunks
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(chunks, after, "Nach dem Auflegen darf kein Ton mehr kommen")
        print("HJ-TON Mikrofonstücke: \(chunks), Wiedergabe erkannt: \(spoke)")
    }
}
