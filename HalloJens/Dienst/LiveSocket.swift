import Foundation

enum SocketEnd: Equatable {
    case closed(code: Int, reason: String)
    case failed(httpStatus: Int?, message: String)
}

/// Eine einzelne WebSocket-Verbindung zu Google. Kennt das Gespräch nicht, nur Senden und Empfangen.
@MainActor
final class LiveSocket {
    var onOpen: (() -> Void)?
    var onMessage: ((ServerMessage) -> Void)?
    var onEnd: ((SocketEnd) -> Void)?

    private let task: URLSessionWebSocketTask
    private let session: URLSession
    private let events: SocketEvents
    private var pingLoop: Task<Void, Never>?
    private var ended = false

    static let endpoint = URL(string: "wss://generativelanguage.googleapis.com/v1beta/interactions/live")!

    init(url: URL = LiveSocket.endpoint, key: String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 60
        configuration.networkServiceType = .voip
        events = SocketEvents()
        session = URLSession(configuration: configuration, delegate: events, delegateQueue: nil)
        var request = URLRequest(url: url)
        // Der Schlüssel reist nur im verschlüsselten Kopf der Anfrage, nie in der Adresse.
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 16 * 1024 * 1024
    }

    func open() {
        events.onOpen = { [weak self] in
            Task { @MainActor in
                guard let self, !self.ended else { return }
                self.onOpen?()
                self.startPings()
            }
        }
        events.onClose = { [weak self] code, reason in
            Task { @MainActor in
                // Eine letzte Fehlermeldung von Google darf den Abschied noch überholen.
                try? await Task.sleep(for: .milliseconds(150))
                self?.finish(.closed(code: code, reason: reason))
            }
        }
        events.onError = { [weak self] status, message in
            Task { @MainActor in self?.finish(.failed(httpStatus: status, message: message)) }
        }
        task.resume()
        receive()
    }

    private func receive() {
        task.receive { [weak self] result in
            // Auswerten noch außerhalb des Hauptprogramms, das hält die Oberfläche flüssig.
            switch result {
            case .success(let message):
                let data: Data
                switch message {
                case .data(let raw): data = raw
                case .string(let text): data = Data(text.utf8)
                @unknown default: data = Data()
                }
                let parsed = ServerMessage.parse(data)
                Task { @MainActor in
                    guard let self, !self.ended else { return }
                    if let parsed { self.onMessage?(parsed) }
                    self.receive()
                }
            case .failure:
                // Die Einzelheiten liefert der Sitzungs-Beobachter (SocketEvents).
                break
            }
        }
    }

    func send(_ message: [String: Any]) {
        guard !ended, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        task.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    /// Erkennt tote Verbindungen, zum Beispiel beim Wechsel von WLAN zu Mobilfunk.
    private func startPings() {
        pingLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, !self.ended else { return }
                let answered = Flag()
                self.task.sendPing { error in if error == nil { answered.set() } }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled, !self.ended, !answered.isSet {
                    self.finish(.failed(httpStatus: nil, message: "Keine Antwort auf Ping"))
                    return
                }
            }
        }
    }

    /// Beendet die Verbindung von unserer Seite. Danach kommen keine Rückrufe mehr.
    func close() {
        guard !ended else { return }
        ended = true
        pingLoop?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }

    private func finish(_ end: SocketEnd) {
        guard !ended else { return }
        ended = true
        pingLoop?.cancel()
        task.cancel()
        session.finishTasksAndInvalidate()
        onEnd?(end)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

private final class SocketEvents: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    var onOpen: (() -> Void)?
    var onClose: ((Int, String) -> Void)?
    var onError: ((Int?, String) -> Void)?

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        onOpen?()
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        onClose?(closeCode.rawValue, reason.map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        // 101 heißt: Die Verbindung stand schon und ist danach abgerissen.
        onError?(status == 101 ? nil : status, error.localizedDescription)
    }
}
