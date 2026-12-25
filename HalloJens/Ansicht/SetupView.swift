import SwiftUI

/// Einmalige Einrichtung, gedacht für die Person, die die App installiert.
struct SetupView: View {
    @Environment(AppModel.self) private var app
    @State private var step = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? Theme.ink : Theme.line)
                        .frame(height: 6)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .accessibilityElement()
            .accessibilityLabel("Schritt \(step + 1) von 3")

            switch step {
            case 0: NamesStep { step = 1 }
            case 1: KeyStep(next: { step = 2 }, back: { step = 0 })
            default: PrivacyStep(back: { step = 1 })
            }
        }
        .animation(.easeInOut(duration: 0.25), value: step)
    }
}

private struct StepLayout<Content: View, Buttons: View>: View {
    let symbol: String
    let title: String
    let text: String
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        FittingScroll {
            VStack(alignment: .leading, spacing: 18) {
                Group {
                    if symbol == "Marke" {
                        Image("Marke").resizable().scaledToFit().frame(width: 92, height: 92)
                    } else {
                        Image(systemName: symbol).font(.system(size: 46, weight: .medium))
                    }
                }
                .accessibilityHidden(true)
                Text(title)
                    .font(.hj(.largeTitle, .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(text)
                    .font(.hj(.title3))
                    .foregroundStyle(Theme.softInk)
                content
                Spacer(minLength: 20)
                buttons
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

struct LabeledField: View {
    let label: String
    @Binding var text: String
    var identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.hj(.body, .medium))
            TextField(label, text: $text)
                .font(.hj(.title3))
                .textContentType(.givenName)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
                .accessibilityIdentifier(identifier)
        }
    }
}

private struct NamesStep: View {
    @Environment(AppModel.self) private var app
    let next: () -> Void

    var body: some View {
        @Bindable var app = app
        StepLayout(symbol: "Marke", title: "Willkommen",
                   text: "Telefonieren mit einer freundlichen KI. Erst ein paar Handgriffe, danach genügt ein Knopf.") {
            LabeledField(label: "Wer telefoniert?", text: $app.settings.userName, identifier: "feldName")
            LabeledField(label: "Wie soll die KI heißen?", text: $app.settings.aiName, identifier: "feldKI")
        } buttons: {
            Button("Weiter", action: next)
                .buttonStyle(PrimaryButton())
                .disabled(app.settings.userName.isBlank || app.settings.aiName.isBlank)
                .accessibilityIdentifier("weiter")
        }
    }
}

private struct KeyStep: View {
    @Environment(AppModel.self) private var app
    @State private var confirmed = false
    let next: () -> Void
    let back: () -> Void

    var body: some View {
        StepLayout(symbol: "key.fill", title: "Zugangsschlüssel",
                   text: "Die Stimme kommt von Google Gemini. Dafür braucht die App einen kostenlosen Schlüssel.") {
            VStack(alignment: .leading, spacing: 10) {
                Text("1. Bei Google anmelden und „API-Schlüssel erstellen“ wählen.")
                Text("2. Keine Abrechnung einrichten.")
                Text("3. Schlüssel kopieren und hier einfügen.")
            }
            .font(.hj(.body))
            Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                Label("Google AI Studio öffnen", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(SecondaryButton())
            KeyEntry()
            Toggle(isOn: $confirmed) {
                Text("Für das Google-Projekt dieses Schlüssels ist keine Abrechnung aktiviert.")
                    .font(.hj(.body))
            }
            .tint(Theme.call)
            .accessibilityIdentifier("keineAbrechnung")
        } buttons: {
            Button("Weiter", action: next)
                .buttonStyle(PrimaryButton())
                .disabled(!app.hasKey || !confirmed)
                .accessibilityIdentifier("weiter")
            Button("Zurück", action: back).buttonStyle(SecondaryButton())
        }
    }
}

/// Eingabefeld für den Schlüssel. Er wird geprüft und erst dann im Schlüsselbund abgelegt.
struct KeyEntry: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var checking = false
    @State private var note: (text: String, good: Bool)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if app.hasKey {
                Label("Schlüssel ist sicher im iPhone gespeichert", systemImage: "checkmark.seal.fill")
                    .font(.hj(.body, .medium))
                    .foregroundStyle(Theme.call)
                    .accessibilityIdentifier("schluesselDa")
            }
            VStack(alignment: .leading, spacing: 10) {
                SecureField(app.hasKey ? "Neuer Schlüssel" : "Schlüssel", text: $text)
                    .font(.hj(.title3))
                    .textContentType(.none)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit(check)
                    .padding(14)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
                    .accessibilityIdentifier("feldSchluessel")
                PasteButton(payloadType: String.self) { items in
                    let pasted = KeyStore.clean(items.first ?? "")
                    Task { @MainActor in
                        text = pasted
                        check()
                    }
                }
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.roundedRectangle(radius: 14))
                .controlSize(.large)
                .tint(Theme.call)
                .accessibilityLabel("Schlüssel einfügen")
            }
            Button(checking ? "Wird geprüft …" : "Prüfen und speichern", action: check)
                .buttonStyle(PrimaryButton())
                .disabled(checking || KeyStore.clean(text).isEmpty)
                .accessibilityIdentifier("schluesselPruefen")
            if let note {
                Text(note.text)
                    .font(.hj(.body, .medium))
                    .foregroundStyle(note.good ? Theme.call : Theme.hangUp)
                    .accessibilityIdentifier("schluesselHinweis")
            }
        }
    }

    private func check() {
        let key = KeyStore.clean(text)
        guard !key.isEmpty, !checking else { return }
        checking = true
        note = nil
        Task {
            let problem = await KeyCheck.validate(key)
            checking = false
            if let problem {
                note = ("\(problem.title). \(problem.explanation)", false)
            } else if app.saveKey(key) {
                text = ""
                note = ("Der Schlüssel funktioniert.", true)
            } else {
                note = ("Der Schlüssel konnte nicht im Schlüsselbund gespeichert werden.", false)
            }
        }
    }
}

private struct PrivacyStep: View {
    @Environment(AppModel.self) private var app
    let back: () -> Void

    var body: some View {
        @Bindable var app = app
        StepLayout(symbol: "hand.raised.fill", title: "Gut zu wissen",
                   text: "So geht \(app.settings.aiName) mit dem um, was gesagt wird.") {
            PrivacyFacts()
            Toggle("Gespräche auf diesem iPhone aufschreiben", isOn: $app.settings.keepsHistory)
                .font(.hj(.body, .medium)).tint(Theme.call)
            Toggle("\(app.settings.aiName) darf sich Dinge merken", isOn: $app.settings.remembers)
                .font(.hj(.body, .medium)).tint(Theme.call)
        } buttons: {
            Button("Einverstanden, los geht’s") { app.settings.isSetUp = true }
                .buttonStyle(PrimaryButton())
                .accessibilityIdentifier("fertig")
            Button("Zurück", action: back).buttonStyle(SecondaryButton())
        }
    }
}

struct PrivacyFacts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            fact("mic.fill", "Das Mikrofon ist nur während eines Gesprächs an. Nach dem Auflegen ist es aus.")
            fact("cloud.fill", "Während des Gesprächs geht der Ton übers Internet an Google und wird dort verarbeitet. Google darf Gespräche zum Schutz vor Missbrauch eine Zeit lang speichern und prüfen.")
            fact("iphone", "Verlauf und Erinnerungen liegen nur auf diesem iPhone. Erinnerungen werden zu Beginn eines Gesprächs an Google mitgeschickt. Beides kannst du jederzeit löschen.")
            fact("lock.fill", "Bitte nenne keine Passwörter, PINs oder Bankdaten.")
            fact("cross.case.fill", "Die KI kann sich irren. Im Notfall immer selbst die 112 anrufen.")
        }
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 32)
                .accessibilityHidden(true)
            Text(text).font(.hj(.body))
        }
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
