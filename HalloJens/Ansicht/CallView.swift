import SwiftUI

struct CallView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsHint = false

    private var call: CallController { app.call }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 20)
            OrbView(levels: call.levels, mood: mood)
                .frame(maxWidth: 400, maxHeight: .infinity)
                .frame(minHeight: 140)
                .padding(.vertical, 8)
                .layoutPriority(-1)
            message
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            controls
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: call.phase) {
            showsHint = false
            guard call.phase == .active, !call.hasHeardAI else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { withAnimation { showsHint = true } }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(app.settings.aiName)
                .font(.hj(.largeTitle, .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let start = call.startedAt {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(AppModel.duration(max(0, Int(context.date.timeIntervalSince(start)))))
                        .font(.hj(.title2, .medium).monospacedDigit())
                        .foregroundStyle(Theme.softInk)
                        .accessibilityLabel("Gesprächsdauer")
                        .accessibilityValue(AppModel.duration(max(0, Int(context.date.timeIntervalSince(start)))))
                        .accessibilityIdentifier("dauer")
                }
            }
            Text(status)
                .font(.hj(.title3))
                .foregroundStyle(Theme.softInk)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: status)
                .accessibilityIdentifier("status")
        }
        .padding(.horizontal, 24)
    }

    private var mood: OrbMood {
        switch call.phase {
        case .active where call.isSpeaking: return .speaking
        case .active: return call.isMuted || call.isOnHold ? .muted : .listening
        default: return .connecting
        }
    }

    private var status: String {
        let name = app.settings.aiName
        switch call.phase {
        case .connecting: return "Ich verbinde …"
        case .reconnecting: return "Verbindung wird wiederhergestellt …"
        default: break
        }
        if call.isOnHold { return "Gespräch wird gehalten" }
        if call.isSpeaking { return "\(name) spricht" }
        if call.isMuted { return "Dein Mikrofon ist stumm" }
        return "\(name) hört dir zu"
    }

    @ViewBuilder
    private var message: some View {
        Group {
            if call.asksIfStillThere {
                Text("Bist du noch da? Sag einfach etwas, sonst lege ich gleich auf.")
            } else if app.settings.showsCaptions, !call.caption.isEmpty {
                Text(call.caption)
                    .accessibilityIdentifier("mitlesen")
            } else if showsHint, !call.hasHeardAI {
                Text("Sprich einfach los, zum Beispiel: „Hallo \(app.settings.aiName)!“")
            } else {
                Text(" ")
            }
        }
        .font(.hj(.title2, .medium))
        .multilineTextAlignment(.center)
        .lineLimit(5)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: 560, minHeight: 96, alignment: .bottom)
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 0) {
            roundButton(call.isMuted ? "Stumm an" : "Stumm", call.isMuted ? "mic.slash.fill" : "mic.fill",
                        highlighted: call.isMuted, action: call.toggleMute)
                .accessibilityLabel(call.isMuted ? "Mikrofon einschalten" : "Mikrofon stummschalten")
                .accessibilityIdentifier("stumm")
            Button(action: call.hangUp) {
                VStack(spacing: 10) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 96, height: 96)
                        .background(Theme.hangUp, in: Circle())
                    buttonText("Auflegen", .semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Auflegen")
            .accessibilityIdentifier("auflegen")
            roundButton(call.route.label, call.route.symbol, highlighted: false, action: call.toggleSpeaker)
                .accessibilityLabel("Ton: \(call.route.label). Tippen zum Umschalten")
                .accessibilityIdentifier("lautsprecher")
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 12)
        // Sonst passen drei Beschriftungen nicht nebeneinander. Die Symbole sind ohnehin groß.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func roundButton(_ title: String, _ symbol: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(highlighted ? Theme.paper : Theme.ink)
                    .frame(width: 76, height: 76)
                    .background(highlighted ? Theme.ink : Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.line, lineWidth: highlighted ? 0 : 1.5))
                    .frame(height: 96)
                buttonText(title, .medium)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressableStyle())
    }

    private func buttonText(_ text: String, _ weight: Font.Weight) -> some View {
        Text(text)
            .font(.hj(.body, weight))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }
}

/// Wenn etwas schiefging: ein klarer Satz und höchstens zwei Knöpfe.
struct ProblemView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    let problem: LiveProblem

    var body: some View {
        FittingScroll {
            VStack(spacing: 18) {
                Spacer(minLength: 24)
                Image(systemName: symbol)
                    .font(.system(size: 64, weight: .medium))
                    .accessibilityHidden(true)
                Text(problem.title)
                    .font(.hj(.largeTitle, .bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("problem")
                Text(text)
                    .font(.hj(.title3))
                    .foregroundStyle(Theme.softInk)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 24)
                if problem == .microphoneDenied {
                    Button("iPhone-Einstellungen öffnen") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        app.call.dismissEnd()
                    }
                    .buttonStyle(PrimaryButton())
                } else if canRetry {
                    Button("Noch einmal anrufen") { app.startCall(continuing: problem == .connectionLost) }
                        .buttonStyle(PrimaryButton())
                        .accessibilityIdentifier("nochmal")
                }
                Button("Zurück") { app.call.dismissEnd() }
                    .buttonStyle(SecondaryButton())
                    .accessibilityIdentifier("zurueck")
            }
            .padding(24)
        }
    }

    private var canRetry: Bool {
        switch problem {
        case .noKey, .invalidKey, .dayLimit, .notFree, .modelMissing, .badVoice, .microphoneDenied: return false
        default: return app.remainingCalls > 0
        }
    }

    private var text: String {
        problem == .dayLimit ? problem.explanation + " Ab \(app.resetText) Uhr geht es weiter." : problem.explanation
    }

    private var symbol: String {
        switch problem {
        case .noKey, .invalidKey: return "key.fill"
        case .dayLimit, .notFree: return "moon.zzz.fill"
        case .busy: return "hourglass"
        case .offline, .connectionLost: return "wifi.slash"
        case .microphoneDenied: return "mic.slash.fill"
        default: return "exclamationmark.bubble.fill"
        }
    }
}
