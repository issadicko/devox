import Foundation

/// Modification appliquée à une copie juste avant de la coller.
public struct Transform: Identifiable {
    public let id: String
    public let name: String
    public let symbol: String
    public let syntax: Syntax
    let keywords: String
    /// Contenus pour lesquels la transformation est proposée en premier. Vide : elle convient à tout texte.
    let toolIDs: Set<String>
    let isRelevant: (String) -> Bool
    public let apply: @Sendable (String) throws -> String

    init(_ id: String, _ name: String, _ symbol: String, keywords: String = "", for toolIDs: Set<String> = [], syntax: Syntax = .plain,
         when isRelevant: @escaping (String) -> Bool = { _ in true }, apply: @escaping @Sendable (String) throws -> String) {
        self.id = id; self.name = name; self.symbol = symbol; self.keywords = keywords; self.toolIDs = toolIDs
        self.syntax = syntax; self.isRelevant = isRelevant; self.apply = apply
    }

    public func matches(_ query: String) -> Bool {
        let haystack = Tool.fold("\(name) \(keywords)")
        return Tool.fold(query).split(separator: " ").allSatisfy { haystack.contains($0) }
    }

    /// Transformations utiles pour ce texte. Celles propres à son type passent devant.
    public static func available(for text: String, toolID: String?) -> [Transform] {
        let specific = all.filter { transform in toolID.map { transform.toolIDs.contains($0) } ?? false }
        return specific + all.filter { $0.toolIDs.isEmpty && $0.isRelevant(text) }
    }

    /// Exécute un outil du catalogue avec quelques réglages.
    private static func tool(_ id: String, _ options: [String: String] = [:]) -> @Sendable (String) throws -> String {
        { text in
            let tool = ToolCatalog.tool(id)!
            var values = tool.defaults
            options.forEach { values[$0] = $1 }
            return try tool.run(text, values).copyText ?? ""
        }
    }

    private static func lines(_ change: @escaping @Sendable (inout LineTools.Rules) -> Void) -> @Sendable (String) throws -> String {
        { text in
            var rules = LineTools.Rules()
            change(&rules)
            return LineTools.apply(text, rules)
        }
    }

    private static func naming(_ label: String) -> @Sendable (String) throws -> String {
        { text in CaseConverter.rows(text).first { $0.label == label }?.value ?? text }
    }

    private static func isMultiline(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) }
    private static func isShort(_ text: String) -> Bool { text.count <= 2000 }

    public static let all: [Transform] = [
        Transform("json-pretty", "JSON indenté", "curlybraces", keywords: "format pretty", for: ["json"], syntax: .json, apply: tool("json")),
        Transform("json-min", "JSON compact", "arrow.down.right.and.arrow.up.left", keywords: "minify", for: ["json"], syntax: .json, apply: tool("json", ["indent": "min"])),
        Transform("json-sort", "JSON avec clés triées", "arrow.up.arrow.down", keywords: "sort", for: ["json"], syntax: .json, apply: tool("json", ["sort": "true"])),
        Transform("json-yaml", "JSON en YAML", "list.bullet.indent", for: ["json"], syntax: .yaml, apply: tool("json-yaml")),
        Transform("json-ts", "Types TypeScript", "shippingbox", keywords: "json interface", for: ["json"], syntax: .code, apply: tool("json-types")),
        Transform("yaml-json", "YAML en JSON", "curlybraces", for: ["yaml-json"], syntax: .json, apply: tool("yaml-json")),
        Transform("yaml-json-min", "YAML en JSON compact", "arrow.down.right.and.arrow.up.left", keywords: "minify", for: ["yaml-json"], syntax: .json,
                  apply: tool("yaml-json", ["indent": "min"])),
        Transform("curl-js", "cURL en JavaScript", "terminal", keywords: "fetch code", for: ["curl"], syntax: .code, apply: tool("curl")),
        Transform("curl-python", "cURL en Python", "terminal", keywords: "requests code", for: ["curl"], syntax: .code, apply: tool("curl", ["lang": "python"])),
        Transform("curl-java", "cURL en Java", "terminal", keywords: "httpclient code", for: ["curl"], syntax: .code, apply: tool("curl", ["lang": "java"])),
        Transform("xml-pretty", "XML indenté", "chevron.left.forwardslash.chevron.right", keywords: "format", for: ["xml"], syntax: .xml, apply: tool("xml")),
        Transform("xml-min", "XML compact", "arrow.down.right.and.arrow.up.left", keywords: "minify", for: ["xml"], syntax: .xml, apply: tool("xml", ["indent": "min"])),
        Transform("sql-pretty", "SQL mis en forme", "cylinder.split.1x2", keywords: "format", for: ["sql"], syntax: .sql, apply: tool("sql")),
        Transform("sql-min", "SQL sur une ligne", "arrow.down.right.and.arrow.up.left", keywords: "minify compact", for: ["sql"], syntax: .sql, apply: tool("sql", ["indent": "min"])),
        Transform("jwt-payload", "Contenu du JWT", "key.horizontal", keywords: "token payload", for: ["jwt"], syntax: .json) { text in
            try JWT.inspect(text, secret: "").first { $0.label == "Contenu" }?.value ?? ""
        },
        Transform("time-iso", "Date ISO 8601", "clock", keywords: "timestamp utc", for: ["timestamp"]) { text in
            try TimeTools.rows(text, utc: true).first { $0.label == "ISO 8601 UTC" }?.value ?? ""
        },
        Transform("time-unix", "Timestamp en secondes", "clock", keywords: "unix epoch", for: ["timestamp"]) { text in
            try TimeTools.rows(text, utc: true).first { $0.label == "Secondes" }?.value ?? ""
        },
        Transform("color-rgb", "Couleur en RGB", "paintpalette", for: ["color"]) { try color($0, "RGB") },
        Transform("color-oklch", "Couleur en OKLCH", "paintpalette", for: ["color"]) { try color($0, "OKLCH") },
        Transform("color-swiftui", "Couleur SwiftUI", "paintpalette", for: ["color"]) { try color($0, "SwiftUI") },
        Transform("b64-decode-typed", "Décoder le Base64", "textformat.123", for: ["base64"], apply: tool("base64", ["mode": "decode"])),
        Transform("url-decode", "Décoder l'URL", "percent", keywords: "percent", when: { $0.contains("%") && (try? URLCodec.decode($0, plusForSpace: false)) != nil },
                  apply: tool("url", ["mode": "decode"])),

        Transform("trim", "Sans espaces autour", "scissors", keywords: "trim nettoyer") { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
        Transform("one-line", "Sur une seule ligne", "arrow.right.to.line", keywords: "joindre retour", when: isMultiline) {
            $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        },
        Transform("lines-sort", "Lignes triées", "line.3.horizontal.decrease", keywords: "sort", when: isMultiline, apply: lines { $0.sort = "asc" }),
        Transform("lines-unique", "Lignes sans doublons", "line.3.horizontal", keywords: "unique", when: isMultiline, apply: lines { $0.unique = true }),
        Transform("lines-sql", "Liste SQL 'a', 'b'", "list.number", keywords: "in quote virgule", when: isMultiline) { text in
            // Une apostrophe se double en SQL.
            var rules = LineTools.Rules()
            rules.prefix = "'"; rules.suffix = "'"; rules.separator = ", "
            return LineTools.apply(text.replacingOccurrences(of: "'", with: "''"), rules)
        },
        Transform("camel", "camelCase", "textformat", when: isShort, apply: naming("camelCase")),
        Transform("pascal", "PascalCase", "textformat", when: isShort, apply: naming("PascalCase")),
        Transform("snake", "snake_case", "textformat", when: isShort, apply: naming("snake_case")),
        Transform("constant", "CONSTANT_CASE", "textformat", when: isShort, apply: naming("CONSTANT_CASE")),
        Transform("kebab", "kebab-case", "textformat", when: isShort, apply: naming("kebab-case")),
        Transform("slug", "slug-pour-url", "textformat", when: isShort, apply: naming("slug-pour-url")),
        Transform("lower", "minuscules", "textformat.size.smaller", keywords: "lowercase") { $0.lowercased() },
        Transform("upper", "MAJUSCULES", "textformat.size.larger", keywords: "uppercase") { $0.uppercased() },
        Transform("b64", "Encoder en Base64", "textformat.123", apply: tool("base64")),
        Transform("url-encode", "Encoder pour une URL", "percent", keywords: "percent", apply: tool("url")),
        Transform("html", "Échapper pour HTML", "lessthan.square", keywords: "entites", apply: tool("html")),
        Transform("escape", "Chaîne entre guillemets", "quote.closing", keywords: "escape json string", apply: tool("escape", ["quotes": "true"])),
        Transform("markdown", "Bloc de code Markdown", "text.alignleft", keywords: "code fence") { "```\n\($0)\n```" },
        Transform("sha256", "Empreinte SHA-256", "grid", keywords: "hash") { text in Hashes.rows(text, key: "")[0].value },
    ]

    private static func color(_ text: String, _ label: String) throws -> String {
        guard let value = RGBAColor(text)?.rows.first(where: { $0.label == label })?.value else { throw ToolError("Couleur inconnue.") }
        return value
    }
}
