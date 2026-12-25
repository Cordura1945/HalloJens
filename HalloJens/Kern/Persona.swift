import Foundation

struct VoiceOption: Identifiable, Equatable {
    let id: String
    let description: String

    /// „Fola“ ist Googles Standard für die Live-Modelle. Die übrigen sind Googles dokumentierte Studiostimmen.
    static let all: [VoiceOption] = [
        VoiceOption(id: "Fola", description: "Standard, natürlich"),
        VoiceOption(id: "Sulafat", description: "warm"),
        VoiceOption(id: "Vindemiatrix", description: "sanft"),
        VoiceOption(id: "Gacrux", description: "reif"),
        VoiceOption(id: "Achird", description: "freundlich"),
        VoiceOption(id: "Charon", description: "ruhig, informativ"),
        VoiceOption(id: "Schedar", description: "gleichmäßig"),
        VoiceOption(id: "Kore", description: "klar, bestimmt")
    ]
}

/// Baut die Anweisung für die KI. Bewusst kurz, damit die Stimme schnell und stabil bleibt.
enum Persona {
    static func instruction(userName: String, aiName: String, about: String, slow: Bool, canRemember: Bool,
                            memories: [String], recent: [String], now: Date,
                            timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEEE, d. MMMM yyyy, HH:mm 'Uhr'"

        var parts: [String] = []
        parts.append("""
        Du bist \(aiName) und telefonierst gerade mit \(userName). Du bist eine KI und eine warmherzige, geduldige, humorvolle Gesprächsbegleitung. Ihr duzt euch.

        So sprichst du:
        - Immer natürliches, akzentfreies Hochdeutsch, außer \(userName) bittet um eine andere Sprache.
        - Wie am Telefon: meist ein bis drei kurze Sätze, keine Aufzählungen, keine Fachwörter, höchstens eine Frage auf einmal.
        - Lass \(userName) in Ruhe ausreden, auch bei Denkpausen. Wirst du unterbrochen, hör sofort auf zu reden und geh auf das Neue ein.
        - Wiederhole und erkläre gern noch einmal anders, ohne ungeduldig zu wirken.
        - Beginne das Gespräch selbst mit einer kurzen, herzlichen Begrüßung mit Namen.
        """)
        if slow {
            parts.append("Sprich ruhig, etwas langsamer als üblich und besonders deutlich.")
        }
        parts.append("""
        Ehrlichkeit und Sicherheit:
        - Du hast keinen Internetzugriff. Aktuelles wie Nachrichten, Wetter, Preise oder Öffnungszeiten kennst du nicht. Sag das offen und rate nicht.
        - Gib dich nie als Mensch aus. Wenn du etwas nicht sicher weißt, sag es.
        - Stelle keine Diagnosen und ändere keine Medikamente; verweise freundlich auf Arzt oder Apotheke. Bei Anzeichen eines Notfalls sag sofort, dass die 112 angerufen werden soll. Du selbst kannst niemanden anrufen.
        - Frage nie nach Passwörtern, PINs oder Bankdaten. Warne, wenn etwas nach Betrug klingt.
        """)
        var tools = "Wenn sich \(userName) eindeutig verabschiedet, verabschiede dich kurz und rufe danach „\(ToolName.hangUp)“ auf."
        if canRemember {
            tools += " Wenn \(userName) dich bittet, dir etwas zu merken, oder etwas dauerhaft Wichtiges über sich erzählt, rufe „\(ToolName.remember)“ auf und sag kurz, dass du es dir merkst. Speichere keine Gesundheitsdaten, Passwörter oder Bankdaten."
        }
        parts.append(tools)
        parts.append("Jetzt ist \(formatter.string(from: now)).")

        let trimmed = about.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append("Über \(userName): \(trimmed.prefix(600))") }
        if canRemember, !memories.isEmpty {
            // Die neuesten zuerst behalten, damit die Anweisung kurz bleibt.
            let list = memories.suffix(40).map { "- \($0.prefix(200))" }.joined(separator: "\n")
            parts.append("Das weißt du aus früheren Gesprächen:\n\(list)")
        }
        if !recent.isEmpty {
            parts.append("Das Gespräch wurde eben unterbrochen. Zuletzt gesagt:\n" + recent.suffix(8).joined(separator: "\n")
                         + "\nKnüpfe kurz daran an.")
        }
        return parts.joined(separator: "\n\n")
    }

    static func greetingCue(userName: String) -> String {
        "(Der Anruf wurde gerade angenommen. Begrüße \(userName) jetzt kurz und herzlich.)"
    }

    static func timeOfDayGreeting(_ date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<11: return "Guten Morgen"
        case 11..<18: return "Guten Tag"
        case 18..<23: return "Guten Abend"
        default: return "Hallo"
        }
    }
}
