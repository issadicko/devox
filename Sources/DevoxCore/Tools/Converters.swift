import Foundation

// MARK: - JSON → YAML

public enum YAMLWriter {
    public static func write(_ value: JSONValue) -> String {
        var lines: [String] = []
        append(value, depth: 0, to: &lines)
        return lines.joined(separator: "\n")
    }

    private static func append(_ value: JSONValue, depth: Int, to lines: inout [String]) {
        let pad = String(repeating: "  ", count: depth)
        switch value {
        case .object(let members) where !members.isEmpty:
            for member in members {
                let key = scalar(member.rawKey)
                if let inline = inline(member.value) {
                    lines.append("\(pad)\(key): \(inline)")
                } else {
                    lines.append("\(pad)\(key):")
                    append(member.value, depth: depth + 1, to: &lines)
                }
            }
        case .array(let items) where !items.isEmpty:
            for item in items {
                if let inline = inline(item) {
                    lines.append("\(pad)- \(inline)")
                } else {
                    // Le premier élément imbriqué partage la ligne du tiret.
                    var nested: [String] = []
                    append(item, depth: depth + 1, to: &nested)
                    nested[0] = "\(pad)- " + nested[0].dropFirst(pad.count + 2)
                    lines += nested
                }
            }
        default: lines.append(pad + (inline(value) ?? ""))
        }
    }

    private static func inline(_ value: JSONValue) -> String? {
        switch value {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let raw): return raw
        case .string(let raw): return scalar(raw)
        case .array(let items): return items.isEmpty ? "[]" : nil
        case .object(let members): return members.isEmpty ? "{}" : nil
        }
    }

    /// Une chaîne reste nue seulement si aucun lecteur YAML ne peut la prendre pour autre chose.
    /// « no » nu devient `false` en YAML 1.1 : c'est le fameux problème de la Norvège.
    static func scalar(_ raw: String) -> String {
        let reserved: Set<String> = ["true", "false", "yes", "no", "on", "off", "null", "y", "n", "~"]
        let isPlain = raw.range(of: #"^[\p{L}_/][\p{L}\p{N}_./@+ -]*$"#, options: .regularExpression) != nil
            && !raw.hasSuffix(" ") && !reserved.contains(raw.lowercased())
        return isPlain ? raw : "\"\(raw)\""
    }
}

// MARK: - CSV

public enum CSV {
    public static func parse(_ text: String, delimiter: Character) throws -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, wasQuoted = false
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var i = 0
        func endRow() {
            row.append(field)
            if row.count > 1 || !field.isEmpty || wasQuoted { rows.append(row) }
            row = []; field = ""; wasQuoted = false
        }
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"", field.isEmpty { quoted = true; wasQuoted = true }
            else if c == delimiter { row.append(field); field = "" }
            else if c == "\n" { endRow() }
            else { field.append(c) }
            i += 1
        }
        if quoted { throw ToolError("Un champ entre guillemets n'est pas fermé.") }
        if !field.isEmpty || !row.isEmpty || wasQuoted { endRow() }
        return rows
    }

    public static func guessDelimiter(_ text: String) -> Character {
        let header = text.prefix { $0 != "\n" && $0 != "\r\n" }
        let candidates: [Character] = [",", ";", "\t", "|"]
        let counts = candidates.map { candidate in header.filter { $0 == candidate }.count }
        let best = counts.max() ?? 0
        return best == 0 ? "," : candidates[counts.firstIndex(of: best)!]
    }

    public static func toJSON(_ text: String, delimiter: Character?, inferTypes: Bool) throws -> JSONValue {
        let rows = try parse(text, delimiter: delimiter ?? guessDelimiter(text))
        guard let header = rows.first else { throw ToolError("Colle un CSV avec une ligne d'en-tête.") }
        return .array(rows.dropFirst().map { row in
            .object(header.enumerated().map { index, key in
                let cell = index < row.count ? row[index] : ""
                return .init(rawKey: JSONText.escape(key), value: inferTypes ? infer(cell) : .string(JSONText.escape(cell)))
            })
        })
    }

    /// « 007 » et « 0612345678 » restent des chaînes : leur zéro initial a un sens.
    private static func infer(_ cell: String) -> JSONValue {
        switch cell {
        case "": return .null
        case "true", "TRUE": return .bool(true)
        case "false", "FALSE": return .bool(false)
        default:
            let isNumber = cell.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?$"#, options: .regularExpression) != nil
            return isNumber ? .number(cell) : .string(JSONText.escape(cell))
        }
    }

    public static func fromJSON(_ value: JSONValue, delimiter: Character) throws -> String {
        guard case .array(let items) = value, !items.isEmpty else {
            throw ToolError("Le JSON doit être un tableau d'objets non vide.")
        }
        var header: [String] = [], seen = Set<String>()
        for item in items {
            guard case .object(let members) = item else { throw ToolError("Chaque élément du tableau doit être un objet.") }
            for member in members where seen.insert(member.key).inserted { header.append(member.key) }
        }
        func quote(_ field: String) -> String {
            field.contains { $0 == delimiter || $0 == "\"" || $0.isNewline }
                ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
        }
        let lines = items.map { item -> String in
            guard case .object(let members) = item else { return "" }
            let cells = Dictionary(members.map { ($0.key, $0.value) }, uniquingKeysWith: { $1 })
            return header.map { key in
                switch cells[key] {
                case nil, .null?: return ""
                case .string(let raw)?: return quote(JSONText.unescape(raw))
                case let other?: return quote(other.serialized(indent: nil))
                }
            }.joined(separator: String(delimiter))
        }
        return ([header.map(quote).joined(separator: String(delimiter))] + lines).joined(separator: "\n")
    }
}

// MARK: - JSON → types

public enum TypeGenerator {
    public enum Language: String, CaseIterable { case typescript, swift, kotlin, java }

    indirect enum Shape: Equatable {
        case string, int, double, bool, null, any
        case array(Shape)
        case object([Field])
        case optional(Shape)
    }
    struct Field: Equatable { let key: String; var shape: Shape }

    static func infer(_ value: JSONValue) -> Shape {
        switch value {
        case .null: return .null
        case .bool: return .bool
        case .string: return .string
        case .number(let raw): return raw.contains { ".eE".contains($0) } ? .double : .int
        case .array(let items):
            guard let first = items.first else { return .array(.any) }
            return .array(items.dropFirst().reduce(infer(first)) { merge($0, infer($1)) })
        case .object(let members):
            var fields: [Field] = []
            for member in members where !fields.contains(where: { $0.key == member.key }) {
                fields.append(Field(key: member.key, shape: infer(member.value)))
            }
            return .object(fields)
        }
    }

    static func merge(_ a: Shape, _ b: Shape) -> Shape {
        if a == b { return a }
        switch (a, b) {
        case (.optional(let x), .optional(let y)): return optional(merge(x, y))
        case (.null, let x), (let x, .null): return optional(x)
        case (.optional(let x), let y), (let y, .optional(let x)): return optional(merge(x, y))
        case (.int, .double), (.double, .int): return .double
        case (.array(let x), .array(let y)):
            if x == .any { return b }
            if y == .any { return a }
            return .array(merge(x, y))
        case (.object(let x), .object(let y)):
            var fields = x.map { field in
                y.first { $0.key == field.key }.map { Field(key: field.key, shape: merge(field.shape, $0.shape)) }
                    ?? Field(key: field.key, shape: optional(field.shape))
            }
            for field in y where !x.contains(where: { $0.key == field.key }) {
                fields.append(Field(key: field.key, shape: optional(field.shape)))
            }
            return .object(fields)
        default: return .any
        }
    }

    static func optional(_ shape: Shape) -> Shape {
        switch shape {
        case .optional, .null: return shape
        default: return .optional(shape)
        }
    }

    public static func generate(_ value: JSONValue, language: Language, rootName: String) -> String {
        var generator = Emitter(language: language)
        let root = CaseConverter.pascal(rootName)
        let name = generator.typeName(infer(value), suggested: root.isEmpty ? "Root" : root)
        var blocks = generator.blocks
        // La racine peut être un tableau : on nomme alors le type complet.
        if case .object = infer(value) {} else {
            switch language {
            case .typescript: blocks.append("export type Root = \(name);")
            case .swift, .kotlin: blocks.append("typealias Root = \(name)")
            case .java: blocks.append("// Racine : \(name)")
            }
        }
        return blocks.joined(separator: "\n\n")
    }

    private struct Emitter {
        let language: Language
        var blocks: [String] = []
        var used = Set<String>()

        init(language: Language) { self.language = language }

        mutating func typeName(_ shape: Shape, suggested: String, boxed: Bool = false) -> String {
            switch shape {
            case .string: return language == .typescript ? "string" : "String"
            case .bool: return pick("boolean", "Bool", "Boolean", boxed ? "Boolean" : "boolean")
            case .int: return pick("number", "Int", "Long", boxed ? "Long" : "long")
            case .double: return pick("number", "Double", "Double", boxed ? "Double" : "double")
            case .any: return pick("unknown", "JSONValue", "Any", "Object")
            case .null: return pick("null", "JSONValue?", "Any?", "Object")
            case .optional(let inner):
                let name = typeName(inner, suggested: suggested, boxed: true)
                return pick("\(name) | null", "\(name)?", "\(name)?", name)
            case .array(let inner):
                let name = typeName(inner, suggested: singular(suggested), boxed: true)
                return pick(name.contains(" ") ? "(\(name))[]" : "\(name)[]", "[\(name)]", "List<\(name)>", "List<\(name)>")
            case .object(let fields): return emit(fields, suggested: suggested)
            }
        }

        func pick(_ ts: String, _ swift: String, _ kotlin: String, _ java: String) -> String {
            switch language {
            case .typescript: return ts
            case .swift: return swift
            case .kotlin: return kotlin
            case .java: return java
            }
        }

        func singular(_ name: String) -> String {
            if name.hasSuffix("ies") { return name.dropLast(3) + "y" }
            if name.hasSuffix("s"), !name.hasSuffix("ss"), name.count > 2 { return String(name.dropLast()) }
            return name + "Item"
        }

        mutating func emit(_ fields: [Field], suggested: String) -> String {
            var name = suggested.first?.isLetter == true ? suggested : "Type\(suggested)", suffix = 2
            while !used.insert(name).inserted { name = suggested + "\(suffix)"; suffix += 1 }
            // Réserve la place du parent avant ses enfants, pour lire le code de haut en bas.
            let slot = blocks.count
            blocks.append("")

            var identifiers = Set<String>()
            let rendered = fields.map { field -> (key: String, id: String, type: String) in
                let type = typeName(field.shape, suggested: CaseConverter.pascal(field.key))
                var id = CaseConverter.camel(field.key)
                if id.first?.isLetter != true { id = "field" + CaseConverter.pascal(field.key) }
                let base = id
                var suffix = 2
                while !identifiers.insert(id).inserted { id = base + "\(suffix)"; suffix += 1 }
                return (field.key, id, type)
            }
            blocks[slot] = declaration(name, rendered)
            return name
        }

        func declaration(_ name: String, _ fields: [(key: String, id: String, type: String)]) -> String {
            let reserved: Set<String> = ["class", "default", "in", "is", "public", "private", "protocol", "return", "switch",
                                         "var", "val", "func", "fun", "enum", "case", "for", "while", "if", "else", "import",
                                         "static", "self", "new", "package", "interface", "object", "when", "true", "false",
                                         "null", "nil", "this", "super", "operator", "extension", "struct", "int", "long",
                                         "double", "boolean", "void", "final", "abstract", "throw", "try", "do", "break"]
            func literal(_ key: String) -> String { "\"\(JSONText.escape(key))\"" }
            func quoted(_ id: String) -> String { reserved.contains(id) ? "`\(id)`" : id }

            switch language {
            case .typescript:
                let lines = fields.map { field -> String in
                    let bare = field.key.range(of: #"^[A-Za-z_$][A-Za-z0-9_$]*$"#, options: .regularExpression) != nil
                    return "  \(bare ? field.key : literal(field.key)): \(field.type);"
                }
                return (["export interface \(name) {"] + lines + ["}"]).joined(separator: "\n")
            case .swift:
                var lines = ["struct \(name): Codable {"] + fields.map { "    let \(quoted($0.id)): \($0.type)" }
                if fields.contains(where: { $0.id != $0.key }) {
                    lines += ["", "    enum CodingKeys: String, CodingKey {"]
                    lines += fields.map { "        case \(quoted($0.id))" + ($0.id == $0.key ? "" : " = \(literal($0.key))") }
                    lines.append("    }")
                }
                return (lines + ["}"]).joined(separator: "\n")
            case .kotlin:
                if fields.isEmpty { return "@Serializable\nclass \(name)" }
                let lines = fields.map { field -> String in
                    // Kotlin interprète « $ » dans une chaîne.
                    let key = literal(field.key).replacingOccurrences(of: "$", with: "\\$")
                    let annotation = field.id == field.key ? "" : "@SerialName(\(key)) "
                    return "    \(annotation)val \(quoted(field.id)): \(field.type)\(field.type.hasSuffix("?") ? " = null" : ""),"
                }
                return (["@Serializable", "data class \(name)("] + lines + [")"]).joined(separator: "\n")
            case .java:
                let lines = fields.map { field -> String in
                    let id = reserved.contains(field.id) ? field.id + "Value" : field.id
                    return "    " + (id == field.key ? "" : "@JsonProperty(\(literal(field.key))) ") + "\(field.type) \(id)"
                }
                return "public record \(name)(\n" + lines.joined(separator: ",\n") + "\n) {}"
            }
        }
    }
}
