import DevoxCore
import SwiftUI

/// Les snippets dans la fenêtre principale.
struct SnippetsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var history: ClipHistory
    @State private var query = ""
    @State private var confirmsDelete = false

    var body: some View {
        // Ordre de création : la ligne ne bouge pas pendant qu'on la modifie.
        let snippets = history.snippets.filter { query.isEmpty || $0.matches(query) }.sorted { $0.createdAt > $1.createdAt }
        let selected = snippets.first { $0.id == model.selectedSnippet } ?? snippets.first
        VStack(spacing: 0) {
            LockBanner(history: history)
            if let error = history.storageError { Banner(text: error, tone: .bad) }
            if let selected {
                HSplitView {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(snippets) { snippet in
                                SnippetRow(snippet: snippet, isSelected: snippet.id == selected.id)
                                    .onTapGesture { model.selectedSnippet = snippet.id }
                            }
                        }.padding(8)
                    }
                    .frame(minWidth: 220, idealWidth: 270, maxWidth: 400)
                    SnippetEditor(snippet: selected, history: history).id(selected.id)
                        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Snippets")
        .navigationSubtitle("\(history.snippets.count) texte\(history.snippets.count > 1 ? "s" : "")")
        .searchable(text: $query, placement: .toolbar, prompt: "Chercher un snippet")
        .toolbar {
            Button { query = ""; model.newSnippet() } label: { Label("Nouveau snippet", systemImage: "plus") }
                .help("Nouveau snippet (⌘N)").keyboardShortcut("n").disabled(!history.canSaveSnippets)
            Button { confirmsDelete = true } label: { Label("Supprimer", systemImage: "trash") }.help("Supprimer ce snippet").disabled(selected == nil)
        }
        .confirmationDialog("Supprimer « \(selected?.title ?? "") » ?", isPresented: $confirmsDelete) {
            Button("Supprimer", role: .destructive) { if let selected { history.deleteSnippet(selected.id) } }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Ce snippet ne pourra pas être récupéré.") }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.badge.star").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.accentText)
            Text(history.snippets.isEmpty ? "Aucun snippet" : "Aucun résultat").font(.title3.weight(.semibold))
            if history.snippets.isEmpty {
                Text("Garde ici les textes que tu colles souvent. Écris {nom} pour un champ à remplir au moment de coller.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
                Button("Nouveau snippet") { model.newSnippet() }.disabled(!history.canSaveSnippets)
            }
        }
    }
}

struct SnippetEditor: View {
    let snippet: Snippet
    let history: ClipHistory

    private func binding(_ path: WritableKeyPath<Snippet, String>) -> Binding<String> {
        Binding(get: { snippet[keyPath: path] }, set: { value in
            guard value != snippet[keyPath: path] else { return }
            var changed = snippet
            changed[keyPath: path] = value
            history.save(changed)
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Nom", text: binding(\.name), prompt: Text("Nom du snippet")).textFieldStyle(.plain).font(.system(size: 17, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 12)
            Divider()
            CodeEditor(text: binding(\.text), highlights: snippet.fieldRanges, label: "Texte du snippet").background(Theme.editor)
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                if !snippet.fields.isEmpty { Text("À remplir : " + snippet.fields.map(\.name).joined(separator: ", ")).foregroundStyle(.primary) }
                Text("{nom} crée un champ. {ville=Ouaga} lui donne une valeur de départ. Devox remplit seul " + Snippet.automatic.map { "{\($0)}" }.joined(separator: ", ") + ".")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 9)
        }
    }
}

struct SnippetRow: View {
    let snippet: Snippet
    let isSelected: Bool
    var number: Int?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: snippet.fields.isEmpty ? "text.alignleft" : "text.cursor").font(.system(size: 13, weight: .medium)).frame(width: 26, height: 26)
                .background(.primary.opacity(isSelected ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(snippet.title).font(.system(size: 13)).lineLimit(1)
                Text(snippet.fields.isEmpty ? "Texte fixe" : snippet.fields.map(\.name).joined(separator: ", ")).font(.system(size: 11)).lineLimit(1).opacity(isSelected ? 0.8 : 0.62)
            }
            Spacer(minLength: 0)
            if let number, number <= 9 { Text("⌘\(number)").font(.system(size: 10.5, weight: .medium, design: .rounded)).opacity(isSelected ? 0.8 : 0.5) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
        .background(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Formulaire du panneau : un champ par `{nom}`, avec le résultat à droite.
struct SnippetForm: View {
    @ObservedObject var model: PanelModel
    let snippet: Snippet
    @FocusState private var focus: String?

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(snippet.fields) { field in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(field.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                            TextField(field.name, text: Binding(get: { model.values[field.name] ?? "" }, set: { model.values[field.name] = $0 }), prompt: Text(""))
                                .labelsHidden().textFieldStyle(.roundedBorder).font(.system(size: 14)).focused($focus, equals: field.name)
                        }
                    }
                }.padding(18)
            }
            .frame(width: 350)
            Divider()
            CodeEditor(text: .constant(snippet.render(model.values, clipboard: model.app.clipboard.currentText ?? "")), isEditable: false, label: "Résultat")
        }
        .onAppear { DispatchQueue.main.async { focus = snippet.fields.first?.name } }
    }
}
