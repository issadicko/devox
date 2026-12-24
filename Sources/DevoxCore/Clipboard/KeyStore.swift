import CryptoKit
import Foundation
import Security

/// Garde la clé qui chiffre l'historique.
public protocol KeyStore {
    /// `nil` : aucune clé n'existe. Une erreur : la clé existe peut-être, mais l'accès est refusé.
    func load() throws -> Data?
    /// Crée une clé et remplace l'ancienne.
    func create() throws -> Data
}

extension KeyStore {
    func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
}

/// Clé dans le Trousseau de session. macOS demande l'accord de l'utilisateur à toute autre app qui veut la lire.
///
/// Une version de Devox signée autrement est « une autre app » pour le Trousseau, et « Toujours autoriser » n'y change rien.
/// Après une lecture réussie, Devox range donc la clé dans une entrée créée par lui. Son propriétaire est noté dans l'entrée.
public struct KeychainKeyStore: KeyStore {
    let service: String
    public init(service: String) { self.service = service }

    private struct Entry { let account: String, owner: String?, created: Date }

    /// Exigence de signature de l'app en cours. Elle reste la même d'une version à l'autre avec un certificat, et change sans lui.
    private static let owner: String? = {
        var code: SecCode?, file: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopyDesignatedRequirement(file, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }()

    private func query(_ account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    private func failure(_ status: OSStatus) -> ToolError {
        ToolError(SecCopyErrorMessageString(status, nil) as String? ?? "Erreur \(status) du Trousseau.")
    }

    /// Liste les entrées sans lire les clés : macOS ne demande rien. Celle de l'app en cours vient en premier, puis la plus récente.
    private func entries() throws -> [Entry] {
        var query = query(), result: CFTypeRef?
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw failure(status) }
        return items.compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String else { return nil }
            return Entry(account: account, owner: item[kSecAttrComment as String] as? String, created: item[kSecAttrCreationDate as String] as? Date ?? .distantPast)
        }.sorted { a, b in
            let mine = (a.owner != nil && a.owner == Self.owner, b.owner != nil && b.owner == Self.owner)
            return mine.0 == mine.1 ? a.created > b.created : mine.0
        }
    }

    private func read(_ account: String) throws -> Data {
        var query = query(account), result: CFTypeRef?
        query[kSecReturnData as String] = true
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw failure(status) }
        return data
    }

    private func add(_ key: Data) throws -> String {
        let account = "history-key-\(UUID().uuidString)"
        var item = query(account)
        item[kSecValueData as String] = key
        item[kSecAttrLabel as String] = "Devox : clé de l'historique"
        if let owner = Self.owner { item[kSecAttrComment as String] = owner }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw failure(status) }
        return account
    }

    public func load() throws -> Data? {
        let entries = try entries()
        guard let entry = entries.first else { return nil }
        let key = try read(entry.account)
        if let owner = Self.owner, entry.owner != owner, let copy = try? add(key) {
            // L'ancienne entrée ne disparaît que si la nouvelle rend bien la même clé.
            if (try? read(copy)) == key { entries.forEach { SecItemDelete(query($0.account) as CFDictionary) } }
            else { SecItemDelete(query(copy) as CFDictionary) }
        }
        return key
    }

    public func create() throws -> Data {
        let key = newKey(), old = try entries()
        _ = try add(key)
        old.forEach { SecItemDelete(query($0.account) as CFDictionary) }
        return key
    }
}

/// Clé dans un fichier posé à côté de l'historique. Réservé aux essais avec `DEVOX_DATA_DIR` : cette clé ne protège rien.
public struct FileKeyStore: KeyStore {
    let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> Data? { FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil }
    public func create() throws -> Data {
        let key = newKey()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try key.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return key
    }
}
