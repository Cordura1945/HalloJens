import Foundation
import Observation

struct Memory: Codable, Equatable, Identifiable {
    var id = UUID()
    var text: String
    var date = Date()
}

struct CallRecord: Codable, Equatable, Identifiable {
    var id = UUID()
    var date: Date
    var seconds: Int
    var lines: [TranscriptLine]
}

/// Gesprächsverlauf und Erinnerungen. Beides liegt nur auf diesem iPhone,
/// verschlüsselt durch die Gerätesperre und ohne iCloud-Backup.
@MainActor
@Observable
final class LocalStore {
    private(set) var memories: [Memory] = []
    private(set) var calls: [CallRecord] = []

    @ObservationIgnored private let folder: URL
    private static let maxCalls = 200
    private static let maxMemories = 100

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HalloJens", isDirectory: true)
        self.folder = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = base
        try? target.setResourceValues(values)
        memories = read("erinnerungen.json") ?? []
        calls = read("verlauf.json") ?? []
    }

    private func read<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: folder.appendingPathComponent(name),
                        options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @discardableResult
    func addMemory(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        guard !memories.contains(where: { $0.text.caseInsensitiveCompare(clean) == .orderedSame }) else { return true }
        memories.append(Memory(text: String(clean.prefix(300))))
        if memories.count > Self.maxMemories { memories.removeFirst(memories.count - Self.maxMemories) }
        write(memories, "erinnerungen.json")
        return true
    }

    func deleteMemory(_ id: UUID) {
        memories.removeAll { $0.id == id }
        write(memories, "erinnerungen.json")
    }

    func deleteAllMemories() {
        memories = []
        write(memories, "erinnerungen.json")
    }

    func addCall(_ call: CallRecord) {
        calls.insert(call, at: 0)
        if calls.count > Self.maxCalls { calls.removeLast(calls.count - Self.maxCalls) }
        write(calls, "verlauf.json")
    }

    func deleteCall(_ id: UUID) {
        calls.removeAll { $0.id == id }
        write(calls, "verlauf.json")
    }

    func deleteAllCalls() {
        calls = []
        write(calls, "verlauf.json")
    }
}
