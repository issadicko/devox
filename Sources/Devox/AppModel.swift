import AppKit
import Combine
import DevoxCore

/// Saisie, réglages et résultat d'un outil. Ils survivent quand on passe à un autre outil.
@MainActor
final class ToolSession: ObservableObject {
    let tool: Tool
    @Published var input = "" { didSet { if input != oldValue { schedule() } } }
    @Published var options: OptionValues { didSet { if options != oldValue { schedule() } } }
    @Published private(set) var result: ToolResult?
    @Published private(set) var error: String?

    // Comparer
    @Published var secondInput = "" { didSet { if secondInput != oldValue { schedule() } } }
    @Published var ignoresWhitespace = false { didSet { schedule() } }
    @Published private(set) var diff: [DiffTool.Line] = []

    // Regex
    @Published var pattern = "" { didSet { if pattern != oldValue { schedule() } } }
    @Published var flags: Set<Character> = [] { didSet { schedule() } }
    @Published var replaces = false { didSet { schedule() } }
    @Published var replacement = "" { didSet { if replacement != oldValue { schedule() } } }
    @Published private(set) var report = RegexTool.Report()

    private var task: Task<Void, Never>?

    init(tool: Tool) {
        self.tool = tool
        options = tool.defaults
        if case .generator = tool.interface { schedule() } else if tool.runsWhenEmpty { schedule() }
    }

    func schedule() {
        task?.cancel()
        let tool = tool, input = input, options = options
        let old = input, new = secondInput, ignoresWhitespace = ignoresWhitespace
        let pattern = pattern, flags = flags, replacement = replaces ? replacement : nil

        enum Output { case tool(ToolResult?), diff([DiffTool.Line]), regex(RegexTool.Report) }
        let work: @Sendable () throws -> Output = {
            switch tool.interface {
            case .diff: return .diff(DiffTool.lines(old, new, ignoreWhitespace: ignoresWhitespace))
            case .regex: return .regex(try RegexTool.run(pattern: pattern, flags: flags, text: input, replacement: replacement))
            case .generator: return .tool(try tool.run(input, options))
            case .transform:
                let isBlank = input.allSatisfy(\.isWhitespace)
                return .tool(isBlank && !tool.runsWhenEmpty ? nil : try tool.run(input, options))
            }
        }
        task = Task { [weak self] in
            // Attend une pause dans la frappe.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let outcome = await Task.detached(priority: .userInitiated) { Result { try work() } }.value
            guard !Task.isCancelled, let self else { return }
            switch outcome {
            case .success(.tool(let result)): self.result = result; self.error = nil
            case .success(.diff(let lines)): self.diff = lines; self.error = nil
            case .success(.regex(let report)): self.report = report; self.error = nil
            // Le dernier résultat valide disparaît : le laisser ferait croire qu'il correspond à la saisie.
            case .failure(let failure): self.result = nil; self.report = .init(); self.error = failure.localizedDescription
            }
        }
    }

    func loadSample() {
        switch tool.interface {
        case .diff:
            input = "server:\n  port: 8080\n  host: localhost\n  debug: true"
            secondInput = "server:\n  port: 9090\n  host: localhost\n  timeout: 30s\n  debug: true"
        case .regex:
            pattern = #"(\w+)@(\w+\.\w+)"#
            input = "Contacts : ada@exemple.com, alan@exemple.org.\nSans adresse ici."
            replacement = "$1 chez $2"
        default:
            options = tool.defaults
            input = tool.sample
        }
    }

    func clear() { input = ""; secondInput = ""; pattern = "" }
}

@MainActor
final class AppModel: ObservableObject {
    enum Destination: Hashable { case history, snippets, tool(String) }

    @Published var destination: Destination? = .history
    @Published var sidebarQuery = ""
    let clipboard = ClipboardService()
    private(set) lazy var series = SeriesController(clipboard: clipboard)
    @Published var selectedSnippet: UUID?
    private var sessions: [String: ToolSession] = [:]

    /// Ouvre la fenêtre principale. Fourni par AppDelegate.
    var showWindow: () -> Void = {}
    var showSettings: () -> Void = {}

    init() {
        clipboard.showsSensitiveTool = { [weak self] in
            guard NSApp.isActive, case .tool(let id)? = self?.destination else { return false }
            return ToolCatalog.tool(id)?.isSensitive ?? false
        }
    }

    func session(_ tool: Tool) -> ToolSession {
        if let session = sessions[tool.id] { return session }
        let session = ToolSession(tool: tool)
        sessions[tool.id] = session
        return session
    }

    func newSnippet(text: String = "") {
        guard clipboard.history.canSaveSnippets else { NSSound.beep(); return }
        let snippet = Snippet(name: "", text: text)
        clipboard.history.save(snippet)
        edit(snippet)
    }

    func edit(_ snippet: Snippet) {
        selectedSnippet = snippet.id
        destination = .snippets
        showWindow()
    }

    func open(toolID: String, text: String? = nil) {
        guard let tool = ToolCatalog.tool(toolID) else { return }
        let session = session(tool)
        if let text {
            for (key, value) in ContentDetector.options(for: toolID) where ContentDetector.toolID(for: text) == toolID { session.options[key] = value }
            session.input = text
        }
        destination = .tool(toolID)
        showWindow()
    }
}
