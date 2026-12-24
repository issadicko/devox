import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences = Preferences.shared
    let model: AppModel
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var canPaste = ClipboardService.canPaste

    var body: some View {
        TabView {
            general.tabItem { Label("Général", systemImage: "gearshape") }
            history.tabItem { Label("Historique", systemImage: "clipboard") }
            privacy.tabItem { Label("Confidentialité", systemImage: "hand.raised") }
        }
        .tint(Theme.control)
        .padding(.top, 12)
        .frame(width: 520, height: 620)
    }

    private var general: some View {
        Form {
            Section("Raccourcis") {
                LabeledContent("Ouvrir l'historique") { ShortcutRecorder(combo: $preferences.historyShortcut) }
                LabeledContent("Ouvrir les outils") { ShortcutRecorder(combo: $preferences.toolsShortcut) }
                LabeledContent("Commencer ou finir une série") { ShortcutRecorder(combo: $preferences.seriesShortcut) }
                LabeledContent("Coller la copie suivante") { ShortcutRecorder(combo: $preferences.nextShortcut) }
                let combos = [preferences.historyShortcut, preferences.toolsShortcut, preferences.seriesShortcut, preferences.nextShortcut]
                if Set(combos.map(\.label)).count < combos.count {
                    Text("Deux raccourcis sont identiques. Un seul des deux marchera.").foregroundStyle(Theme.bad)
                }
            }
            Section("Collage") {
                Toggle("Coller directement dans l'app active", isOn: $preferences.pastesDirectly)
                if preferences.pastesDirectly {
                    LabeledContent {
                        if !canPaste { Button("Autoriser…") { ClipboardService.requestPastePermission() } }
                    } label: {
                        Label(canPaste ? "Autorisation Accessibilité accordée" : "Sans l'autorisation Accessibilité, Devox copie et tu colles avec ⌘V.",
                              systemImage: canPaste ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(canPaste ? Theme.good : Theme.accentText)
                    }
                }
            }
            Section("Apparence") {
                Picker("Thème", selection: $preferences.appearance) {
                    Text("Système").tag("system"); Text("Clair").tag("light"); Text("Sombre").tag("dark")
                }
            }
            Section("Démarrage") {
                Toggle("Ouvrir Devox à l'ouverture de session", isOn: Binding(get: { opensAtLogin }, set: setLogin))
                if let loginError { Text(loginError).foregroundStyle(Theme.bad) }
            }
        }
        .formStyle(.grouped)
        // macOS ne prévient pas quand l'autorisation change.
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in canPaste = ClipboardService.canPaste }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = "macOS a refusé : \(error.localizedDescription)" }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    private var history: some View {
        Form {
            Section {
                Picker("Garder au maximum", selection: $preferences.maxItems) {
                    ForEach([100, 250, 500, 1000, 2000], id: \.self) { Text("\($0) éléments").tag($0) }
                }
                Picker("Supprimer après", selection: $preferences.maxAgeDays) {
                    Text("1 jour").tag(1); Text("7 jours").tag(7); Text("30 jours").tag(30); Text("90 jours").tag(90); Text("Jamais").tag(0)
                }
            } footer: { Text("Les éléments épinglés échappent à ces deux limites.").foregroundStyle(.secondary) }
            Section {
                Toggle("Lire le texte des images copiées", isOn: $preferences.readsImages)
            } footer: { Text("La lecture se fait sur ce Mac. Tu peux ensuite chercher une capture d'écran par son contenu.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }

    private var privacy: some View {
        Form {
            Section {
                Toggle("Mettre l'enregistrement en pause", isOn: $preferences.isPaused)
            } footer: {
                Text("L'historique reste sur ce Mac, dans un fichier chiffré. La clé est dans ton Trousseau. Les clés d'API, tokens et mots de passe que Devox reconnaît restent en mémoire et ne sont jamais écrits.")
                    .foregroundStyle(.secondary)
            }
            Section("Apps ignorées") {
                ForEach(preferences.excludedApps, id: \.self) { id in
                    HStack {
                        if let icon = IconCache.app(id) { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                        Text(name(id))
                        Spacer()
                        Button { preferences.excludedApps.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Retirer").accessibilityLabel("Retirer \(name(id))")
                    }
                }
                Button("Ajouter une app…", action: addApp)
            }
        }
        .formStyle(.grouped)
    }

    private func name(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if !preferences.excludedApps.contains(id) { preferences.excludedApps.append(id) }
    }
}

struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo
    @State private var monitor: Any?

    var body: some View {
        Button { monitor == nil ? start() : stop() } label: {
            Text(monitor == nil ? combo.label : "Appuie sur les touches…").frame(minWidth: 130)
        }
        .onDisappear(perform: stop)
        .help("Clique, puis tape un raccourci avec ⌘, ⌃ ou ⌥. Échap annule.")
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if event.keyCode == 53 { stop() } else if let new = KeyCombo(event: event) { combo = new; stop() } else { NSSound.beep() }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

