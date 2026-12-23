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
    let perform: (PanelController.Action) -> Void
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                TextField(model.mode == .clips ? "Chercher une copie" : "Chercher un outil", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 18)).focused($isSearching)
                Picker("Mode", selection: $model.mode) {
                    Text("Copies").tag(PanelModel.Mode.clips)
                    Text("Outils").tag(PanelModel.Mode.tools)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(.horizontal, 18).frame(height: 56)
            Divider()
            if model.mode == .clips { clips } else { tools }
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

    private var clips: some View {
        let items = model.clips
        return VStack(spacing: 0) {
            FilterBar(filter: $model.filter).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 7)
            if items.isEmpty {
                message(history.items.isEmpty ? "L'historique est vide" : "Aucun résultat",
                        history.items.isEmpty ? "Copie un texte ou une image, puis rouvre ce panneau." : "Essaie un autre mot ou un autre filtre.")
            } else {
                HStack(spacing: 0) {
                    list(items) { index, item in
                        ClipRow(item: item, isSelected: index == model.selection, number: index + 1, history: history)
                    }
                    Divider()
                    if items.indices.contains(model.selection) {
                        ClipPreview(item: items[model.selection], history: history)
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
                        row(index, item).id(index)
                            .onTapGesture(count: 2) { perform(.activate(index, plain: false)) }
                            .simultaneousGesture(TapGesture().onEnded { model.selection = index })
                    }
                }.padding(8)
            }
            .onChange(of: model.selection) { proxy.scrollTo(model.selection) }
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
                hint("⇧↩", "Sans mise en forme")
                hint("⌘P", "Épingler")
                hint("⌘⌫", "Supprimer")
                if let item = model.clips.indices.contains(model.selection) ? model.clips[model.selection] : nil,
                   let tool = item.toolID.flatMap(ToolCatalog.tool) { hint("⌘O", "Ouvrir dans \(tool.name)") }
            } else {
                hint("↩", "Ouvrir")
            }
            Spacer()
            hint("⇥", model.mode == .clips ? "Outils" : "Copies")
        }
        .padding(.horizontal, 16).frame(height: 36)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 5) { KeyCap(text: key); Text(text).lineLimit(1) }.font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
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
