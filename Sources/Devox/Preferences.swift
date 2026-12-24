import Combine
import Foundation

@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let store = UserDefaults.standard

    @Published var maxItems: Int { didSet { store.set(maxItems, forKey: "maxItems") } }
    /// 0 : pas de limite d'âge.
    @Published var maxAgeDays: Int { didSet { store.set(maxAgeDays, forKey: "maxAgeDays") } }
    @Published var excludedApps: [String] { didSet { store.set(excludedApps, forKey: "excludedApps") } }
    @Published var isPaused: Bool { didSet { store.set(isPaused, forKey: "isPaused") } }
    @Published var pastesDirectly: Bool { didSet { store.set(pastesDirectly, forKey: "pastesDirectly") } }
    @Published var readsImages: Bool { didSet { store.set(readsImages, forKey: "readsImages") } }
    /// « system », « light » ou « dark ».
    @Published var appearance: String { didSet { store.set(appearance, forKey: "appearance") } }
    @Published var favorites: [String] { didSet { store.set(favorites, forKey: "favorites") } }
    @Published var historyShortcut: KeyCombo { didSet { save(historyShortcut, "historyShortcut") } }
    @Published var toolsShortcut: KeyCombo { didSet { save(toolsShortcut, "toolsShortcut") } }

    @Published var seriesShortcut: KeyCombo { didSet { save(seriesShortcut, "seriesShortcut") } }
    @Published var nextShortcut: KeyCombo { didSet { save(nextShortcut, "nextShortcut") } }

    private init() {
        store.register(defaults: [
            "appearance": "system", "readsImages": true, "maxItems": 500, "maxAgeDays": 30, "pastesDirectly": true, "favorites": ["json", "uuid", "password"],
            // Les gestionnaires de mots de passe marquent leurs copies comme confidentielles. Cette liste couvre ceux qui l'oublient.
            "excludedApps": ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
                             "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.dashlane.dashlanephonefinal", "com.lastpass.LastPass"],
        ])
        maxItems = store.integer(forKey: "maxItems")
        maxAgeDays = store.integer(forKey: "maxAgeDays")
        excludedApps = store.stringArray(forKey: "excludedApps") ?? []
        isPaused = store.bool(forKey: "isPaused")
        pastesDirectly = store.bool(forKey: "pastesDirectly")
        readsImages = store.bool(forKey: "readsImages")
        appearance = store.string(forKey: "appearance") ?? "system"
        favorites = store.stringArray(forKey: "favorites") ?? []
        func combo(_ key: String, _ fallback: KeyCombo) -> KeyCombo {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? fallback
        }
        historyShortcut = combo("historyShortcut", .history)
        toolsShortcut = combo("toolsShortcut", .tools)
        seriesShortcut = combo("seriesShortcut", .series)
        nextShortcut = combo("nextShortcut", .next)
    }

    private func save(_ combo: KeyCombo, _ key: String) { store.set(try? JSONEncoder().encode(combo), forKey: key) }

    var maxAge: TimeInterval? { maxAgeDays > 0 ? Double(maxAgeDays) * 86_400 : nil }

    func toggleFavorite(_ id: String) {
        if let index = favorites.firstIndex(of: id) { favorites.remove(at: index) } else { favorites.append(id) }
    }
}
