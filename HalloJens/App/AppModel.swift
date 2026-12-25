import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var settings: AppSettings {
        didSet { if settings != oldValue { settings.save() } }
    }
    private(set) var quota: QuotaBook
    private(set) var hasKey: Bool
    /// „Gespräch beendet · 4:12“ auf dem Startbildschirm.
    var farewell: String?

    let store: LocalStore
    let call: CallController

    private init() {
        #if DEBUG
        if TestMode.shouldReset {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
            KeyStore.delete()
        }
        if let server = TestMode.server {
            var limits = CallController.Limits()
            limits.connectTimeout = 6
            call = CallController(audio: FakeAudio(), endpoint: server, limits: limits)
        } else {
            call = CallController(audio: PhoneAudio())
        }
        #else
        call = CallController(audio: PhoneAudio())
        #endif
        store = LocalStore()
        settings = AppSettings.load()
        quota = AppSettings.loadQuota()
        hasKey = KeyStore.load() != nil

        #if DEBUG
        if TestMode.shouldReset {
            store.deleteAllCalls()
            store.deleteAllMemories()
        }
        if TestMode.isDark { settings.appearance = .dark }
        if TestMode.isPrepared {
            settings.isSetUp = true
            settings.keepsHistory = true
            hasKey = KeyStore.save("testschluessel") || hasKey
        }
        #endif

        call.quota = { [weak self] in self?.quota ?? QuotaBook() }
        call.onCallCounted = { [weak self] model in
            self?.quota.recordCall(model, now: Date())
            self?.saveQuota()
        }
        call.onLimitReached = { [weak self] model in
            self?.quota.block(model, now: Date())
            self?.saveQuota()
        }
        call.onRemember = { [weak self] text in self?.store.addMemory(text) ?? false }
        call.onFinished = { [weak self] date, seconds, lines in self?.finished(date, seconds, lines) }
    }

    private func saveQuota() { AppSettings.saveQuota(quota) }

    var remainingCalls: Int { quota.remaining(settings.preference, now: Date()) }

    /// Uhrzeit, ab der es wieder kostenlose Gespräche gibt (in Deutschland meist 9 Uhr).
    var resetText: String {
        QuotaBook.nextReset(after: Date()).formatted(.dateTime.hour().minute().locale(Locale(identifier: "de_DE")))
    }

    // MARK: Schlüssel

    func saveKey(_ key: String) -> Bool {
        let ok = KeyStore.save(key)
        if ok { hasKey = true }
        return ok
    }

    func deleteKey() {
        KeyStore.delete()
        hasKey = false
    }

    // MARK: Anrufen

    func startCall(continuing: Bool = false) {
        guard settings.isSetUp, !call.isRunning, let key = KeyStore.load() else { return }
        let previous = continuing ? call.transcript : []
        farewell = nil
        let settings = settings
        let memories = settings.remembers ? store.memories.map(\.text) : []
        call.start(CallController.Setup(
            key: key,
            preference: settings.preference,
            voice: settings.voice,
            canRemember: settings.remembers,
            instruction: { recent in
                Persona.instruction(userName: settings.userName, aiName: settings.aiName, about: settings.about,
                                    slow: settings.speaksSlowly, canRemember: settings.remembers,
                                    memories: memories, recent: recent, now: Date())
            },
            userName: settings.userName
        ), continuing: previous)
    }

    private func finished(_ date: Date, _ seconds: Int, _ lines: [TranscriptLine]) {
        farewell = "Gespräch beendet · \(Self.duration(seconds))"
        if settings.keepsHistory, !lines.isEmpty {
            store.addCall(CallRecord(date: date, seconds: seconds, lines: lines))
        }
    }

    static func duration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let rest = String(format: "%d:%02d", (seconds % 3600) / 60, seconds % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, (seconds % 3600) / 60, seconds % 60) : rest
    }
}
