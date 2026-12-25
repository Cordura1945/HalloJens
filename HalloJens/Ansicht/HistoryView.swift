import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var asksToDelete = false

    var body: some View {
        NavigationStack {
            Group {
                if app.store.calls.isEmpty {
                    EmptyNote(symbol: "text.bubble", title: "Noch nichts aufgeschrieben",
                              text: app.settings.keepsHistory
                                ? "Nach dem nächsten Gespräch kannst du hier nachlesen."
                                : "Das Aufschreiben ist ausgeschaltet. Du kannst es in den Einstellungen einschalten.")
                } else {
                    List {
                        ForEach(app.store.calls) { call in
                            NavigationLink { CallDetailView(call: call) } label: { row(call) }
                                .listRowBackground(Theme.card)
                        }
                        .onDelete { offsets in
                            offsets.map { app.store.calls[$0].id }.forEach(app.store.deleteCall)
                        }
                        Button("Alle Gespräche löschen", role: .destructive) { asksToDelete = true }
                            .font(.hj(.body, .medium))
                            .foregroundStyle(Theme.hangUp)
                            .listRowBackground(Theme.card)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
            .navigationTitle("Verlauf")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .font(.hj(.body, .semibold))
                        .accessibilityIdentifier("verlaufFertig")
                }
            }
            .confirmationDialog("Alle Gespräche löschen?", isPresented: $asksToDelete, titleVisibility: .visible) {
                Button("Alle löschen", role: .destructive) { app.store.deleteAllCalls() }
                Button("Abbrechen", role: .cancel) {}
            }
        }
        .foregroundStyle(Theme.ink)
        .tint(Theme.call)
    }

    private func row(_ call: CallRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(call.date, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                .font(.hj(.body, .semibold))
            Text(call.lines.first { $0.speaker == .user }?.text ?? call.lines.first?.text ?? "")
                .font(.hj(.body))
                .foregroundStyle(Theme.softInk)
                .lineLimit(2)
            Text("Dauer \(AppModel.duration(call.seconds))")
                .font(.hj(.subheadline))
                .foregroundStyle(Theme.softInk)
        }
        .padding(.vertical, 6)
    }
}

private struct CallDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let call: CallRecord

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(call.lines) { line in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.speaker == .user ? app.settings.userName : app.settings.aiName)
                            .font(.hj(.subheadline, .semibold))
                            .foregroundStyle(Theme.softInk)
                        Text(line.text)
                            .font(.hj(.title3))
                            .textSelection(.enabled)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(line.speaker == .model ? Theme.card : .clear,
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .padding(20)
        }
        .background(Theme.paper)
        .navigationTitle(call.date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "de_DE"))))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Löschen", systemImage: "trash", role: .destructive) {
                app.store.deleteCall(call.id)
                dismiss()
            }
            .tint(Theme.hangUp)
        }
    }
}

struct MemoriesView: View {
    @Environment(AppModel.self) private var app
    @State private var asksToDelete = false

    var body: some View {
        Group {
            if app.store.memories.isEmpty {
                EmptyNote(symbol: "brain.head.profile", title: "Noch keine Erinnerungen",
                          text: "Sag im Gespräch zum Beispiel: „Merk dir, dass meine Enkelin Mia heißt.“")
            } else {
                List {
                    ForEach(app.store.memories) { memory in
                        HStack(spacing: 14) {
                            Text(memory.text).font(.hj(.body))
                            Spacer()
                            Button { app.store.deleteMemory(memory.id) } label: {
                                Image(systemName: "trash")
                                    .font(.title3)
                                    .frame(width: 48, height: 48)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(Theme.hangUp)
                            .accessibilityLabel("Erinnerung löschen: \(memory.text)")
                        }
                        .listRowBackground(Theme.card)
                    }
                    Button("Alles vergessen", role: .destructive) { asksToDelete = true }
                        .font(.hj(.body, .medium))
                        .foregroundStyle(Theme.hangUp)
                        .listRowBackground(Theme.card)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Erinnerungen")
        .confirmationDialog("Wirklich alles vergessen?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Alles vergessen", role: .destructive) { app.store.deleteAllMemories() }
            Button("Abbrechen", role: .cancel) {}
        }
    }
}

private struct EmptyNote: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 54, weight: .medium)).accessibilityHidden(true)
            Text(title).font(.hj(.title2, .semibold))
            Text(text).font(.hj(.title3)).foregroundStyle(Theme.softInk)
        }
        .multilineTextAlignment(.center)
        .padding(32)
    }
}
