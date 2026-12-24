import DevoxCore
import SwiftUI

struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var preferences = Preferences.shared

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 280)
        } detail: {
            switch model.destination {
            case .tool(let id):
                if let tool = ToolCatalog.tool(id) { ToolView(session: model.session(tool), model: model).id(id) }
            case .snippets: SnippetsView(model: model, history: model.clipboard.history)
            default: HistoryView(model: model, history: model.clipboard.history)
            }
        }
        .tint(Theme.control)
        .frame(minWidth: 860, minHeight: 540)
    }

    private var sidebar: some View {
        List(selection: $model.destination) {
            if model.sidebarQuery.isEmpty {
                Label("Historique", systemImage: "clipboard").tag(AppModel.Destination.history)
                Label("Snippets", systemImage: "text.badge.star").tag(AppModel.Destination.snippets)
                let favorites = preferences.favorites.compactMap(ToolCatalog.tool)
                if !favorites.isEmpty { Section("Favoris") { rows(favorites) } }
                ForEach(Tool.Category.allCases) { category in
                    let tools = ToolCatalog.all.filter { $0.category == category && !preferences.favorites.contains($0.id) }
                    if !tools.isEmpty { Section(category.rawValue) { rows(tools) } }
                }
            } else {
                let found = ToolCatalog.all.filter { $0.matches(model.sidebarQuery) }
                rows(found)
                if found.isEmpty { Text("Aucun outil").foregroundStyle(.secondary) }
            }
        }
        .tint(Theme.accentText)
        .searchable(text: $model.sidebarQuery, placement: .sidebar, prompt: "Chercher un outil")
        .onSubmit(of: .search) {
            if let first = ToolCatalog.all.first(where: { $0.matches(model.sidebarQuery) }) { model.destination = .tool(first.id) }
        }
    }

    private func rows(_ tools: [Tool]) -> some View {
        ForEach(tools) { tool in
            Label(tool.name, systemImage: tool.symbol).tag(AppModel.Destination.tool(tool.id))
                .contextMenu {
                    Button(preferences.favorites.contains(tool.id) ? "Retirer des favoris" : "Ajouter aux favoris") { preferences.toggleFavorite(tool.id) }
                }
        }
    }
}
