import AppKit
import DevoxCore
import SwiftUI
import UniformTypeIdentifiers

struct ToolView: View {
    @ObservedObject var session: ToolSession
    let model: AppModel
    @ObservedObject private var preferences = Preferences.shared

    private var tool: Tool { session.tool }
    /// Un token collé dans une commande cURL se retrouve dans le code produit.
    private var isSensitive: Bool { tool.isSensitive || SecretDetector.containsSecret(session.input) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(tool.summary).foregroundStyle(.secondary)
                if !tool.options.isEmpty { OptionsBar(options: tool.options, values: $session.options) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            switch tool.interface {
            case .transform(let syntax):
                HSplitView {
                    InputPane(title: "Entrée", text: $session.input, syntax: syntax).frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
                    output.frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                }
            case .generator: output
            case .diff: DiffView(session: session)
            case .regex: RegexView(session: session, model: model)
            }
        }
        .navigationTitle(tool.name)
        .navigationSubtitle(tool.category.rawValue)
        .toolbar {
            if case .generator = tool.interface {
                Button { session.schedule() } label: { Label("Générer", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").help("Générer à nouveau (⌘R)")
            } else {
                Button { session.loadSample() } label: { Label("Exemple", systemImage: "text.badge.plus") }.help("Charger un exemple")
                Button { session.clear() } label: { Label("Effacer", systemImage: "xmark.circle") }.help("Effacer la saisie")
            }
            let isFavorite = preferences.favorites.contains(tool.id)
            Button { preferences.toggleFavorite(tool.id) } label: { Label("Favori", systemImage: isFavorite ? "star.fill" : "star") }
                .help(isFavorite ? "Retirer des favoris" : "Ajouter aux favoris")
        }
    }

    private var output: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Résultat") {
                if case .transform(let syntax)? = Optional(tool.interface), case .text(let text, _)? = session.result?.body, syntax == .plain, !text.isEmpty {
                    Button { session.input = text } label: { Image(systemName: "arrow.left").frame(width: 16) }
                        .help("Reprendre le résultat comme entrée").accessibilityLabel("Reprendre le résultat comme entrée")
                }
                if case .image(let data)? = session.result?.body {
                    Button { save(data) } label: { Label("Enregistrer", systemImage: "square.and.arrow.down") }
                    CopyButton(title: "Copier") { model.clipboard.copy(image: data) }
                } else if let text = session.result?.copyText, !text.isEmpty {
                    CopyButton(title: "Copier") { model.clipboard.copy(text, sensitive: isSensitive) }.keyboardShortcut("c", modifiers: [.command, .shift])
                }
            }
            if let error = session.error { Banner(text: error, tone: .bad) }
            Group {
                switch session.result?.body {
                case .text(let text, let syntax): CodeEditor(text: .constant(text), syntax: syntax, isEditable: false, label: "Résultat")
                case .rows(let rows): RowsView(rows: rows, swatch: session.result?.swatch) { model.clipboard.copy($0, sensitive: isSensitive) }
                case .image(let data):
                    if let image = NSImage(data: data) {
                        Image(nsImage: image).interpolation(.none).resizable().aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 320, maxHeight: 320).clipShape(RoundedRectangle(cornerRadius: 10)).padding(24)
                    }
                case nil:
                    if session.error == nil {
                        VStack(spacing: 10) {
                            Text("Colle un texte à gauche.").foregroundStyle(.secondary)
                            Button("Charger un exemple") { session.loadSample() }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let note = session.result?.note {
                Divider()
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 7)
            }
        }
        .background(Theme.editor.opacity(0.45))
    }

    private func save(_ data: Data) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "qr-code.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url) } catch { NSAlert(error: error).runModal() }
    }
}

struct PaneHeader<Actions: View>: View {
    let title: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            actions
        }
        .controlSize(.small).padding(.horizontal, 14).frame(height: 36)
    }
}

struct InputPane: View {
    let title: String
    @Binding var text: String
    var syntax: Syntax = .plain
    var highlights: [NSRange] = []

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: title) {
                Button { open() } label: { Image(systemName: "folder").frame(width: 16) }.help("Ouvrir un fichier").accessibilityLabel("Ouvrir un fichier")
                Button { if let clip = NSPasteboard.general.string(forType: .string) { text = clip } } label: { Label("Coller", systemImage: "clipboard") }
            }
            CodeEditor(text: $text, syntax: syntax, highlights: highlights, label: title)
        }
        .background(Theme.editor)
    }

    private func open() {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let alert = NSAlert()
        alert.messageText = "Impossible d'ouvrir ce fichier"
        if size > 20_000_000 {
            alert.informativeText = "Il dépasse 20 Mo."
        } else if let content = try? String(contentsOf: url, encoding: .utf8) {
            text = content
            return
        } else {
            alert.informativeText = "Ce n'est pas un fichier texte en UTF-8."
        }
        alert.runModal()
    }
}

struct RowsView: View {
    let rows: [ResultRow]
    var swatch: RGBAColor?
    let copy: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let swatch {
                    RoundedRectangle(cornerRadius: 10).fill(Color(.sRGB, red: swatch.red, green: swatch.green, blue: swatch.blue, opacity: swatch.alpha))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15))).frame(height: 84).padding(14)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().padding(.leading, 14) }
                    HStack(alignment: .top, spacing: 12) {
                        Text(row.label).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 132, alignment: .leading).padding(.top, 1)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let symbol = row.tone.symbol { Image(systemName: symbol).font(.system(size: 11)) }
                            Text(row.value).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled)
                        }
                        .foregroundStyle(row.tone.color ?? .primary).frame(maxWidth: .infinity, alignment: .leading)
                        CopyButton { copy(row.value) }.buttonStyle(.borderless).controlSize(.small)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                }
            }
        }
    }
}

struct OptionsBar: View {
    let options: [ToolOption]
    @Binding var values: OptionValues

    var body: some View {
        FlowLayout(spacing: 20, lineSpacing: 10) {
            ForEach(options.filter { option in option.condition.map { $0.values.contains(values[$0.option]) } ?? true }) { control($0) }
        }
    }

    private func binding(_ id: String) -> Binding<String> { Binding(get: { values[id] }, set: { values[id] = $0 }) }

    @ViewBuilder private func control(_ option: ToolOption) -> some View {
        switch option.kind {
        case .choice(let choices):
            HStack(spacing: 8) {
                caption(option.label)
                Picker(option.label, selection: binding(option.id)) { ForEach(choices) { Text($0.label).tag($0.id) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        case .toggle:
            Toggle(option.label, isOn: Binding(get: { values[option.id] == "true" }, set: { values[option.id] = $0 ? "true" : "false" }))
                .toggleStyle(.checkbox)
        case .number(let range): NumberControl(label: option.label, range: range, text: binding(option.id))
        case .text(let placeholder):
            HStack(spacing: 8) {
                caption(option.label)
                TextField(option.label, text: binding(option.id), prompt: Text(placeholder)).labelsHidden()
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced)).frame(width: 110)
            }
        }
    }

    private func caption(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(.secondary) }
}

private struct NumberControl: View {
    let label: String
    let range: ClosedRange<Int>
    @Binding var text: String

    private var number: Binding<Int> {
        Binding(get: { Int(text) ?? range.lowerBound }, set: { text = String(min(max($0, range.lowerBound), range.upperBound)) })
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(number.wrappedValue) }, set: { number.wrappedValue = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound)).frame(width: 110).accessibilityLabel(label)
            TextField(label, value: number, format: .number.grouping(.never)).labelsHidden().textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 46)
            Stepper(label, value: number, in: range).labelsHidden()
        }
    }
}
