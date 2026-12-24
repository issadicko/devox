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
public struct KeychainKeyStore: KeyStore {
    let service: String
    public init(service: String) { self.service = service }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "history-key"]
    }

    private func failure(_ status: OSStatus) -> ToolError {
        ToolError(SecCopyErrorMessageString(status, nil) as String? ?? "Erreur \(status) du Trousseau.")
    }

    public func load() throws -> Data? {
        var query = query, result: CFTypeRef?
        query[kSecReturnData as String] = true
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw failure(status) }
        return data
    }

    public func create() throws -> Data {
        let key = newKey()
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = key
        item[kSecAttrLabel as String] = "Devox : clé de l'historique"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw failure(status) }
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
