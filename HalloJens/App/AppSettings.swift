import SwiftUI

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case automatic, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Automatisch"
        case .light: return "Hell"
        case .dark: return "Dunkel"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .automatic: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct AppSettings: Codable, Equatable {
    var userName = "Jens"
    var aiName = "Klara"
    var voice = "Fola"
    var about = ""
    var speaksSlowly = true
    var keepsHistory = false
    var remembers = true
    var showsCaptions = true
    var appearance = Appearance.automatic
    var preference = ModelPreference.automatic
    var isSetUp = false

    private static let storageKey = "einstellungen"
    private static let quotaKey = "kontingent"

    static func load() -> AppSettings { read(storageKey) ?? AppSettings() }
    func save() { Self.write(self, Self.storageKey) }

    static func loadQuota() -> QuotaBook { read(quotaKey) ?? QuotaBook() }
    static func saveQuota(_ quota: QuotaBook) { write(quota, quotaKey) }

    private static func read<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private static func write<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
