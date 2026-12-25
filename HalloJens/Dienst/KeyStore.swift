import Foundation
import Security

/// Der Zugangsschlüssel liegt ausschließlich im Schlüsselbund dieses iPhones.
/// Er wird nicht in Backups auf andere Geräte übertragen und nie ins Protokoll geschrieben.
enum KeyStore {
    private static let service = "HalloJens.Gemini"
    private static let account = "api-key"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func load() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }

    /// Entfernt Leerzeichen und Umbrüche, die beim Kopieren gern mitkommen.
    static func clean(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).joined()
    }
}

enum KeyCheck {
    /// Fragt nur die Modell-Liste ab. Das kostet nichts und zählt nicht als Gespräch.
    static func validate(_ key: String) async -> LiveProblem? {
        #if DEBUG
        if TestMode.isActive { return key == "falsch" ? .invalidKey : nil }
        #endif
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1")!)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 { return nil }
            if status == 400 { return .invalidKey }
            if case let .failure(code, message)? = ServerMessage.parse(data) {
                return LiveProblem.classify(code: code, message: message, httpStatus: status)
            }
            return LiveProblem.classify(code: "\(status)", message: "", httpStatus: status)
        } catch {
            return .offline
        }
    }
}
