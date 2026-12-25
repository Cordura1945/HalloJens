import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            Form {
                Section("Namen") {
                    LabeledContent("Du heißt") {
                        TextField("Dein Name", text: $app.settings.userName)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Die KI heißt") {
                        TextField("Name der KI", text: $app.settings.aiName)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("einstellungKI")
                    }
                }
                Section {
                    Picker("Stimme", selection: $app.settings.voice) {
                        ForEach(VoiceOption.all) { voice in
                            Text("\(voice.id) – \(voice.description)").tag(voice.id)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Toggle("Langsam und deutlich sprechen", isOn: $app.settings.speaksSlowly)
                    Toggle("Mitlesen im Gespräch", isOn: $app.settings.showsCaptions)
                } header: {
                    Text("Stimme")
                } footer: {
                    Text("Eine neue Stimme gilt ab dem nächsten Anruf.")
                }
                Section {
                    TextField("Zum Beispiel: Rentner, zwei Enkel, liebt Gartenarbeit und Fußball.", text: $app.settings.about, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("Das soll \(app.settings.aiName) über dich wissen")
                } footer: {
                    Text("Wird zu Beginn jedes Gesprächs an Google mitgeschickt.")
                }
                Section("Gedächtnis") {
                    Toggle("\(app.settings.aiName) darf sich Dinge merken", isOn: $app.settings.remembers)
                    NavigationLink {
                        MemoriesView()
                    } label: {
                        LabeledContent("Erinnerungen", value: "\(app.store.memories.count)")
                    }
                    .accessibilityIdentifier("erinnerungen")
                    Toggle("Gespräche aufschreiben", isOn: $app.settings.keepsHistory)
                }
                Section("Aussehen") {
                    Picker("Aussehen", selection: $app.settings.appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section {
                    NavigationLink("Datenschutz") {
                        ScrollView { PrivacyFacts().padding(24) }
                            .background(Theme.paper)
                            .navigationTitle("Datenschutz")
                    }
                    NavigationLink("Technik und Zugangsschlüssel") { TechnicalView() }
                        .accessibilityIdentifier("technik")
                }
            }
            .font(.hj(.body))
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Einstellungen")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { close() }
                        .font(.hj(.body, .semibold))
                        .accessibilityIdentifier("einstellungenFertig")
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .tint(Theme.call)
        .onDisappear(perform: repairNames)
    }

    private func close() {
        repairNames()
        dismiss()
    }

    /// Leere Namen würden die Begrüßung kaputt machen.
    private func repairNames() {
        if app.settings.userName.isBlank { app.settings.userName = "Jens" }
        if app.settings.aiName.isBlank { app.settings.aiName = "Klara" }
    }
}

/// Für die Person, die die App betreut.
private struct TechnicalView: View {
    @Environment(AppModel.self) private var app
    @State private var asksToDelete = false

    var body: some View {
        @Bindable var app = app
        Form {
            Section("Zugangsschlüssel") {
                KeyEntry().padding(.vertical, 6)
                if app.hasKey {
                    Button("Schlüssel löschen", role: .destructive) { asksToDelete = true }
                        .foregroundStyle(Theme.hangUp)
                }
            }
            Section {
                Picker("Gesprächsmodell", selection: $app.settings.preference) {
                    Text("Automatisch").tag(ModelPreference.automatic)
                    Text("Nur Duplex 1").tag(ModelPreference.duplexOnly)
                    Text("Nur Live 1").tag(ModelPreference.live1Only)
                }
                ForEach(LiveModel.allCases) { model in
                    LabeledContent(model.title, value: "noch \(app.quota.remaining(model, now: Date())) von \(model.freeCallsPerDay)")
                }
            } header: {
                Text("Modell und kostenloses Kontingent")
            } footer: {
                Text("Automatisch nimmt zuerst Duplex 1 und danach Live 1. Klingt das Deutsch mit Duplex 1 nicht gut, wähle „Nur Live 1“, das Google für über 70 Sprachen gebaut hat. Sind beide Kontingente aufgebraucht, stoppt die App bis \(app.resetText) Uhr. Gezählt werden nur Anrufe von diesem iPhone. Ob im Google-Projekt eine Abrechnung aktiv ist, kann die App nicht erkennen. Lass sie dort ausgeschaltet, dann können keine Kosten entstehen.")
            }
            Section {
                NavigationLink("Technisches Protokoll") { LogView() }
            } footer: {
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
            }
        }
        .font(.hj(.body))
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .navigationTitle("Technik")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Schlüssel wirklich löschen?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Schlüssel löschen", role: .destructive) { app.deleteKey() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Ohne Schlüssel kann nicht telefoniert werden.")
        }
    }
}

private struct LogView: View {
    var body: some View {
        ScrollView {
            Text(Diagnostics.shared.entries.isEmpty ? "Noch keine Einträge." : Diagnostics.shared.text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .background(Theme.paper)
        .navigationTitle("Protokoll")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ShareLink(item: Diagnostics.shared.text) }
    }
}
