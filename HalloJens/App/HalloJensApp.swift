import AppIntents
import SwiftUI

@main
struct HalloJensApp: App {
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(model.settings.appearance.scheme)
                .environment(\.locale, Locale(identifier: "de_DE"))
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            if !app.settings.isSetUp {
                SetupView()
                    .transition(.opacity)
            } else {
                switch app.call.phase {
                case .connecting, .active, .reconnecting:
                    CallView()
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                case .ended(.problem(let problem)):
                    ProblemView(problem: problem)
                        .transition(.opacity)
                case .idle, .ended:
                    HomeView()
                        .transition(.opacity)
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
        .animation(.easeInOut(duration: 0.35), value: app.call.isRunning)
        .animation(.easeInOut(duration: 0.35), value: app.settings.isSetUp)
    }
}

/// „Hey Siri, HalloJens anrufen“
struct CallIntent: AppIntent {
    static let title: LocalizedStringResource = "Anrufen"
    static let description = IntentDescription("Startet sofort ein Gespräch.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.startCall()
        return .result()
    }
}

struct HalloJensShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CallIntent(),
                    phrases: ["\(.applicationName) anrufen", "Mit \(.applicationName) sprechen", "\(.applicationName) starten"],
                    shortTitle: "Anrufen", systemImageName: "phone.fill")
    }
}
