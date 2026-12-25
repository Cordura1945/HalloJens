import Foundation

struct TranscriptLine: Codable, Equatable, Identifiable {
    var id = UUID()
    var speaker: Speaker
    var text: String
}

/// Setzt die Textstückchen beider Seiten zu Zeilen zusammen. Beide können gleichzeitig sprechen.
struct TranscriptBuilder {
    private struct Entry {
        let key: String
        let speaker: Speaker
        var final = ""
        var interim = ""
        var text: String { (final + interim).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private var entries: [Entry] = []

    private func index(_ key: String) -> Int? { entries.lastIndex { $0.key == key } }

    mutating func start(_ key: String, _ speaker: Speaker) {
        if index(key) == nil { entries.append(Entry(key: key, speaker: speaker)) }
    }

    mutating func delta(_ key: String, _ text: String, interim: Bool) {
        if index(key) == nil { start(key, .model) }
        guard let i = index(key) else { return }
        if interim {
            entries[i].interim = text
        } else {
            entries[i].final += text
            entries[i].interim = ""
        }
    }

    mutating func end(_ key: String) {
        guard let i = index(key) else { return }
        entries[i].interim = ""
    }

    func speaker(of key: String) -> Speaker? { index(key).map { entries[$0].speaker } }

    func wordCount(of key: String) -> Int {
        guard let i = index(key) else { return 0 }
        return entries[i].text.split(whereSeparator: { $0.isWhitespace }).count
    }

    var latestModelText: String { entries.last { $0.speaker == .model && !$0.text.isEmpty }?.text ?? "" }

    /// Fertige Zeilen, aufeinanderfolgende derselben Person zusammengefasst.
    var lines: [TranscriptLine] {
        var result: [TranscriptLine] = []
        for entry in entries where !entry.text.isEmpty {
            if let last = result.last, last.speaker == entry.speaker {
                result[result.count - 1].text += " " + entry.text
            } else {
                result.append(TranscriptLine(speaker: entry.speaker, text: entry.text))
            }
        }
        return result
    }
}

enum Caption {
    /// Zeigt nur den letzten Teil, damit der Text groß bleiben kann.
    static func tail(_ text: String, limit: Int = 110) -> String {
        guard text.count > limit else { return text }
        let tail = text.suffix(limit)
        guard let space = tail.firstIndex(of: " ") else { return "… " + tail }
        return "… " + tail[tail.index(after: space)...]
    }
}
