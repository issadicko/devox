import DevoxCore
import SwiftUI

struct VisualEffect: NSViewRepresentable {
    var material = NSVisualEffectView.Material.popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct PanelView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var history: ClipHistory
    @ObservedObject private var preferences = Preferences.shared
    @ObservedObject var series: SeriesController
    let perform: (PanelController.Action) -> Void
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: model.mode == .transforms ? "wand.and.stars" : model.mode == .fill ? "text.cursor" : "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                if model.mode == .fill {
                    Text(model.filling?.title ?? "").font(.system(size: 18)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField(prompt, text: $model.query).textFieldStyle(.plain).font(.system(size: 18)).focused($isSearching)
                }
                if PanelModel.Mode.tabs.contains(model.mode) { Picker("Mode", selection: $model.mode) {
                    Text("Copies").tag(PanelModel.Mode.clips)
                    Text("Snippets").tag(PanelModel.Mode.snippets)
                    Text("Outils").tag(PanelModel.Mode.tools)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize() }
            }
            .padding(.horizontal, 18).frame(height: 56)
            Divider()
            switch model.mode {
            case .clips: clips
            case .tools: tools
            case .transforms: transforms
            case .snippets: snippets
            case .fill: if let snippet = model.filling { SnippetForm(model: model, snippet: snippet) }
            }
            Divider()
            footer
        }
        .frame(width: PanelController.size.width, height: PanelController.size.height)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .onChange(of: model.opening, initial: true) { isSearching = true }
        .onChange(of: model.mode) { isSearching = true }
    }

    private var prompt: String {
        switch model.mode {
        case .clips: return "Chercher une copie"
        case .tools: return "Chercher un outil"
        case .transforms: return "Transformer avant de coller"
        case .snippets: return "Chercher un snippet"
        case .fill: return ""
        }
    }

    private var transforms: some View {
        let items = model.transforms
        return Group {
            if items.isEmpty { message("Aucune transformation", "Essaie un autre mot, par exemple « compact » ou « snake ».") } else {
                HStack(spacing: 0) {
                    list(items) { index, transform in
                        PickRow(symbol: transform.symbol, title: transform.name, number: index + 1, isSelected: index == model.selection)
                    }
                    Divider()
                    if items.indices.contains(model.selection), let source = model.source { TransformPreview(transform: items[model.selection], source: source) }
                    else { Color.clear }
                }
            }
        }
    }

    private var snippets: some View {
        let items = model.snippets
        return VStack(spacing: 0) {
            LockBanner(history: history)
            if items.isEmpty {
                message(history.snippets.isEmpty ? "Aucun snippet" : "Aucun résultat",
                        history.snippets.isEmpty ? "Appuie sur ⌘N pour en écrire un, ou sur ⌘S depuis une copie." : "Essaie un autre mot.")
            } else {
                HStack(spacing: 0) {
                    list(items) { index, snippet in SnippetRow(snippet: snippet, isSelected: index == model.selection, number: index + 1) }
                    Divider()
                    if items.indices.contains(model.selection) {
                        let snippet = items[model.selection]
                        CodeEditor(text: .constant(snippet.text), isEditable: false, highlights: snippet.fieldRanges, label: "Aperçu")
                    } else { Color.clear }
                }
            }
        }
    }

    private var clips: some View {
        let items = model.clips
        return VStack(spacing: 0) {
            LockBanner(history: history)
            FilterBar(filter: $model.filter).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 7)
            if items.isEmpty {
                message(history.items.isEmpty ? "L'historique est vide" : "Aucun résultat",
                        history.items.isEmpty ? "Copie un texte ou une image, puis rouvre ce panneau." : "Essaie un autre mot ou un autre filtre.")
            } else {
                HStack(spacing: 0) {
                    list(items) { index, item in
                        ClipRow(item: item, isSelected: index == model.selection, number: index + 1, rank: series.series.rank(of: item.id), history: history)
                    }
                    Divider()
                    if items.indices.contains(model.selection) {
                        ClipPreview(item: items[model.selection], history: history, clipboard: model.app.clipboard)
                    } else { Color.clear }
                }
            }
        }
    }

    private var tools: some View {
        let items = model.tools
        return Group {
            if items.isEmpty { message("Aucun outil", "Essaie un autre mot, par exemple « json » ou « date ».") } else {
                HStack(spacing: 0) {
                    list(items) { index, tool in
                        ToolRow(tool: tool, isSelected: index == model.selection, isSuggested: model.query.isEmpty && tool.id == model.suggestedToolID)
                    }
                    Divider()
                    if items.indices.contains(model.selection) { about(items[model.selection]) } else { Color.clear }
                }
            }
        }
    }

    private func list<Item: Identifiable, Row: View>(_ items: [Item], @ViewBuilder row: @escaping (Int, Item) -> Row) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        // L'identité vient de l'élément. Avec la position, SwiftUI garderait l'ancienne ligne après une recherche.
                        row(index, item)
                            .onTapGesture(count: 2) { perform(.activate(index, plain: false)) }
                            .simultaneousGesture(TapGesture().onEnded { model.selection = index })
                    }
                }.padding(8)
            }
            .onChange(of: model.selection) { if items.indices.contains(model.selection) { proxy.scrollTo(items[model.selection].id) } }
        }
        .frame(width: 350)
    }

    private func about(_ tool: Tool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: tool.symbol).font(.system(size: 28)).foregroundStyle(Theme.accentText).frame(height: 36)
            Text(tool.name).font(.title2.weight(.semibold))
            Text(tool.summary).foregroundStyle(.secondary)
            if tool.id == model.suggestedToolID {
                Label("Ta dernière copie sera chargée.", systemImage: "clipboard").font(.callout).foregroundStyle(Theme.accentText).padding(.top, 4)
            }
            Spacer()
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if model.mode == .clips {
                hint("↩", preferences.pastesDirectly && ClipboardService.canPaste ? "Coller" : "Copier")
                let item = model.clips.indices.contains(model.selection) ? model.clips[model.selection] : nil
                if item?.kind == .image { if item?.workingText != nil { hint("⇧↩", "Texte de l'image") } } else { hint("⇧↩", "Texte brut") }
                if item?.workingText != nil, item?.kind != .files { hint("⌘K", "Transformer") }
                hint("⌥↩", "Série")
                hint("⌘P", "Épingler")
                if let item, let tool = item.toolID.flatMap(ToolCatalog.tool) { hint("⌘O", tool.name) }
            } else if model.mode == .transforms {
                hint("↩", preferences.pastesDirectly && ClipboardService.canPaste ? "Coller le résultat" : "Copier le résultat")
            } else if model.mode == .snippets {
                let fields = model.snippets.indices.contains(model.selection) ? model.snippets[model.selection].fields : []
                hint("↩", !fields.isEmpty ? "Remplir" : preferences.pastesDirectly && ClipboardService.canPaste ? "Coller" : "Copier")
                hint("⌘E", "Modifier")
                hint("⌘N", "Nouveau")
            } else if model.mode == .fill {
                hint("⇥", "Champ suivant")
                hint("↩", preferences.pastesDirectly && ClipboardService.canPaste ? "Coller" : "Copier")
            } else {
                hint("↩", "Ouvrir")
            }
            Spacer()
            if !PanelModel.Mode.tabs.contains(model.mode) { hint("Échap", "Retour") }
            else { hint("⇥", model.mode == .clips ? "Snippets" : model.mode == .snippets ? "Outils" : "Copies") }
        }
        .padding(.horizontal, 16).frame(height: 36)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 5) { KeyCap(text: key); Text(text).lineLimit(1) }.font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
    }
}

/// Montre le résultat avant de le coller. Un secret reste masqué.
struct TransformPreview: View {
    let transform: Transform
    let source: ClipItem
    @State private var result: Result<String, Error>?

    var body: some View {
        Group {
            if source.isSecret {
                Label("Aperçu masqué : ce texte ressemble à un secret.", systemImage: "lock.fill").foregroundStyle(.secondary).padding(24)
            } else {
                switch result {
                case .success(let text): CodeEditor(text: .constant(String(text.prefix(60_000))), syntax: transform.syntax, isEditable: false, label: "Résultat")
                case .failure(let error): Banner(text: error.localizedDescription, tone: .bad).frame(maxHeight: .infinity, alignment: .top)
                case nil: Color.clear
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: transform.id) {
            guard let text = source.workingText, !source.isSecret else { return }
            let apply = transform.apply
            let outcome = await Task.detached(priority: .userInitiated) { Result { try apply(text) } }.value
            if !Task.isCancelled { result = outcome }
        }
    }
}

struct PickRow: View {
    let symbol: String
    let title: String
    let number: Int
    let isSelected: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 26, height: 26)
                .background(.primary.opacity(isSelected ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 6))
            Text(title).font(.system(size: 13))
            Spacer()
            if number <= 9 { Text("⌘\(number)").font(.system(size: 10.5, weight: .medium, design: .rounded)).opacity(isSelected ? 0.8 : 0.5) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
        .background(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

struct ToolRow: View {
    let tool: Tool
    let isSelected: Bool
    var isSuggested = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: tool.symbol).font(.system(size: 13, weight: .medium)).frame(width: 26, height: 26)
                .background(.primary.opacity(isSelected ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 6))
            Text(tool.name).font(.system(size: 13))
            Spacer()
            Text(isSuggested ? "Dernière copie" : tool.category.rawValue).font(.system(size: 11)).opacity(isSelected ? 0.8 : 0.6)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
        .background(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
