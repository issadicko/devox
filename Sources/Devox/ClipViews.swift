import AppKit
import DevoxCore
import SwiftUI

@MainActor
enum IconCache {
    private static var icons: [String: NSImage] = [:]
    private static let images = { let cache = NSCache<NSUUID, NSImage>(); cache.countLimit = 40; return cache }()

    static func app(_ bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let icon = icons[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }

    static func image(_ item: ClipItem, _ history: ClipHistory) -> NSImage? {
        if let image = images.object(forKey: item.id as NSUUID) { return image }
        guard let image = history.content(of: item).image.flatMap(NSImage.init(data:)) else { return nil }
        images.setObject(image, forKey: item.id as NSUUID)
        return image
    }
}

extension ClipItem {
    var symbol: String {
        if isSecret { return "lock.fill" }
        switch kind {
        case .text: return toolID.flatMap { ToolCatalog.tool($0)?.symbol } ?? "text.alignleft"
        case .link: return "link"
        case .color: return "paintpalette"
        case .image: return "photo"
        case .files: return "doc"
        }
    }
    var kindName: String {
        if isSecret { return "Secret" }
        switch kind {
        case .text: return toolID.flatMap { ToolCatalog.tool($0)?.name } ?? "Texte"
        case .link: return "Lien"
        case .color: return "Couleur"
        case .image: return "Image"
        case .files: return "Fichiers"
        }
    }
    var swatch: Color? {
        guard kind == .color, let color = RGBAColor(text) else { return nil }
        return Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
    var syntax: Syntax {
        guard let toolID, case .transform(let syntax)? = ToolCatalog.tool(toolID)?.interface else { return .plain }
        return syntax
    }
}

func shortAge(_ date: Date, now: Date = Date()) -> String {
    let seconds = now.timeIntervalSince(date)
    switch seconds {
    case ..<60: return "à l'instant"
    case ..<3600: return "\(Int(seconds / 60)) min"
    case ..<86_400: return "\(Int(seconds / 3600)) h"
    case ..<604_800: return "\(Int(seconds / 86_400)) j"
    default: return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
    }
}

struct ClipRow: View {
    let item: ClipItem
    let isSelected: Bool
    var number: Int?
    /// Rang dans la série à coller.
    var rank: Int?
    let history: ClipHistory

    var body: some View {
        HStack(spacing: 10) {
            thumbnail.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(1).truncationMode(.tail)
                    .font(item.syntax == .plain && item.kind != .color ? .system(size: 13) : .system(size: 12, design: .monospaced))
                HStack(spacing: 4) {
                    if item.isPinned { Image(systemName: "pin.fill").font(.system(size: 8)) }
                    Text([item.kindName, item.appName, shortAge(item.usedAt)].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                }
                .font(.system(size: 11)).opacity(isSelected ? 0.8 : 0.62)
            }
            Spacer(minLength: 0)
            if let rank {
                Text("\(rank)").font(.system(size: 11, weight: .bold, design: .rounded)).monospacedDigit().frame(minWidth: 20, minHeight: 20)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.onAccent)
                    .background(isSelected ? Theme.onAccent : Theme.accent, in: Capsule()).accessibilityLabel("Numéro \(rank) de la série")
            } else if let number, number <= 9 {
                Text("⌘\(number)").font(.system(size: 10.5, weight: .medium, design: .rounded)).opacity(isSelected ? 0.8 : 0.5)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
        .background(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var thumbnail: some View {
        if let swatch = item.swatch {
            RoundedRectangle(cornerRadius: 6).fill(swatch).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.2)))
        } else if item.kind == .image, let image = IconCache.image(item, history) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: 26, height: 26).clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            Image(systemName: item.symbol).font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .background(.primary.opacity(isSelected ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

struct ClipPreview: View {
    let item: ClipItem
    @ObservedObject var history: ClipHistory
    @ObservedObject var clipboard: ClipboardService
    @State private var isRevealed = false
    private static let limit = 60_000

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if item.isSecret && !isRevealed { secret } else { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            details.padding(.horizontal, 14).padding(.vertical, 9)
        }
        .onChange(of: item.id) { isRevealed = false }
        .task(id: item.id) {
            guard item.kind == .image, item.recognizedText == nil, Preferences.shared.readsImages else { return }
            // Parcourir la liste au clavier ne doit pas lancer une lecture par image survolée.
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { clipboard.readText(in: item) }
        }
    }

    private var secret: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 26)).foregroundStyle(Theme.accentText)
            Text("Ce texte ressemble à un secret.").font(.headline)
            Text("Devox le garde en mémoire, jamais sur le disque. Il disparaît quand tu quittes l'app.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 260)
            Button("Afficher") { isRevealed = true }
        }
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .image:
            VStack(spacing: 0) {
                if let image = IconCache.image(item, history) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: image.size.width, maxHeight: image.size.height).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let text = item.workingText {
                    Divider()
                    CodeEditor(text: .constant(text), isEditable: false, label: "Texte lu dans l'image").frame(height: 120)
                } else if clipboard.reading.contains(item.id) {
                    Text("Lecture du texte…").font(.callout).foregroundStyle(.secondary).padding(.bottom, 10)
                } else if item.recognizedText == nil, !Preferences.shared.readsImages {
                    Button("Lire le texte") { clipboard.readText(in: item) }.padding(.bottom, 10)
                }
            }
        case .color:
            VStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 14).fill(item.swatch ?? .clear)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.15))).frame(width: 150, height: 110)
                Text(item.text).font(.system(size: 15, weight: .medium, design: .monospaced)).textSelection(.enabled)
            }
        case .files:
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(item.text.split(separator: "\n").enumerated()), id: \.offset) { _, path in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: String(path))).resizable().frame(width: 28, height: 28)
                            VStack(alignment: .leading) {
                                Text((String(path) as NSString).lastPathComponent)
                                Text((String(path) as NSString).deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            CodeEditor(text: .constant(String(item.text.prefix(Self.limit))), syntax: item.syntax, isEditable: false, label: "Aperçu")
        }
    }

    private var details: some View {
        HStack(spacing: 8) {
            if let icon = IconCache.app(item.appBundleID) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
            Text(facts).lineLimit(1).help(facts)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
    }

    private var facts: String {
        var parts: [String] = []
        if let app = item.appName { parts.append(app) }
        if item.kind == .image { parts.append(item.text.replacingOccurrences(of: "Image ", with: "")) }
        else if item.kind != .files { parts.append("\(item.text.count.formatted()) caractères") }
        if item.kind != .files { parts.append(ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file)) }
        if item.hasRichText { parts.append("mise en forme") }
        if item.copies > 1 { parts.append("copié \(item.copies) fois") }
        if item.text.count > Self.limit { parts.append("aperçu tronqué") }
        return parts.joined(separator: " · ")
    }
}

struct FilterBar: View {
    @Binding var filter: ClipHistory.Filter
    var body: some View {
        HStack(spacing: 4) {
            ForEach(ClipHistory.Filter.allCases) { option in
                Button { filter = option } label: {
                    Text(option.rawValue).font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .foregroundStyle(filter == option ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .background(filter == option ? AnyShapeStyle(.primary.opacity(0.12)) : AnyShapeStyle(.clear), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(filter == option ? .isSelected : [])
            }
        }
    }
}

/// L'historique dans la fenêtre principale.
struct HistoryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var history: ClipHistory
    @ObservedObject private var preferences = Preferences.shared
    @State private var query = ""
    @State private var filter = ClipHistory.Filter.all
    @State private var selection: UUID?
    @State private var confirmsClear = false

    var body: some View {
        let items = history.search(query, filter: filter)
        let selected = items.first { $0.id == selection } ?? items.first
        VStack(spacing: 0) {
            LockBanner(history: history)
            if let error = history.storageError { Banner(text: error, tone: .bad) }
            if model.clipboard.isAccessDenied {
                Banner(text: "macOS bloque la lecture du presse-papiers. Autorise Devox dans Réglages Système > Confidentialité et sécurité.", tone: .bad)
            }
            if preferences.isPaused { Banner(text: "L'enregistrement est en pause. Les nouvelles copies ne sont pas gardées.", tone: .warning) }
            FilterBar(filter: $filter).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            if items.isEmpty {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(items) { item in
                                ClipRow(item: item, isSelected: item.id == selected?.id, history: history)
                                    .onTapGesture(count: 2) { model.clipboard.restore(item) }
                                    .simultaneousGesture(TapGesture().onEnded { selection = item.id })
                                    .contextMenu { actions(item) }
                            }
                        }.padding(8)
                    }
                    .frame(minWidth: 260, idealWidth: 330, maxWidth: 460)
                    if let selected {
                        VStack(spacing: 0) {
                            HStack {
                                CopyButton(title: "Copier") { model.clipboard.restore(selected) }.fixedSize()
                                Button { history.togglePin(selected.id) } label: {
                                    Label(selected.isPinned ? "Détacher" : "Épingler", systemImage: selected.isPinned ? "pin.slash" : "pin").labelStyle(.iconOnly)
                                }.help(selected.isPinned ? "Détacher" : "Épingler")
                                if let tool = selected.toolID.flatMap(ToolCatalog.tool) {
                                    Button { model.open(toolID: tool.id, text: selected.text) } label: { Label(tool.name, systemImage: tool.symbol).fixedSize() }.help("Ouvrir dans \(tool.name)")
                                }
                                TransformMenu(item: selected, model: model)
                                Spacer()
                                Button(role: .destructive) { history.delete(selected.id) } label: { Label("Supprimer", systemImage: "trash").labelStyle(.iconOnly) }
                                    .help("Supprimer")
                            }.padding(10)
                            Divider()
                            ClipPreview(item: selected, history: history, clipboard: model.clipboard)
                        }
                        .background(Theme.editor.opacity(0.6))
                        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .navigationTitle("Historique")
        .navigationSubtitle("\(history.items.count) élément\(history.items.count > 1 ? "s" : "")")
        .searchable(text: $query, placement: .toolbar, prompt: "Chercher dans l'historique")
        .toolbar {
            Button { preferences.isPaused.toggle() } label: {
                Label(preferences.isPaused ? "Reprendre" : "Mettre en pause", systemImage: preferences.isPaused ? "play.fill" : "pause.fill")
            }.help(preferences.isPaused ? "Reprendre l'enregistrement" : "Mettre l'enregistrement en pause")
            Button { confirmsClear = true } label: { Label("Vider l'historique", systemImage: "trash") }
                .help("Vider l'historique").disabled(history.items.isEmpty)
        }
        .confirmationDialog("Vider l'historique ?", isPresented: $confirmsClear) {
            Button("Garder les épinglés", role: .destructive) { history.clear(includingPinned: false) }
            Button("Tout supprimer", role: .destructive) { history.clear(includingPinned: true) }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Les éléments supprimés ne peuvent pas être récupérés.") }
    }

    @ViewBuilder private func actions(_ item: ClipItem) -> some View {
        Button("Copier") { model.clipboard.restore(item) }
        if item.workingText != nil, item.kind != .files, history.canSaveSnippets { Button("Garder comme snippet") { model.newSnippet(text: item.workingText ?? "") } }
        if item.hasRichText { Button("Copier sans mise en forme") { model.clipboard.restore(item, plainText: true) } }
        if item.kind == .image, let text = item.workingText { Button("Copier le texte de l'image") { model.clipboard.copy(text) } }
        if item.kind == .link, let url = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            Button("Ouvrir le lien") { NSWorkspace.shared.open(url) }
        }
        Button(item.isPinned ? "Détacher" : "Épingler") { history.togglePin(item.id) }
        Divider()
        Button("Supprimer", role: .destructive) { history.delete(item.id) }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "clipboard").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.accentText)
            Text(history.items.isEmpty ? "Copie quelque chose" : "Aucun résultat").font(.title3.weight(.semibold))
            Text(history.items.isEmpty
                 ? "Tes prochaines copies s'affichent ici. Appuie sur \(preferences.historyShortcut.label) dans n'importe quelle app pour les reprendre."
                 : "Essaie un autre mot ou un autre filtre.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
        }
    }
}

/// Explique pourquoi l'ancien historique est illisible et propose une sortie.
struct LockBanner: View {
    @ObservedObject var history: ClipHistory
    @State private var confirmsReset = false

    var body: some View {
        switch history.lock {
        case nil: EmptyView()
        case .denied(let reason):
            banner("Le Trousseau refuse la clé de l'historique. Tes nouvelles copies restent en mémoire. (\(reason))") {
                Button("Réessayer") { history.unlock() }
            }
        case .unreadable:
            banner("La clé de l'historique a disparu. L'ancien historique est illisible et tes nouvelles copies restent en mémoire.") {
                Button("Repartir à zéro…") { confirmsReset = true }
            }
            .confirmationDialog("Effacer l'historique illisible ?", isPresented: $confirmsReset) {
                Button("Effacer et créer une clé", role: .destructive) { history.reset() }
                Button("Annuler", role: .cancel) {}
            } message: { Text("L'ancien historique et les snippets ne pourront plus être récupérés. Les copies faites depuis le lancement sont gardées.") }
        }
    }

    private func banner<Action: View>(_ text: String, @ViewBuilder action: () -> Action) -> some View {
        HStack { Banner(text: text, tone: .bad); action().padding(.trailing, 12) }.background(Theme.bad.opacity(0.1))
    }
}

struct TransformMenu: View {
    let item: ClipItem
    let model: AppModel

    var body: some View {
        if let text = item.workingText, item.kind != .files {
            Menu {
                ForEach(Transform.available(for: text, toolID: item.toolID)) { transform in
                    Button(transform.name) {
                        do { model.clipboard.copy(try transform.apply(text), sensitive: item.isSecret) } catch { NSAlert(error: error).runModal() }
                    }
                }
            } label: { Label("Transformer", systemImage: "wand.and.stars") }
            .fixedSize().help("Copier une version transformée")
        }
    }
}

struct Banner: View {
    let text: String
    let tone: ResultRow.Tone
    var body: some View {
        Label { Text(text).textSelection(.enabled) } icon: { Image(systemName: tone.symbol ?? "info.circle") }
            .font(.callout).foregroundStyle(tone.color ?? .primary)
            .padding(.horizontal, 14).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
            .background((tone.color ?? .primary).opacity(0.1))
    }
}
