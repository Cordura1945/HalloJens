import Foundation
import Observation

/// Kurzes technisches Protokoll für die Fehlersuche. Enthält weder Schlüssel noch Gesprächsinhalte.
@MainActor
@Observable
final class Diagnostics {
    static let shared = Diagnostics()
    private(set) var entries: [String] = []

    @ObservationIgnored private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    func log(_ text: String) {
        entries.append("\(formatter.string(from: Date()))  \(text)")
        if entries.count > 300 { entries.removeFirst(entries.count - 300) }
        #if DEBUG
        print("HJ \(text)")
        #endif
    }

    var text: String { entries.joined(separator: "\n") }
}
