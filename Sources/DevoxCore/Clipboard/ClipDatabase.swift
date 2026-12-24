import CryptoKit
import Foundation
import SQLite3

/// Stockage SQLite chiffré de l'historique. À utiliser depuis un seul thread.
///
/// Chaque ligne contient trois blocs AES-GCM. Ils sont séparés pour que réutiliser une copie ne réécrive pas son image.
/// Seuls l'identifiant aléatoire et la taille des blocs restent lisibles.
final class ClipDatabase {
    struct Blobs: Codable { var rtf: Data?; var html: Data?; var image: Data? }
    private struct Content: Codable {
        let kind: String, text: String, created: Date, fingerprint: String, bytes: Int, rich: Bool, tool: String?
    }
    private struct State: Codable {
        let used: Date, app: String?, bundle: String?, pinned: Bool, copies: Int, recognized: String?
    }

    private var key: SymmetricKey?

    private var handle: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else { throw ToolError("Impossible d'ouvrir l'historique : \(url.path)") }
        // Seul l'utilisateur peut lire le fichier.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // secure_delete écrase les octets supprimés : un élément effacé ne traîne pas dans le fichier.
        try execute("PRAGMA secure_delete = ON; PRAGMA journal_mode = TRUNCATE;")
        try execute("CREATE TABLE IF NOT EXISTS vault (id TEXT PRIMARY KEY, content BLOB NOT NULL, state BLOB NOT NULL, blobs BLOB); CREATE TABLE IF NOT EXISTS snippets (id TEXT PRIMARY KEY, data BLOB NOT NULL);")
    }

    deinit { sqlite3_close(handle) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw lastError() }
    }

    private func lastError() -> ToolError { ToolError("Erreur de l'historique : \(String(cString: sqlite3_errmsg(handle)))") }

    private func run(_ sql: String, _ values: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as String: sqlite3_bind_text(statement, index, value, Int32(value.utf8.count), Self.transient)
            case let value as Double: sqlite3_bind_double(statement, index, value)
            case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
            case let value as Data:
                _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(value.count), Self.transient) }
            default: sqlite3_bind_null(statement, index)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row?(statement)
            case SQLITE_DONE: return
            default: throw lastError()
            }
        }
    }

    private static func string(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard let bytes = sqlite3_column_text(statement, column) else { return nil }
        // La longueur explicite garde un texte qui contient un octet nul.
        let count = Int(sqlite3_column_bytes(statement, column))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }

    private static func data(_ statement: OpaquePointer, _ column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    // MARK: Chiffrement

    /// L'identifiant et le nom du bloc sont authentifiés : échanger deux blocs dans le fichier les rend illisibles.
    private func seal<T: Encodable>(_ value: T, _ id: UUID, _ column: String) throws -> Data {
        guard let key else { throw ToolError("L'historique est verrouillé.") }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try AES.GCM.seal(encoder.encode(value), using: key, authenticating: Data("\(id.uuidString).\(column)".utf8)).combined!
    }

    private func open<T: Decodable>(_ type: T.Type, _ data: Data, _ id: UUID, _ column: String) throws -> T {
        guard let key else { throw ToolError("L'historique est verrouillé.") }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data("\(id.uuidString).\(column)".utf8))
        return try PropertyListDecoder().decode(type, from: plain)
    }

    func rowCount() throws -> Int {
        var count = 0
        // Les snippets comptent aussi : remplacer la clé les rendrait illisibles.
        try run("SELECT (SELECT count(*) FROM vault) + (SELECT count(*) FROM snippets)") { count = Int(sqlite3_column_int64($0, 0)) }
        return count
    }

    /// Renvoie les éléments lisibles avec cette clé.
    func unlock(_ keyData: Data) throws -> [ClipItem] {
        key = SymmetricKey(data: keyData)
        try migrate()
        var items: [ClipItem] = []
        try run("SELECT id, content, state FROM vault") { s in
            guard let id = Self.string(s, 0).flatMap(UUID.init), let sealedContent = Self.data(s, 1), let sealedState = Self.data(s, 2),
                  let content = try? self.open(Content.self, sealedContent, id, "content"),
                  let state = try? self.open(State.self, sealedState, id, "state"), let kind = ClipKind(rawValue: content.kind) else { return }
            items.append(ClipItem(
                id: id, kind: kind, text: content.text, createdAt: content.created, usedAt: state.used, appName: state.app,
                appBundleID: state.bundle, isPinned: state.pinned, copies: state.copies, fingerprint: content.fingerprint,
                byteCount: content.bytes, hasRichText: content.rich, isSecret: false, toolID: content.tool, recognizedText: state.recognized))
        }
        return items.sorted { $0.usedAt > $1.usedAt }
    }

    func wipe() throws { try execute("DELETE FROM vault; DELETE FROM snippets; VACUUM;") }

    /// La version 1.0 écrivait l'historique en clair dans la table `clips`. Chiffre son contenu, puis efface l'original.
    private func migrate() throws {
        var hasLegacy = false
        try run("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'clips'") { _ in hasLegacy = true }
        guard hasLegacy else { return }
        try transaction {
            for item in try loadLegacy() {
                var blobs = Blobs()
                try run("SELECT rtf, html, image FROM clips WHERE id = ?", [item.id.uuidString]) { s in
                    blobs = Blobs(rtf: Self.data(s, 0), html: Self.data(s, 1), image: Self.data(s, 2))
                }
                try insert(item, blobs)
            }
            try execute("DROP TABLE clips")
        }
        try execute("VACUUM")
    }

    private func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func loadLegacy() throws -> [ClipItem] {
        var items: [ClipItem] = []
        try run("SELECT id, kind, text, created, used, app, bundle, pinned, copies, hash, bytes, rich, tool FROM clips ORDER BY used DESC") { s in
            guard let id = Self.string(s, 0).flatMap(UUID.init), let kind = Self.string(s, 1).flatMap(ClipKind.init) else { return }
            items.append(ClipItem(
                id: id, kind: kind, text: Self.string(s, 2) ?? "", createdAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 3)),
                usedAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 4)), appName: Self.string(s, 5), appBundleID: Self.string(s, 6),
                isPinned: sqlite3_column_int(s, 7) != 0, copies: Int(sqlite3_column_int64(s, 8)), fingerprint: Self.string(s, 9) ?? "",
                byteCount: Int(sqlite3_column_int64(s, 10)), hasRichText: sqlite3_column_int(s, 11) != 0, isSecret: false, toolID: Self.string(s, 12)))
        }
        return items
    }

    func blobs(_ id: UUID) throws -> Blobs {
        var sealed: Data?
        try run("SELECT blobs FROM vault WHERE id = ?", [id.uuidString]) { sealed = Self.data($0, 0) }
        return try sealed.map { try open(Blobs.self, $0, id, "blobs") } ?? Blobs()
    }

    private func sealedState(_ item: ClipItem) throws -> Data {
        try seal(State(used: item.usedAt, app: item.appName, bundle: item.appBundleID, pinned: item.isPinned, copies: item.copies,
                       recognized: item.recognizedText), item.id, "state")
    }

    func insert(_ item: ClipItem, _ blobs: Blobs) throws {
        let content = Content(kind: item.kind.rawValue, text: item.text, created: item.createdAt, fingerprint: item.fingerprint,
                              bytes: item.byteCount, rich: item.hasRichText, tool: item.toolID)
        let isEmpty = blobs.rtf == nil && blobs.html == nil && blobs.image == nil
        try run("INSERT OR REPLACE INTO vault VALUES (?,?,?,?)", [
            item.id.uuidString, try seal(content, item.id, "content"), try sealedState(item), isEmpty ? nil : try seal(blobs, item.id, "blobs")])
    }

    func update(_ item: ClipItem) throws {
        try run("UPDATE vault SET state = ? WHERE id = ?", [try sealedState(item), item.id.uuidString])
    }

    // MARK: Snippets

    func loadSnippets() throws -> [Snippet] {
        var snippets: [Snippet] = []
        try run("SELECT id, data FROM snippets") { s in
            guard let id = Self.string(s, 0).flatMap(UUID.init), let data = Self.data(s, 1),
                  let snippet = try? self.open(Snippet.self, data, id, "snippet") else { return }
            snippets.append(snippet)
        }
        return snippets.sorted { $0.usedAt > $1.usedAt }
    }

    func save(_ snippet: Snippet) throws {
        try run("INSERT OR REPLACE INTO snippets VALUES (?,?)", [snippet.id.uuidString, try seal(snippet, snippet.id, "snippet")])
    }

    func deleteSnippet(_ id: UUID) throws { try run("DELETE FROM snippets WHERE id = ?", [id.uuidString]) }

    func delete(_ ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        try transaction { for id in ids { try run("DELETE FROM vault WHERE id = ?", [id.uuidString]) } }
    }
}
