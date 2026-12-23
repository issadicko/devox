import Foundation
import SQLite3

/// Stockage SQLite de l'historique. À utiliser depuis un seul thread.
final class ClipDatabase {
    struct Blobs { var rtf: Data?; var html: Data?; var image: Data? }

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
        try execute("""
            CREATE TABLE IF NOT EXISTS clips (id TEXT PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, created REAL NOT NULL,
            used REAL NOT NULL, app TEXT, bundle TEXT, pinned INTEGER NOT NULL, copies INTEGER NOT NULL, hash TEXT NOT NULL UNIQUE,
            bytes INTEGER NOT NULL, rich INTEGER NOT NULL, tool TEXT, rtf BLOB, html BLOB, image BLOB);
            """)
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

    func load() throws -> [ClipItem] {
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
        var blobs = Blobs()
        try run("SELECT rtf, html, image FROM clips WHERE id = ?", [id.uuidString]) { s in
            blobs = Blobs(rtf: Self.data(s, 0), html: Self.data(s, 1), image: Self.data(s, 2))
        }
        return blobs
    }

    func insert(_ item: ClipItem, _ blobs: Blobs) throws {
        try run("INSERT OR REPLACE INTO clips VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", [
            item.id.uuidString, item.kind.rawValue, item.text, item.createdAt.timeIntervalSince1970, item.usedAt.timeIntervalSince1970,
            item.appName, item.appBundleID, item.isPinned ? 1 : 0, item.copies, item.fingerprint, item.byteCount,
            item.hasRichText ? 1 : 0, item.toolID, blobs.rtf, blobs.html, blobs.image])
    }

    func update(_ item: ClipItem) throws {
        try run("UPDATE clips SET used = ?, app = ?, bundle = ?, pinned = ?, copies = ? WHERE id = ?",
                [item.usedAt.timeIntervalSince1970, item.appName, item.appBundleID, item.isPinned ? 1 : 0, item.copies, item.id.uuidString])
    }

    func delete(_ ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        try execute("BEGIN")
        do {
            for id in ids { try run("DELETE FROM clips WHERE id = ?", [id.uuidString]) }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
