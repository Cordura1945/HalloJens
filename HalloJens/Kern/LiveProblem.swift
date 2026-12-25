import Foundation

/// Alles, was schiefgehen kann, in Worten, die ohne Technikwissen verständlich sind.
enum LiveProblem: Equatable {
    case noKey
    case invalidKey
    case dayLimit
    case busy
    case notFree
    case modelMissing
    case badVoice
    case offline
    case connectionLost
    case microphoneDenied
    case audio
    case server(String)

    var title: String {
        switch self {
        case .noKey: return "Noch nicht eingerichtet"
        case .invalidKey: return "Der Zugangsschlüssel passt nicht"
        case .dayLimit: return "Für heute ist Schluss"
        case .busy: return "Gerade viel los"
        case .notFree: return "Nicht kostenlos verfügbar"
        case .modelMissing: return "Dienst nicht gefunden"
        case .badVoice: return "Stimme nicht verfügbar"
        case .offline: return "Kein Internet"
        case .connectionLost: return "Verbindung verloren"
        case .microphoneDenied: return "Mikrofon ist ausgeschaltet"
        case .audio: return "Ton funktioniert gerade nicht"
        case .server: return "Das hat nicht geklappt"
        }
    }

    var explanation: String {
        switch self {
        case .noKey: return "Es fehlt noch der Zugangsschlüssel. Er wird einmal in den Einstellungen eingetragen."
        case .invalidKey: return "Google hat den Schlüssel nicht angenommen. Bitte in den Einstellungen neu eintragen."
        case .dayLimit: return "Die kostenlosen Gespräche für heute sind aufgebraucht. Es entstehen keine Kosten."
        case .busy: return "Bitte warte eine Minute und ruf dann noch einmal an."
        case .notFree: return "Google bietet dieses Gespräch mit dem Schlüssel nicht kostenlos an. Die App hat deshalb gestoppt."
        case .modelMissing: return "Google kennt den gewählten Dienst nicht. In den Einstellungen lässt sich ein anderer wählen."
        case .badVoice: return "Bitte wähle in den Einstellungen eine andere Stimme."
        case .offline: return "Das iPhone ist nicht mit dem Internet verbunden. Bitte WLAN oder mobile Daten einschalten."
        case .connectionLost: return "Das Gespräch ist abgebrochen. Ruf einfach noch einmal an."
        case .microphoneDenied: return "Damit wir telefonieren können, muss das Mikrofon in den iPhone-Einstellungen erlaubt sein."
        case .audio: return "Vielleicht benutzt gerade eine andere App den Ton. Bitte versuche es gleich noch einmal."
        case .server: return "Der Dienst von Google hat einen Fehler gemeldet. Bitte versuche es gleich noch einmal."
        }
    }

    /// Ordnet Googles Fehlermeldungen ein. Im Zweifel lieber stoppen als weiterlaufen.
    static func classify(code: String, message: String, httpStatus: Int? = nil) -> LiveProblem {
        let text = (code + " " + message).lowercased()
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }

        if httpStatus == 401 || has("api key not valid", "api_key_invalid", "invalid api key", "unauthenticated",
                                    "api key expired", "leaked") {
            return .invalidKey
        }
        let shortTerm = has("per minute", "perminute", "concurrent", "too_many_requests", "too many requests")
        if has("per day", "perday", "daily") || (has("quota") && !shortTerm) { return .dayLimit }
        if httpStatus == 429 || shortTerm || has("rate_limit", "rate limit", "resource_exhausted", "exhausted", "overloaded", "unavailable") {
            return .busy
        }
        if httpStatus == 403 || has("permission_denied", "permission denied", "billing", "paid tier", "prepay", "credits") {
            return .notFree
        }
        if has("voice") { return .badVoice }
        if httpStatus == 404 || has("not_found", "not found") { return .modelMissing }
        let detail = message.isEmpty ? code : message
        return .server(String(detail.prefix(200)))
    }

    /// Bei diesen Fehlern lohnt sich im Automatik-Betrieb der Wechsel zum zweiten kostenlosen Modell.
    var suggestsOtherModel: Bool {
        switch self {
        case .dayLimit, .busy, .notFree, .modelMissing: return true
        default: return false
        }
    }
}
