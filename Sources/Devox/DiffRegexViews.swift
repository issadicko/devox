import DevoxCore
import SwiftUI

struct DiffView: View {
    @ObservedObject var session: ToolSession

    var body: some View {
        VSplitView {
            HSplitView {
                InputPane(title: "Avant", text: $session.input).frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
                InputPane(title: "Après", text: $session.secondInput).frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minHeight: 140, idealHeight: 220)
            VStack(spacing: 0) {
                PaneHeader(title: summary) { Toggle("Ignorer les espaces", isOn: $session.ignoresWhitespace).toggleStyle(.checkbox) }
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(session.diff) { row($0) } }.padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity).background(Theme.editor.opacity(0.45))
        }
    }

    private var summary: String {
        let added = session.diff.filter { $0.kind == .added }.count, removed = session.diff.filter { $0.kind == .removed }.count
        if session.diff.isEmpty { return "Différences" }
        return added + removed == 0 ? "Aucune différence" : "+\(added)  −\(removed)"
    }

    private func row(_ line: DiffTool.Line) -> some View {
        let color: Color? = line.kind == .added ? Theme.good : line.kind == .removed ? Theme.bad : nil
        return HStack(alignment: .top, spacing: 8) {
            Text(line.oldNumber.map(String.init) ?? "").frame(width: 38, alignment: .trailing).foregroundStyle(.tertiary)
            Text(line.newNumber.map(String.init) ?? "").frame(width: 38, alignment: .trailing).foregroundStyle(.tertiary)
            // Le signe porte l'information sans dépendre de la couleur.
            Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ").foregroundStyle(color ?? .clear)
            Text(line.text.isEmpty ? " " : line.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12, design: .monospaced)).padding(.horizontal, 8).padding(.vertical, 2)
        .background(color?.opacity(0.13) ?? .clear)
    }
}

struct RegexView: View {
    @ObservedObject var session: ToolSession
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    TextField("Expression", text: $session.pattern, prompt: Text(#"Expression, par exemple (\w+)@(\w+)"#))
                        .textFieldStyle(.roundedBorder).font(.system(size: 13.5, design: .monospaced))
                    flag("i", "Ignorer la casse"); flag("m", "^ et $ à chaque ligne"); flag("s", "Le point inclut les retours à la ligne"); flag("x", "Ignorer les espaces de l'expression")
                }
                HStack(spacing: 10) {
                    Toggle("Remplacer par", isOn: $session.replaces).toggleStyle(.checkbox)
                    TextField("Remplacement", text: $session.replacement, prompt: Text("$1, $2")).textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced)).disabled(!session.replaces)
                }
            }
            .padding(14)
            if let error = session.error { Banner(text: error, tone: .bad) }
            Divider()
            HSplitView {
                InputPane(title: "Texte", text: $session.input, highlights: session.report.matches.map(\.range))
                    .frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 0) {
                    if let replaced = session.report.replaced {
                        PaneHeader(title: "Texte remplacé") { CopyButton(title: "Copier") { model.clipboard.copy(replaced) } }
                        CodeEditor(text: .constant(replaced), isEditable: false, label: "Texte remplacé")
                        Divider()
                    }
                    matches
                }
                .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity).background(Theme.editor.opacity(0.45))
            }
        }
    }

    private var matches: some View {
        let report = session.report
        return VStack(spacing: 0) {
            PaneHeader(title: report.isTruncated ? "Les \(report.matches.count) premières correspondances"
                       : "\(report.matches.count) correspondance\(report.matches.count > 1 ? "s" : "")") {
                if !report.matches.isEmpty { CopyButton(title: "Copier") { model.clipboard.copy(report.matches.map(\.text).joined(separator: "\n")) } }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(report.matches) { match in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(match.text.isEmpty ? "(vide)" : match.text).textSelection(.enabled)
                                Spacer()
                                Text("position \(match.range.location)").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            ForEach(Array(match.groups.enumerated()), id: \.offset) { index, group in
                                Text("$\(index + 1)  \(group ?? "absent")").foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 12, design: .monospaced)).padding(.horizontal, 14).padding(.vertical, 8)
                        Divider().padding(.leading, 14)
                    }
                }
            }
        }
    }

    private func flag(_ flag: Character, _ help: String) -> some View {
        Toggle(String(flag), isOn: Binding(get: { session.flags.contains(flag) },
                                           set: { if $0 { session.flags.insert(flag) } else { session.flags.remove(flag) } }))
            .toggleStyle(.checkbox).font(.system(size: 13, design: .monospaced)).help(help).accessibilityLabel(help)
    }
}
