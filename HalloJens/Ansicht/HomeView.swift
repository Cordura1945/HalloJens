import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case history, settings
        var id: String { rawValue }
    }

    var body: some View {
        FittingScroll {
            VStack(spacing: 0) {
                greeting
                    .padding(.top, 36)
                Spacer(minLength: 28)
                callButton
                Spacer(minLength: 28)
                footer
                    .padding(.bottom, 12)
            }
            .padding(.horizontal, 24)
        }
        .sheet(item: $sheet) { item in
            Group {
                switch item {
                case .history: HistoryView()
                case .settings: SettingsView()
                }
            }
            .preferredColorScheme(app.settings.appearance.scheme)
        }
        .task(id: app.farewell) {
            guard app.farewell != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { withAnimation { app.farewell = nil } }
        }
    }

    private var greeting: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 10) {
                Image("Marke")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 84, height: 84)
                    .foregroundStyle(Theme.ink)
                    .accessibilityHidden(true)
                Text("\(Persona.timeOfDayGreeting(context.date)),\n\(app.settings.userName)!")
                    .font(.hj(.largeTitle, .bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("begruessung")
                Text(app.farewell ?? "\(app.settings.aiName) freut sich auf dich.")
                    .font(.hj(.title3))
                    .foregroundStyle(Theme.softInk)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("untertitel")
            }
        }
    }

    private var canCall: Bool { app.hasKey && app.remainingCalls > 0 }

    private var callButton: some View {
        VStack(spacing: 18) {
            Button { app.startCall() } label: {
                ZStack {
                    BreathingRings(active: canCall)
                    Circle()
                        .fill(canCall ? Theme.call : Theme.softInk)
                        .frame(width: 176, height: 176)
                        .shadow(color: .black.opacity(0.16), radius: 18, y: 10)
                    Image(systemName: "phone.fill")
                        .font(.system(size: 74, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 236, height: 236)
                .contentShape(Circle())
            }
            .buttonStyle(PressableStyle())
            .disabled(!canCall)
            .accessibilityLabel("\(app.settings.aiName) anrufen")
            .accessibilityIdentifier("anrufen")

            Text(canCall ? "\(app.settings.aiName) anrufen" : (app.hasKey ? "Für heute ist Schluss" : "Noch nicht eingerichtet"))
                .font(.hj(.title, .semibold))
                .multilineTextAlignment(.center)
                .accessibilityHidden(canCall)

            Text(availability)
                .font(.hj(.body))
                .foregroundStyle(Theme.softInk)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("kontingent")
        }
    }

    private var availability: String {
        if !app.hasKey { return "In den Einstellungen fehlt noch der Zugangsschlüssel." }
        switch app.remainingCalls {
        case 0: return "Ab \(app.resetText) Uhr geht es kostenlos weiter."
        case 1: return "Heute noch 1 kostenloses Gespräch"
        case let count: return "Heute noch \(count) kostenlose Gespräche"
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            footerButton("Verlauf", "clock.arrow.circlepath") { sheet = .history }
                .accessibilityIdentifier("verlauf")
            footerButton("Einstellungen", "gearshape.fill") { sheet = .settings }
                .accessibilityIdentifier("einstellungen")
        }
    }

    private func footerButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title2)
                Text(title)
                    .font(.hj(.body, .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
    }
}

/// Zwei ruhig atmende Ringe um den Anrufknopf.
private struct BreathingRings: View {
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        ZStack {
            Circle().stroke(Theme.ink.opacity(0.16), lineWidth: 2)
                .frame(width: 204, height: 204)
                .scaleEffect(grown ? 1.03 : 0.98)
            Circle().stroke(Theme.ink.opacity(0.08), lineWidth: 2)
                .frame(width: 230, height: 230)
                .scaleEffect(grown ? 1.02 : 0.95)
        }
        .opacity(active ? 1 : 0)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { grown = true }
        }
    }
}
