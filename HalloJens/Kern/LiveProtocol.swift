import Foundation

/// Nachrichten der offiziellen „Live Interactions API“ (v1beta) von Google.
/// Doku: https://aistudio.google.com/docs/live-api/live-interactions

enum LiveModel: String, Codable, CaseIterable, Identifiable {
    case duplex = "gemini-live-duplex-1"
    case live1 = "gemini-live-1"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .duplex: return "Gemini Live Duplex 1"
        case .live1: return "Gemini Live 1"
        }
    }

    /// Kostenlose Gespräche pro Tag laut Googles Tabelle (Stand Dezember 2026).
    /// Die App hört dort von selbst auf, auch wenn Google mehr zuließe.
    var freeCallsPerDay: Int {
        switch self {
        case .duplex: return 5
        case .live1: return 20
        }
    }

    /// Nur Live 1 nimmt während des Gesprächs Text an. Damit lassen wir die KI zuerst grüßen.
    var acceptsText: Bool { self == .live1 }

    /// Live 1 meldet Unterbrechungen ausdrücklich, Duplex hört einfach auf zu reden.
    var reportsInterruption: Bool { self == .live1 }
}

struct LiveConfig: Equatable {
    var model: LiveModel
    var voice: String?
    var instruction: String
    var canRemember: Bool
}

enum ToolName {
    static let remember = "merken"
    static let hangUp = "auflegen"
}

enum ClientMessage {
    static func create(_ config: LiveConfig) -> [String: Any] {
        var speech: [String: Any] = ["language": "de-DE"]
        if let voice = config.voice { speech["voice"] = voice }
        var generation: [String: Any] = ["speech_config": [speech]]
        // Duplex lehnt „minimal“ ab. Bei Live 1 ist die schnellste Stufe voreingestellt.
        if config.model == .duplex { generation["thinking_level"] = "low" }

        var tools: [[String: Any]] = [[
            "type": "function",
            "name": ToolName.hangUp,
            "description": "Beendet das Telefonat. Nur aufrufen, nachdem sich dein Gegenüber eindeutig verabschiedet hat und du dich ebenfalls verabschiedet hast.",
            "parameters": ["type": "object", "properties": [String: Any]()] as [String: Any]
        ]]
        if config.canRemember {
            tools.append([
                "type": "function",
                "name": ToolName.remember,
                "description": "Speichert eine kurze Erinnerung für spätere Gespräche.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "text": ["type": "string", "description": "Die Erinnerung als ein kurzer deutscher Satz."]
                    ],
                    "required": ["text"]
                ] as [String: Any]
            ])
        }
        return [
            "event_type": "interaction.create",
            "model": config.model.rawValue,
            "store": false,
            "system_instruction": config.instruction,
            "generation_config": generation,
            "tools": tools
        ]
    }

    static func connect(id: String) -> [String: Any] {
        ["event_type": "interaction.connect", "id": id]
    }

    /// 16 kHz, 16 Bit, mono, little-endian.
    static func audio(_ pcm: Data) -> [String: Any] {
        ["event_type": "input.audio.append", "data": pcm.base64EncodedString()]
    }

    static func text(_ text: String) -> [String: Any] {
        ["event_type": "input", "content": [["type": "text", "text": text]]]
    }

    static func toolResult(callID: String, name: String, ok: Bool, message: String) -> [String: Any] {
        ["event_type": "function_result", "call_id": callID, "name": name,
         "is_error": !ok, "result": ["message": message]]
    }

    static let complete: [String: Any] = ["event_type": "interaction.complete"]
    static let detach: [String: Any] = ["event_type": "interaction.disconnect"]
}

enum Speaker: String, Codable {
    case user
    case model
}

enum ServerMessage: Equatable {
    case created(id: String)
    case connected
    case status(String)
    case audio(Data)
    case audioEnded
    case transcriptStart(id: String, speaker: Speaker)
    case transcriptDelta(id: String, text: String, interim: Bool)
    case transcriptEnd(id: String)
    case interrupted
    case toolCall(id: String, name: String, arguments: [String: String])
    case reconnect
    case finished
    case failure(code: String, message: String)
    case ignored(String)

    static func parse(_ data: Data) -> ServerMessage? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        // Fehler können auch ohne „event_type“ kommen.
        if let error = json["error"] as? [String: Any] {
            let code = (error["code"] as? String) ?? (error["status"] as? String)
                ?? (error["code"] as? Int).map(String.init) ?? "error"
            return .failure(code: code, message: error["message"] as? String ?? "")
        }
        guard let type = json["event_type"] as? String else { return .ignored("ohne Typ") }
        let transcriptID = json["transcript_id"] as? String ?? "tr"
        switch type {
        case "interaction.created":
            let nested = (json["interaction"] as? [String: Any])?["id"] as? String
            guard let id = (json["interaction_id"] as? String) ?? nested ?? (json["id"] as? String) else {
                return .failure(code: "missing_id", message: "Antwort ohne Gesprächsnummer")
            }
            return .created(id: id)
        case "interaction.connected":
            return .connected
        case "interaction.status_update":
            return .status(json["status"] as? String ?? "")
        case "output.audio.append":
            guard let text = json["data"] as? String, let pcm = Data(base64Encoded: text) else {
                return .ignored(type)
            }
            return .audio(pcm)
        case "output.audio.stop":
            return .audioEnded
        case "output.transcript.start":
            let speaker = Speaker(rawValue: json["source"] as? String ?? "") ?? .model
            return .transcriptStart(id: transcriptID, speaker: speaker)
        case "output.transcript.delta":
            return .transcriptDelta(id: transcriptID, text: json["text"] as? String ?? "",
                                    interim: json["transcription_type"] as? String == "interim")
        case "output.transcript.stop":
            return .transcriptEnd(id: transcriptID)
        case "output.interrupted":
            return .interrupted
        case "function_call":
            var arguments: [String: String] = [:]
            for (key, value) in json["arguments"] as? [String: Any] ?? [:] { arguments[key] = "\(value)" }
            return .toolCall(id: json["call_id"] as? String ?? "", name: json["name"] as? String ?? "",
                             arguments: arguments)
        case "interaction.requires_reconnection":
            return .reconnect
        case "interaction.completed", "interaction.cancelled":
            return .finished
        case "error":
            return .failure(code: "error", message: "")
        default:
            return .ignored(type)
        }
    }
}
