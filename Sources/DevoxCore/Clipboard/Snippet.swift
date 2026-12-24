import Foundation

/// Un texte permanent, avec des champs à remplir au moment de le coller.
public struct Snippet: Identifiable, Equatable, Codable {
    public let id: UUID
    public var name: String
    public var text: String
    public let createdAt: Date
    public var usedAt: Date

    public init(name: String, text: String, now: Date = Date()) {
        id = UUID(); self.name = name; self.text = text; createdAt = now; usedAt = now
    }

    /// Le nom, ou la première ligne du texte si le nom est vide.
    public var title: String {
        let name = name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { return name }
        let line = text.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }
        return line.map { $0.trimmingCharacters(in: .whitespaces) } ?? "Sans nom"
    }

    public func matches(_ query: String) -> Bool {
        let haystack = Tool.fold(name + " " + text.prefix(20_000))
        return Tool.fold(query).split(separator: " ").allSatisfy { haystack.contains($0) }
    }

    // MARK: Champs

    public struct Field: Identifiable, Equatable {
        public let name: String
        public let initial: String
        public var id: String { name }
    }

    /// Champs que Devox remplit lui-même.
    public static let automatic = ["date", "date-iso", "heure", "uuid", "presse-papiers"]

    /// `{nom}` ou `{nom=valeur}`. `${x}` et `{{x}}` restent du code : les modèles et les scripts les utilisent.
    private static let regex = try! NSRegularExpression(pattern: #"(?<![${])\{(\p{L}[\p{L}\p{N} _-]{0,30})(?:=([^{}\n]*))?\}(?!\})"#)

    private var occurrences: [(range: NSRange, name: String, initial: String)] {
        let source = text as NSString
        return Self.regex.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
            let value = match.range(at: 2)
            return (match.range, source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces),
                    value.location == NSNotFound ? "" : source.substring(with: value))
        }
    }

    public var fieldRanges: [NSRange] { occurrences.map(\.range) }

    /// Champs à demander à l'utilisateur, une seule fois chacun, dans l'ordre du texte.
    public var fields: [Field] {
        var seen = Set<String>()
        return occurrences.filter { !Self.automatic.contains($0.name) && seen.insert($0.name).inserted }.map { Field(name: $0.name, initial: $0.initial) }
    }

    public var usesClipboard: Bool { occurrences.contains { $0.name == "presse-papiers" } }

    public func render(_ values: [String: String], clipboard: String = "", now: Date = Date(), zone: TimeZone = .current) -> String {
        let source = text as NSString
        var out = "", last = 0
        for item in occurrences {
            out += source.substring(with: NSRange(location: last, length: item.range.location - last))
            switch item.name {
            case "date": out += TimeTools.formatter("dd/MM/yyyy", zone).string(from: now)
            case "date-iso": out += TimeTools.formatter("yyyy-MM-dd", zone).string(from: now)
            case "heure": out += TimeTools.formatter("HH:mm", zone).string(from: now)
            case "uuid": out += Generators.identifier(.v4)
            case "presse-papiers": out += clipboard
            default: out += values[item.name] ?? fields.first { $0.name == item.name }?.initial ?? ""
            }
            last = NSMaxRange(item.range)
        }
        return out + source.substring(from: last)
    }
}
