import AppKit
import Combine
import DevoxCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let model = AppModel()
    private lazy var panel = PanelController(app: model)
    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.showWindow = { [weak self] in self?.showMainWindow() }
        model.showSettings = { [weak self] in self?.showSettings() }
        NSApp.mainMenu = makeMainMenu()
        NSApp.servicesProvider = self
        makeStatusItem()
        model.clipboard.start()

        let preferences = Preferences.shared
        preferences.$historyShortcut.sink { [weak self] in self?.register(1, $0) { self?.panel.toggle(.clips) } }.store(in: &subscriptions)
        preferences.$toolsShortcut.sink { [weak self] in self?.register(2, $0) { self?.panel.toggle(.tools) } }.store(in: &subscriptions)
        preferences.$seriesShortcut.sink { [weak self] in self?.register(3, $0) { self?.model.series.toggleCollecting() } }.store(in: &subscriptions)
        preferences.$nextShortcut.sink { [weak self] in self?.register(4, $0) { self?.model.series.pasteNext() } }.store(in: &subscriptions)
        model.series.$series.sink { [weak self] in self?.showSeries($0) }.store(in: &subscriptions)
        preferences.$appearance.sink {
            NSApp.appearance = $0 == "dark" ? NSAppearance(named: .darkAqua) : $0 == "light" ? NSAppearance(named: .aqua) : nil
        }.store(in: &subscriptions)
        preferences.$isPaused.sink { [weak self] in self?.statusItem.button?.appearsDisabled = $0 }.store(in: &subscriptions)

        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            showMainWindow()
        }
    }

    private func register(_ id: UInt32, _ combo: KeyCombo, _ action: @escaping () -> Void) {
        let accepted = HotKeyCenter.shared.register(id: id, combo: combo, action: action)
        guard !accepted else { return }
        // Reporté : cette fonction s'exécute pendant une mise à jour de l'interface.
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Le raccourci \(combo.label) est déjà pris"
            alert.informativeText = "Choisis-en un autre dans les réglages de Devox."
            alert.runModal()
        }
    }

    /// Affiche dans la barre de menus le nombre de copies à coller.
    private func showSeries(_ series: PasteSeries) {
        statusItem.length = series.isActive ? NSStatusItem.variableLength : NSStatusItem.squareLength
        statusItem.button?.imagePosition = series.isActive ? .imageLeading : .imageOnly
        statusItem.button?.title = series.isActive ? "\(series.remaining)" : ""
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return false
    }

    // MARK: Service système « Ouvrir dans Devox »

    @objc func openInDevox(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = pasteboard.string(forType: .string) else { error.pointee = "Aucun texte sélectionné."; return }
        model.open(toolID: ContentDetector.toolID(for: text) ?? "stats", text: text)
    }

    // MARK: Barre de menus

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: "curlybraces", accessibilityDescription: "Devox")
        button.image?.isTemplate = true
        button.toolTip = "Devox"
        button.target = self
        button.action = #selector(statusClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else { panel.toggle(.clips); return }
        let menu = NSMenu()
        menu.addItem(item("Historique", #selector(openHistoryPanel)))
        menu.addItem(item("Outils", #selector(openToolsPanel)))
        menu.addItem(item("Ouvrir la fenêtre", #selector(openWindow)))
        menu.addItem(.separator())
        let series = model.series.series
        menu.addItem(item(series.isCollecting ? "Finir la série" : "Commencer une série", #selector(toggleSeries)))
        if series.isActive { menu.addItem(item("Abandonner la série", #selector(clearSeries))) }
        menu.addItem(.separator())
        menu.addItem(item("Mettre en pause", #selector(togglePause)))
        menu.addItem(item("Réglages…", #selector(openSettings), ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quitter Devox", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        // Sans cette ligne, le clic gauche ouvrirait aussi le menu.
        statusItem.menu = nil
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(togglePause) { menuItem.state = Preferences.shared.isPaused ? .on : .off }
        return true
    }

    @objc private func openHistoryPanel() { panel.show(.clips) }
    @objc private func openToolsPanel() { panel.show(.tools) }
    @objc private func toggleSeries() { model.series.toggleCollecting() }
    @objc private func clearSeries() { model.series.clear() }
    @objc private func openWindow() { showMainWindow() }
    @objc private func openSettings() { showSettings() }
    @objc private func togglePause() { Preferences.shared.isPaused.toggle() }

    // MARK: Fenêtres

    private func present(_ window: NSWindow) {
        // Devox n'apparaît dans le Dock que si une de ses fenêtres est ouverte.
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showMainWindow() {
        if mainWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Devox"
            window.toolbarStyle = .unified
            window.contentViewController = NSHostingController(rootView: MainView(model: model))
            window.setContentSize(NSSize(width: 1080, height: 680))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("main")
            mainWindow = window
        }
        present(mainWindow!)
    }

    private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "Réglages de Devox"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        present(settingsWindow!)
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let others = [mainWindow, settingsWindow].compactMap { $0 }.filter { $0 !== closing && ($0.isVisible || $0.isMiniaturized) }
        if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Menu principal

    /// Sans menu Édition, ⌘C et ⌘V ne marchent dans aucun champ de texte.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
            if title == "Fenêtre" { NSApp.windowsMenu = menu }
        }
        func system(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        let find = system("Rechercher…", #selector(NSTextView.performFindPanelAction(_:)), "f")
        find.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        submenu("Devox", [
            system("À propos de Devox", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), .separator(),
            item("Réglages…", #selector(openSettings), ","), .separator(),
            system("Masquer Devox", #selector(NSApplication.hide(_:)), "h"), system("Quitter Devox", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("Édition", [
            system("Annuler", Selector(("undo:")), "z"), system("Rétablir", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            system("Couper", #selector(NSText.cut(_:)), "x"), system("Copier", #selector(NSText.copy(_:)), "c"),
            system("Coller", #selector(NSText.paste(_:)), "v"), system("Tout sélectionner", #selector(NSText.selectAll(_:)), "a"), .separator(), find,
        ])
        submenu("Fenêtre", [
            system("Fermer", #selector(NSWindow.performClose(_:)), "w"), system("Placer dans le Dock", #selector(NSWindow.performMiniaturize(_:)), "m"),
            system("Plein écran", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]), .separator(),
            item("Fenêtre principale", #selector(openWindow), "0"), item("Panneau des copies", #selector(openHistoryPanel), "1"),
            item("Panneau des outils", #selector(openToolsPanel), "2"),
        ])
        return main
    }
}
