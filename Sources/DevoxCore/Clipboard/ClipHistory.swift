import Combine
import Foundation

/// L'historique complet, du plus récent au plus ancien. À utiliser depuis le thread principal.
///
/// Un élément reconnu comme secret reste en mémoire et disparaît quand l'app quitte. Il n'est jamais écrit sur le disque.
public final class ClipHistory: ObservableObject {
    public enum Filter: String, CaseIterable, Identifiable {
        case all = "Tout", pinned = "Épinglés", text = "Texte", link = "Liens", image = "Images", files = "Fichiers", color = "Couleurs"
        public var id: String { rawValue }

        func accepts(_ item: ClipItem) -> Bool {
            switch self {
            case .all: return true
            case .pinned: return item.isPinned
            case .text: return item.kind == .text
            case .link: return item.kind == .link
            case .image: return item.kind == .image
            case .files: return item.kind == .files
            case .color: return item.kind == .color
            }
        }
    }

    @Published public private(set) var items: [ClipItem] = []
    /// Dernière erreur de stockage, à montrer à l'utilisateur.
    @Published public private(set) var storageError: String?

    public var maxItems: Int { didSet { prune() } }
    /// `nil` : pas de limite d'âge.
    public var maxAge: TimeInterval? { didSet { prune() } }

    private var database: ClipDatabase?
    private var secretBlobs: [UUID: ClipDatabase.Blobs] = [:]

    public init(url: URL, maxItems: Int = 500, maxAge: TimeInterval? = nil) {
        self.maxItems = maxItems
        self.maxAge = maxAge
        attempt {
            let database = try ClipDatabase(url: url)
            self.database = database
            self.items = try database.load()
        }
        prune()
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { storageError = error.localizedDescription }
    }

    @discardableResult
    public func add(_ content: ClipContent, appName: String?, appBundleID: String?, now: Date = Date()) -> ClipItem? {
        guard content.kind == .image || !content.text.isEmpty else { return nil }
        let fingerprint = content.fingerprint
        if let index = items.firstIndex(where: { $0.fingerprint == fingerprint }) {
            var item = items.remove(at: index)
            item.usedAt = now
            item.copies += 1
            item.appName = appName ?? item.appName
            item.appBundleID = appBundleID ?? item.appBundleID
            items.insert(item, at: 0)
            if !item.isSecret { attempt { try database?.update(item) } }
            return item
        }
        let isTextual = [.text, .link, .color].contains(content.kind)
        let item = ClipItem(
            id: UUID(), kind: content.kind, text: content.text, createdAt: now, usedAt: now, appName: appName, appBundleID: appBundleID,
            isPinned: false, copies: 1, fingerprint: fingerprint, byteCount: content.byteCount,
            hasRichText: content.rtf != nil || content.html != nil,
            isSecret: isTextual && SecretDetector.containsSecret(content.text),
            toolID: isTextual ? ContentDetector.toolID(for: content.text) : nil)
        let blobs = ClipDatabase.Blobs(rtf: content.rtf, html: content.html, image: content.image)
        if item.isSecret { secretBlobs[item.id] = blobs } else { attempt { try database?.insert(item, blobs) } }
        items.insert(item, at: 0)
        prune(now: now)
        return item
    }

    /// Remonte un élément en tête quand l'utilisateur le reprend.
    public func markUsed(_ id: UUID, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: index)
        item.usedAt = now
        items.insert(item, at: 0)
        if !item.isSecret { attempt { try database?.update(item) } }
    }

    public func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        let item = items[index]
        if !item.isSecret { attempt { try database?.update(item) } }
    }

    public func delete(_ id: UUID) { remove { $0.id == id } }

    public func clear(includingPinned: Bool) { remove { includingPinned || !$0.isPinned } }

    /// Contenu complet, formats enrichis et image compris.
    public func content(of item: ClipItem) -> ClipContent {
        var blobs = secretBlobs[item.id] ?? .init()
        if !item.isSecret, item.hasRichText || item.kind == .image { attempt { blobs = try database?.blobs(item.id) ?? .init() } }
        var content = ClipContent(text: item.text, rtf: blobs.rtf, html: blobs.html)
        content.kind = item.kind
        content.image = blobs.image
        return content
    }

    /// Les éléments épinglés passent devant, sauf pendant une recherche.
    public func search(_ query: String, filter: Filter = .all) -> [ClipItem] {
        let tokens = Tool.fold(query).split(separator: " ")
        let found = items.filter { item in filter.accepts(item) && tokens.allSatisfy { item.searchKey.contains($0) } }
        return tokens.isEmpty ? found.filter(\.isPinned) + found.filter { !$0.isPinned } : found
    }

    public func prune(now: Date = Date()) {
        var kept = 0
        var doomed = Set<UUID>()
        for item in items where !item.isPinned {
            let isOld = maxAge.map { now.timeIntervalSince(item.usedAt) > $0 } ?? false
            if isOld || kept >= maxItems { doomed.insert(item.id) } else { kept += 1 }
        }
        if !doomed.isEmpty { remove { doomed.contains($0.id) } }
    }

    private func remove(_ condition: (ClipItem) -> Bool) {
        let doomed = items.filter(condition)
        guard !doomed.isEmpty else { return }
        items.removeAll(where: condition)
        doomed.forEach { secretBlobs[$0.id] = nil }
        attempt { try database?.delete(doomed.filter { !$0.isSecret }.map(\.id)) }
    }
}
