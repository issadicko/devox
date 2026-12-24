import AppKit
import Carbon.HIToolbox
import Combine
import DevoxCore
import SwiftUI

@MainActor
final class PanelModel: ObservableObject {
    enum Mode {
        case clips, snippets, tools, transforms, fill
        /// Les modes que Tab parcourt.
        static let tabs: [Mode] = [.clips, .snippets, .tools]
    }

    @Published var mode = Mode.clips { didSet { if mode != oldValue { query = ""; selection = 0 } } }
    @Published var query = "" { didSet { if query != oldValue { selection = 0 } } }
    @Published var filter = ClipHistory.Filter.all { didSet { selection = 0 } }
    @Published var selection = 0
    /// Change à chaque ouverture, pour redonner le focus au champ de recherche.
    @Published var opening = 0

    let app: AppModel
    var history: ClipHistory { app.clipboard.history }
    /// Outil qui correspond au dernier texte copié.
    private(set) var suggestedToolID: String?

    /// Copie en cours de transformation.
    private(set) var source: ClipItem?
    /// Transformations possibles pour `source`, calculées une fois à l'ouverture.
    private var available: [Transform] = []
    private var previous: (query: String, filter: ClipHistory.Filter, selection: Int)?

    /// Snippet en cours de remplissage, et ce que l'utilisateur a saisi.
    private(set) var filling: Snippet?
    @Published var values: [String: String] = [:]

    init(app: AppModel) { self.app = app }

    var snippets: [Snippet] { history.snippets.filter { query.isEmpty || $0.matches(query) } }

    func startFilling(_ snippet: Snippet) {
        filling = snippet
        values = Dictionary(uniqueKeysWithValues: snippet.fields.map { ($0.name, $0.initial) })
        mode = .fill
    }

    func nextTab() {
        guard let index = Mode.tabs.firstIndex(of: mode) else { return }
        mode = Mode.tabs[(index + 1) % Mode.tabs.count]
    }

    func startTransform(_ item: ClipItem) {
        guard let text = item.workingText, item.kind != .files else { NSSound.beep(); return }
        previous = (query, filter, selection)
        source = item
        available = Transform.available(for: text, toolID: item.toolID)
        mode = .transforms
    }

    /// Revient à la liste, sur la même copie.
    func endTransform() {
        mode = .clips
        source = nil
        if let previous { (query, filter) = (previous.query, previous.filter); selection = previous.selection }
        previous = nil
    }

    var transforms: [Transform] { available.filter { query.isEmpty || $0.matches(query) } }

    var clips: [ClipItem] { history.search(query, filter: filter) }
    var tools: [Tool] {
        let found = ToolCatalog.all.filter { query.isEmpty || $0.matches(query) }
        guard query.isEmpty else {
            // Un nom qui commence par la recherche passe devant une simple mention dans la description.
            func rank(_ tool: Tool) -> Int { tool.name.lowercased().hasPrefix(query.lowercased()) ? 0 : 1 }
            return found.filter { rank($0) == 0 } + found.filter { rank($0) == 1 }
        }
        let first = ([suggestedToolID].compactMap { $0 } + Preferences.shared.favorites)
        var seen = Set<String>()
        return (first.compactMap(ToolCatalog.tool) + found).filter { seen.insert($0.id).inserted }
    }
    var count: Int {
        switch mode {
        case .clips: return clips.count
        case .tools: return tools.count
        case .transforms: return transforms.count
        case .snippets: return snippets.count
        case .fill: return 0
        }
    }

    func prepare(_ mode: Mode) {
        self.mode = mode
        source = nil; previous = nil; filling = nil; values = [:]
        query = ""; filter = .all; selection = 0
        suggestedToolID = history.items.first.flatMap(\.toolID)
        opening += 1
    }

    func move(_ delta: Int) {
        guard count > 0 else { return }
        selection = min(max(selection + delta, 0), count - 1)
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Panneau flottant ouvert par raccourci. Il ne prend pas la place de l'app active, donc ⌘V arrive au bon endroit.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let app: AppModel
    private let model: PanelModel
    private let panel: KeyPanel
    private let toast = Toast.shared
    private var monitor: Any?
    static let size = NSSize(width: 800, height: 500)

    init(app: AppModel) {
        self.app = app
        model = PanelModel(app: app)
        panel = KeyPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
                         backing: .buffered, defer: false)
        super.init()
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .utilityWindow
        panel.title = "Devox"
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: PanelView(model: model, history: app.clipboard.history, series: app.series, perform: { [weak self] in self?.perform($0) }))
    }

    enum Action { case activate(Int, plain: Bool), close, settings }

    var isVisible: Bool { panel.isVisible }

    func toggle(_ mode: PanelModel.Mode) {
        if panel.isVisible, model.mode == mode { close() } else { show(mode) }
    }

    func show(_ mode: PanelModel.Mode) {
        model.prepare(mode)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2, y: frame.midY - Self.size.height / 2 + frame.height * 0.08))
        }
        panel.makeKeyAndOrderFront(nil)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    /// Renvoie `true` si le panneau a traité la touche.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        // Une saisie en cours (accent composé, japonais) garde ses touches.
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let command = event.modifierFlags.contains(.command)
        if model.mode == .fill {
            switch Int(event.keyCode) {
            case kVK_Escape: model.mode = .snippets
            case kVK_Return, kVK_ANSI_KeypadEnter: if let snippet = model.filling { paste(snippet, model.values) }
            // Tab passe au champ suivant.
            default: return false
            }
            return true
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            if !model.query.isEmpty { model.query = "" } else if model.mode == .transforms { model.endTransform() } else { close() }
        case kVK_UpArrow: model.move(-1)
        case kVK_DownArrow: model.move(1)
        case kVK_PageUp: model.move(-8)
        case kVK_PageDown: model.move(8)
        case kVK_Tab where model.mode == .transforms: break
        case kVK_Tab: model.nextTab()
        case kVK_Return where event.modifierFlags.contains(.option) && model.mode == .clips:
            if let item = selectedClip { app.series.toggle(item); model.move(1) }
        case kVK_Return, kVK_ANSI_KeypadEnter: perform(.activate(model.selection, plain: event.modifierFlags.contains(.shift)))
        case kVK_Delete where command && model.mode == .clips:
            guard let item = selectedClip else { return true }
            app.clipboard.history.delete(item.id)
            model.selection = min(model.selection, max(model.count - 1, 0))
        default:
            guard command else { return false }
            // Position physique des chiffres : en AZERTY, « 1 » exige Maj.
            let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            if let index = digits.firstIndex(of: Int(event.keyCode)) { perform(.activate(index, plain: false)); return true }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "k" where model.mode == .clips: if let item = selectedClip { model.startTransform(item) }
            case "p" where model.mode == .clips: pinSelected()
            case "o" where model.mode == .clips:
                if let item = selectedClip, let tool = item.toolID { close(); app.open(toolID: tool, text: item.text) }
            case "s" where model.mode == .clips:
                if let item = selectedClip, item.kind != .files, let text = item.workingText { close(); app.newSnippet(text: text) } else { NSSound.beep() }
            case "n" where model.mode == .snippets: close(); app.newSnippet()
            case "e" where model.mode == .snippets:
                if model.snippets.indices.contains(model.selection) { let snippet = model.snippets[model.selection]; close(); app.edit(snippet) }
            case ",": perform(.settings)
            default: return false
            }
        }
        return true
    }

    private var selectedClip: ClipItem? {
        let clips = model.clips
        return clips.indices.contains(model.selection) ? clips[model.selection] : nil
    }

    private func pinSelected() {
        guard let item = selectedClip else { return }
        app.clipboard.history.togglePin(item.id)
        // L'épinglage change l'ordre : la sélection suit l'élément.
        if let index = model.clips.firstIndex(where: { $0.id == item.id }) { model.selection = index }
    }

    private func perform(_ action: Action) {
        switch action {
        case .close: close()
        case .settings: close(); app.showSettings()
        case .activate(let index, let plain):
            if model.mode == .transforms { pasteTransform(index); return }
            if model.mode == .snippets {
                guard model.snippets.indices.contains(index) else { return }
                let snippet = model.snippets[index]
                if snippet.fields.isEmpty { paste(snippet, [:]) } else { model.startFilling(snippet) }
                return
            }
            if model.mode == .tools {
                let tools = model.tools
                guard tools.indices.contains(index) else { return }
                let tool = tools[index]
                close()
                // Le presse-papiers ne remplit l'outil que s'il lui correspond.
                app.open(toolID: tool.id, text: tool.id == model.suggestedToolID ? app.clipboard.history.items.first?.text : nil)
                return
            }
            let clips = model.clips
            guard clips.indices.contains(index) else { return }
            let clip = clips[index]
            if plain, clip.kind == .image {
                // Une image sans texte n'a rien à coller sous cette forme.
                guard let text = clip.workingText else {
                    toast.show(clip.recognizedText == nil ? "Texte pas encore lu" : "Aucun texte dans l'image", symbol: "exclamationmark.circle.fill")
                    return
                }
                app.clipboard.copy(text)
            } else {
                app.clipboard.restore(clip, plainText: plain)
            }
            pasteAndClose()
        }
    }

    private func paste(_ snippet: Snippet, _ values: [String: String]) {
        let text = snippet.render(values, clipboard: app.clipboard.currentText ?? "")
        // Un mot de passe repris par {presse-papiers} reste confidentiel.
        let isSensitive = SecretDetector.containsSecret(text) || snippet.usesClipboard && app.clipboard.isCurrentConcealed
        app.clipboard.copy(text, sensitive: isSensitive, isRecorded: false)
        app.clipboard.history.markUsed(snippet: snippet.id)
        pasteAndClose()
    }

    private func pasteTransform(_ index: Int) {
        let transforms = model.transforms
        guard let source = model.source, let text = source.workingText, transforms.indices.contains(index) else { return }
        do {
            // Le résultat d'un secret reste un secret.
            app.clipboard.copy(try transforms[index].apply(text), sensitive: source.isSecret)
            pasteAndClose()
        } catch { toast.show(error.localizedDescription, symbol: "xmark.circle.fill") }
    }

    private func pasteAndClose() {
        close()
        guard Preferences.shared.pastesDirectly, ClipboardService.canPaste else { toast.show("Copié"); return }
        // Laisse le focus revenir à l'app active.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { ClipboardService.sendPaste() }
    }
}

/// Message bref en bas de l'écran.
@MainActor
final class Toast {
    static let shared = Toast()
    /// Les tests le coupent pour ne rien afficher à l'écran.
    var isEnabled = true
    private var panel: NSPanel?
    private var task: Task<Void, Never>?

    func show(_ text: String, symbol: String = "checkmark.circle.fill") {
        guard isEnabled else { return }
        task?.cancel()
        panel?.orderOut(nil)
        let view = NSHostingView(rootView: Label(text, systemImage: symbol).font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 18).padding(.vertical, 11).background(.regularMaterial, in: Capsule()).padding(12))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = view
        if let frame = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: frame.midX - view.fittingSize.width / 2, y: frame.minY + 90)) }
        panel.orderFrontRegardless()
        self.panel = panel
        task = Task { try? await Task.sleep(for: .seconds(1.1)); if !Task.isCancelled { panel.orderOut(nil) } }
    }
}
