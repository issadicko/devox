import CryptoKit
import Foundation

public enum ClipKind: String, CaseIterable { case text, link, color, image, files }

/// Contenu lu dans le presse-papiers, avant son entrée dans l'historique.
public struct ClipContent: Equatable {
    public var text: String
    public var kind: ClipKind
    public var rtf: Data?
    public var html: Data?
    public var image: Data?

    public init(text: String, rtf: Data? = nil, html: Data? = nil) {
        self.text = text; self.rtf = rtf; self.html = html
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^(https?|ftp|ssh|git)://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil { kind = .link }
        else if ContentDetector.toolID(for: String(trimmed.prefix(64))) == "color", trimmed.count <= 64 { kind = .color }
        else { kind = .text }
    }

    public init(image: Data, description: String) { text = description; kind = .image; self.image = image }
    public init(files: [String]) { text = files.joined(separator: "\n"); kind = .files }

    var fingerprint: String {
        var hash = SHA256()
        hash.update(data: Data(kind.rawValue.utf8))
        hash.update(data: image ?? Data(text.utf8))
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    var byteCount: Int { image?.count ?? text.utf8.count }
}

public struct ClipItem: Identifiable, Equatable {
    public let id: UUID
    public let kind: ClipKind
    public let text: String
    public let createdAt: Date
    public var usedAt: Date
    public var appName: String?
    public var appBundleID: String?
    public var isPinned: Bool
    public var copies: Int
    public let fingerprint: String
    public let byteCount: Int
    public let hasRichText: Bool
    public let isSecret: Bool
    public let toolID: String?
    /// Texte lu dans une image. `nil` : pas encore lu. Vide : aucun texte trouvé.
    public internal(set) var recognizedText: String? { didSet { updateSearchKey() } }
    private(set) var searchKey = ""

    init(id: UUID, kind: ClipKind, text: String, createdAt: Date, usedAt: Date, appName: String?, appBundleID: String?,
         isPinned: Bool, copies: Int, fingerprint: String, byteCount: Int, hasRichText: Bool, isSecret: Bool, toolID: String?, recognizedText: String? = nil) {
        self.id = id; self.kind = kind; self.text = text; self.createdAt = createdAt; self.usedAt = usedAt
        self.appName = appName; self.appBundleID = appBundleID; self.isPinned = isPinned; self.copies = copies
        self.fingerprint = fingerprint; self.byteCount = byteCount; self.hasRichText = hasRichText
        self.isSecret = isSecret; self.toolID = toolID
        self.recognizedText = recognizedText
        updateSearchKey()
    }

    private mutating func updateSearchKey() {
        searchKey = Tool.fold([String(text.prefix(20_000)), String((recognizedText ?? "").prefix(20_000)), appName ?? ""].joined(separator: " "))
    }

    /// Le texte que l'utilisateur peut transformer : celui de la copie, ou celui lu dans l'image.
    public var workingText: String? {
        guard kind == .image else { return text }
        return recognizedText.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Première ligne utile, ou texte masqué pour un secret.
    public var title: String {
        if isSecret {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return "••••••••" + (clean.count > 12 && !clean.contains("\n") ? clean.suffix(4) : "")
        }
        if kind == .files {
            let paths = text.split(separator: "\n").map { ($0 as NSString).lastPathComponent }
            return paths.count > 1 ? "\(paths[0]) et \(paths.count - 1) autre\(paths.count > 2 ? "s" : "")" : paths.first ?? ""
        }
        let line = text.prefix(2000).split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }
        return line.map { $0.trimmingCharacters(in: .whitespaces) } ?? "(espaces)"
    }
}
