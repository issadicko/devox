import Foundation

/// Lit un YAML et le convertit en `JSONValue`.
///
/// Suit YAML 1.2 : `no` et `yes` sont du texte, pas des booléens. Les ancres, alias, fusions `<<` et blocs `|` et `>` sont pris en charge.
/// Une liste ou un objet comme clé ne l'est pas, car JSON n'a pas d'équivalent.
public enum YAML {
    /// Un document par bloc séparé par `---`.
    public static func parse(_ text: String) throws -> [JSONValue] {
        var text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var documents: [(offset: Int, lines: [[Character]])] = [(0, [])]
        var hasMarker = false
        for (number, line) in text.components(separatedBy: "\n").enumerated() {
            let isBlankSoFar = documents[documents.count - 1].lines.allSatisfy(YAMLParser.isBlank)
            if line == "---" || line.hasPrefix("--- ") {
                // Le premier « --- » ouvre le premier document, il ne le termine pas.
                if hasMarker || !isBlankSoFar { documents.append((number, [])) }
                else { documents[documents.count - 1] = (number, []) }
                hasMarker = true
                documents[documents.count - 1].lines.append(Array("   " + line.dropFirst(3)))
            } else if line == "..." {
                hasMarker = false
                documents.append((number + 1, []))
            } else if line.hasPrefix("%"), isBlankSoFar, !hasMarker {
                documents[documents.count - 1].lines.append([])
            } else {
                documents[documents.count - 1].lines.append(Array(line))
            }
        }
        if documents.count > 1, documents[documents.count - 1].lines.allSatisfy(YAMLParser.isBlank) { documents.removeLast() }
        return try documents.map { document in
            var parser = YAMLParser(lines: document.lines, offset: document.offset)
            return try parser.parseDocument()
        }
    }
}

private struct YAMLParser {
    static let maxDepth = 64
    /// Dix lignes d'alias imbriqués peuvent décrire des milliards de valeurs (« billion laughs »).
    static let maxNodes = 500_000

    var lines: [[Character]]
    let offset: Int
    /// Position de lecture : ligne, puis colonne pour les textes entre guillemets et les collections `[]` et `{}`.
    var row = 0, column = 0
    var anchors: [String: (value: JSONValue, nodes: Int)] = [:]
    var nodes = 0, depth = 0

    init(lines: [[Character]], offset: Int) { self.lines = lines; self.offset = offset }

    // MARK: Outils

    static func isBlank(_ line: [Character]) -> Bool { line.first { $0 != " " && $0 != "\t" }.map { $0 == "#" } ?? true }
    static func isEmpty(_ line: [Character]) -> Bool { line.allSatisfy { $0 == " " || $0 == "\t" } }
    static func indent(_ line: [Character]) -> Int { line.firstIndex { $0 != " " } ?? line.count }

    func failure(_ message: String) -> ToolError { ToolError("Ligne \(offset + min(row, max(lines.count - 1, 0)) + 1) : \(message)") }

    mutating func count(_ amount: Int = 1) throws {
        nodes += amount
        if nodes > Self.maxNodes { throw failure("les alias produisent plus de \(Self.maxNodes) valeurs.") }
    }

    mutating func skipBlank() throws {
        while row < lines.count, Self.isBlank(lines[row]) { row += 1 }
        if row < lines.count, lines[row][Self.indent(lines[row])] == "\t" { throw failure("YAML interdit les tabulations dans l'indentation.") }
    }

    func isSpace(_ line: [Character], _ index: Int) -> Bool { index >= line.count || line[index] == " " || line[index] == "\t" }
    func isSequence(_ line: [Character], _ index: Int) -> Bool { index < line.count && line[index] == "-" && isSpace(line, index + 1) }

    /// « ? clé » puis « : valeur » sur la ligne suivante : la forme longue des clés.
    func isExplicitKey(_ line: [Character], _ index: Int) -> Bool { index < line.count && line[index] == "?" && isSpace(line, index + 1) }
    func isMapping(_ line: [Character], _ index: Int) -> Bool { isExplicitKey(line, index) || keyEnd(line, index) != nil }

    /// Colonne du « : » si une clé commence ici.
    func keyEnd(_ line: [Character], _ start: Int) -> Int? {
        var i = start
        while i < line.count, line[i] == "&" || line[i] == "!" {
            while !isSpace(line, i) { i += 1 }
            while i < line.count, isSpace(line, i) { i += 1 }
        }
        guard i < line.count else { return nil }
        if line[i] == "\"" || line[i] == "'" {
            let quote = line[i]
            i += 1
            while i < line.count {
                if quote == "\"", line[i] == "\\" { i += 2; continue }
                if line[i] == quote {
                    if quote == "'", i + 1 < line.count, line[i + 1] == "'" { i += 2; continue }
                    break
                }
                i += 1
            }
            i += 1
            while i < line.count, isSpace(line, i) { i += 1 }
            return i < line.count && line[i] == ":" && isSpace(line, i + 1) ? i : nil
        }
        if "[]{},#|>@`%".contains(line[i]) { return nil }
        while i < line.count {
            if line[i] == "#", i > start, isSpace(line, i - 1) { return nil }
            if line[i] == ":", isSpace(line, i + 1) { return i }
            i += 1
        }
        return nil
    }

    // MARK: Blocs

    mutating func parseDocument() throws -> JSONValue {
        try skipBlank()
        guard row < lines.count else { return .null }
        let value = try parseBlock(parent: -1)
        try skipBlank()
        if row < lines.count { throw failure("contenu inattendu. Vérifie l'indentation.") }
        return value
    }

    /// Lit la valeur qui commence sur la ligne courante, à sa première colonne non vide.
    mutating func parseBlock(parent: Int) throws -> JSONValue {
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maxDepth { throw failure("plus de \(Self.maxDepth) niveaux d'imbrication.") }
        let line = lines[row], start = Self.indent(line)
        if isSequence(line, start) { return try parseSequence(start) }
        if isMapping(line, start) { return try parseMapping(start) }
        return try parseValue(parent: parent, from: start, allowsCompact: false, allowsSameIndentSequence: false)
    }

    mutating func parseSequence(_ indent: Int) throws -> JSONValue {
        var items: [JSONValue] = []
        try count()
        while true {
            try skipBlank()
            guard row < lines.count, Self.indent(lines[row]) == indent, isSequence(lines[row], indent) else { break }
            items.append(try parseValue(parent: indent, from: indent + 1, allowsCompact: true, allowsSameIndentSequence: false))
        }
        if row < lines.count, Self.indent(lines[row]) > indent { throw failure("indentation inattendue.") }
        return .array(items)
    }

    mutating func parseMapping(_ indent: Int) throws -> JSONValue {
        var members: [JSONValue.Member] = [], seen = Set<String>(), merged: [JSONValue] = []
        try count()
        while true {
            try skipBlank()
            guard row < lines.count, Self.indent(lines[row]) == indent else { break }
            let line = lines[row]
            if isExplicitKey(line, indent) {
                let key = JSONText.unescape(try keyText(try parseValue(parent: indent, from: indent + 1, allowsCompact: true, allowsSameIndentSequence: false)))
                try skipBlank()
                var value = JSONValue.null
                if row < lines.count, Self.indent(lines[row]) == indent, lines[row][indent] == ":", isSpace(lines[row], indent + 1) {
                    value = try parseValue(parent: indent, from: indent + 1, allowsCompact: true, allowsSameIndentSequence: true)
                }
                guard seen.insert(key).inserted else { throw failure("la clé « \(key) » apparaît deux fois.") }
                members.append(.init(rawKey: JSONText.escape(key), value: value))
                continue
            }
            guard let end = keyEnd(line, indent) else {
                if isSequence(line, indent) { throw failure("un élément « - » ne peut pas suivre une clé au même niveau.") }
                throw failure("« clé: valeur » attendu.")
            }
            let (key, isPlain) = try parseKey(Array(line[indent..<end]))
            let value = try parseValue(parent: indent, from: end + 1, allowsCompact: false, allowsSameIndentSequence: true)
            if key == "<<", isPlain { merged.append(value); continue }
            guard seen.insert(key).inserted else { throw failure("la clé « \(key) » apparaît deux fois.") }
            members.append(.init(rawKey: JSONText.escape(key), value: value))
        }
        if row < lines.count, Self.indent(lines[row]) > indent { throw failure("indentation inattendue.") }
        return .object(try merge(merged, into: members, seen: seen))
    }

    /// Une clé écrite dans l'objet l'emporte sur la même clé venue de `<<`.
    func merge(_ sources: [JSONValue], into members: [JSONValue.Member], seen: Set<String>) throws -> [JSONValue.Member] {
        var members = members, seen = seen
        for source in sources {
            let objects: [JSONValue]
            if case .array(let items) = source { objects = items } else { objects = [source] }
            for object in objects {
                guard case .object(let inherited) = object else { throw failure("« << » attend un objet ou une liste d'objets.") }
                for member in inherited where seen.insert(member.key).inserted { members.append(member) }
            }
        }
        return members
    }

    mutating func parseKey(_ text: [Character]) throws -> (key: String, isPlain: Bool) {
        var text = String(text).trimmingCharacters(in: .whitespaces), anchor: String?
        while let first = text.first, first == "&" || first == "!" {
            let token = text.prefix { !$0.isWhitespace }
            if first == "&" { anchor = String(token.dropFirst()) }
            text = text.dropFirst(token.count).trimmingCharacters(in: .whitespaces)
        }
        var isPlain = true
        if let quote = text.first, quote == "\"" || quote == "'" {
            var reader = YAMLParser(lines: [Array(text)], offset: offset + row)
            text = try reader.parseQuoted()
            isPlain = false
        }
        if let anchor { anchors[anchor] = (.string(JSONText.escape(text)), 1) }
        return (text, isPlain)
    }

    mutating func parseValue(parent: Int, from start: Int, allowsCompact: Bool, allowsSameIndentSequence: Bool) throws -> JSONValue {
        let line = lines[row]
        var position = start
        func skipSpaces() { while position < line.count, isSpace(line, position) { position += 1 } }
        skipSpaces()

        if allowsCompact, position < line.count, isSequence(line, position) || isMapping(line, position) {
            // « - a: 1 » : le tiret est remplacé par une espace, et la suite se lit comme un bloc ordinaire.
            lines[row] = Array(repeating: " ", count: position) + line[position...]
            return try parseBlock(parent: parent)
        }

        var anchor: String?, tag: String?
        while position < line.count, line[position] == "&" || line[position] == "!" {
            let end = line[position...].firstIndex { $0 == " " || $0 == "\t" } ?? line.count
            let token = String(line[position..<end])
            if token.hasPrefix("&") { anchor = String(token.dropFirst()) } else { tag = token }
            position = end
            skipSpaces()
        }

        let before = nodes
        var value: JSONValue
        if position >= line.count || line[position] == "#" {
            row += 1
            try skipBlank()
            let next = row < lines.count ? Self.indent(lines[row]) : -1
            if next > parent || (allowsSameIndentSequence && next == parent && row < lines.count && isSequence(lines[row], next)) {
                value = try parseBlock(parent: parent)
            } else {
                try count()
                value = tag == "!!str" || tag == "!" ? .string("") : .null
            }
        } else if line[position] == "|" || line[position] == ">" {
            try count()
            value = Self.tagged(try parseBlockScalar(parent: parent, from: position), tag)
        } else if "\"'[{*".contains(line[position]) {
            column = position
            value = try parseFlow(tag: tag)
            let rest = Array(lines[row][min(column, lines[row].count)...])
            if !Self.isEmpty(rest), !(Self.isBlank(rest) && isSpace(rest, 0)) { throw failure("texte inattendu après la valeur.") }
            row += 1
        } else {
            try count()
            value = Self.typed(try parsePlain(parent: parent, from: position), tag: tag)
        }
        if let anchor { anchors[anchor] = (value, nodes - before) }
        return value
    }

    // MARK: Textes sans guillemets

    mutating func parsePlain(parent: Int, from start: Int) throws -> String {
        let forbidden: Set<Character> = [",", "]", "}", "@", "`", "%"]
        if forbidden.contains(lines[row][start]) { throw failure("un texte ne peut pas commencer par « \(lines[row][start]) ». Ajoute des guillemets.") }
        var text = "", breaks = 0, isFirst = true
        while row < lines.count {
            let line = lines[row]
            if !isFirst {
                if Self.isEmpty(line) { breaks += 1; row += 1; continue }
                if Self.isBlank(line) || Self.indent(line) <= parent { break }
            }
            var piece = Array(line[(isFirst ? start : 0)...])
            let comment = piece.indices.first { piece[$0] == "#" && $0 > 0 && isSpace(piece, $0 - 1) }
            if let comment { piece = Array(piece[..<comment]) }
            let content = String(piece).trimmingCharacters(in: .whitespaces)
            if content.contains(": ") || content.contains(":\t") || content.hasSuffix(":") {
                throw failure("« : » inattendu dans une valeur. Ajoute des guillemets ou vérifie l'indentation.")
            }
            if !isFirst { text += breaks == 0 ? " " : String(repeating: "\n", count: breaks) }
            text += content
            breaks = 0
            isFirst = false
            row += 1
            if comment != nil { break }
        }
        return text
    }

    /// Un texte entre guillemets n'est converti que si un tag le demande : `!!int "3"`.
    static func tagged(_ text: String, _ tag: String?) -> JSONValue {
        guard let tag, ["!!int", "!!float", "!!bool", "!!null"].contains(tag) else { return .string(JSONText.escape(text)) }
        return typed(text, tag: tag)
    }

    static func typed(_ text: String, tag: String? = nil) -> JSONValue {
        let string = JSONValue.string(JSONText.escape(text))
        if let tag, !["!!int", "!!float", "!!bool", "!!null"].contains(tag) { return string }
        switch text {
        case "", "~", "null", "Null", "NULL": return .null
        case "true", "True", "TRUE": return .bool(true)
        case "false", "False", "FALSE": return .bool(false)
        default: break
        }
        func matches(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if matches("^0x[0-9a-fA-F]+$"), let value = UInt64(text.dropFirst(2), radix: 16) { return .number(String(value)) }
        if matches("^0o[0-7]+$"), let value = UInt64(text.dropFirst(2), radix: 8) { return .number(String(value)) }
        // « 0644 » vaut 420 en YAML 1.1 et 644 en YAML 1.2. Dans le doute, il reste du texte.
        guard matches(#"^[-+]?((0|[1-9][0-9]*)(\.[0-9]*)?|\.[0-9]+)([eE][-+]?[0-9]+)?$"#) else { return string }
        var number = text.hasPrefix("+") ? String(text.dropFirst()) : text
        if number.hasPrefix(".") { number = "0" + number }
        if number.hasPrefix("-.") { number = "-0" + number.dropFirst() }
        // JSON exige un chiffre après le point.
        number = number.replacingOccurrences(of: #"\.(?=$|[eE])"#, with: ".0", options: .regularExpression)
        return .number(number)
    }

    // MARK: Blocs de texte | et >

    mutating func parseBlockScalar(parent: Int, from start: Int) throws -> String {
        let isFolded = lines[row][start] == ">"
        let header = String(lines[row][(start + 1)...]).components(separatedBy: " #")[0].trimmingCharacters(in: .whitespaces)
        var chomping: Character?, explicit: Int?
        for character in header {
            if "+-".contains(character), chomping == nil { chomping = character }
            else if let digit = character.wholeNumberValue, digit > 0, explicit == nil { explicit = digit }
            else { throw failure("« \(header) » n'est pas valide après « \(isFolded ? ">" : "|") ».") }
        }
        row += 1

        var indent = explicit.map { max(parent, 0) + $0 }
        if indent == nil, let first = lines[row...].first(where: { !Self.isEmpty($0) }), Self.indent(first) > parent { indent = Self.indent(first) }
        var content: [String] = []
        while row < lines.count {
            let line = lines[row]
            guard let indent, Self.indent(line) >= indent || Self.isEmpty(line) else {
                if indent == nil, Self.isEmpty(line) { content.append(""); row += 1; continue }
                break
            }
            content.append(String(line.dropFirst(indent)))
            row += 1
        }
        var trailing = 0
        while content.last == "" { content.removeLast(); trailing += 1 }

        var text = ""
        if isFolded {
            var breaks = 0, wasIndented = false, isFirst = true
            for line in content {
                if line.isEmpty { breaks += 1; continue }
                let isIndented = line.first == " " || line.first == "\t"
                if isFirst { text += String(repeating: "\n", count: breaks) }
                // Une ligne plus indentée garde ses retours : c'est souvent du code.
                else if isIndented || wasIndented { text += String(repeating: "\n", count: breaks + 1) }
                else { text += breaks == 0 ? " " : String(repeating: "\n", count: breaks) }
                text += line
                (breaks, wasIndented, isFirst) = (0, isIndented, false)
            }
        } else { text = content.joined(separator: "\n") }

        switch chomping {
        case "-": return text
        case "+": return text + String(repeating: "\n", count: trailing + (content.isEmpty ? 0 : 1))
        default: return content.isEmpty ? "" : text + "\n"
        }
    }

    // MARK: Guillemets et collections [] {}

    var current: Character? {
        guard row < lines.count else { return nil }
        return column < lines[row].count ? lines[row][column] : "\n"
    }

    mutating func advance() {
        if column < lines[row].count { column += 1 } else { row += 1; column = 0 }
    }

    mutating func parseQuoted() throws -> String {
        let quote = current!, opening = row
        advance()
        var text = ""
        while let character = current {
            if character == quote {
                advance()
                if quote == "'", current == "'" { text.append("'"); advance(); continue }
                return text
            }
            if character == "\n" {
                while text.last == " " || text.last == "\t" { text.removeLast() }
                foldLine(into: &text)
            } else if character == "\\", quote == "\"" {
                advance()
                if current == "\n" {   // Un retour à la ligne échappé colle les deux lignes.
                    advance()
                    while current == " " || current == "\t" { advance() }
                } else { text += try parseEscape() }
            } else {
                text.append(character)
                advance()
            }
        }
        row = opening
        throw failure("le texte ouvert ici n'est pas fermé.")
    }

    mutating func foldLine(into text: inout String) {
        var breaks = 0
        while let character = current, character == "\n" || character == " " || character == "\t" {
            if character == "\n" { breaks += 1 }
            advance()
        }
        text += breaks == 1 ? " " : String(repeating: "\n", count: breaks - 1)
    }

    mutating func parseEscape() throws -> String {
        guard let code = current else { throw failure("échappement incomplet.") }
        advance()
        let simple: [Character: String] = ["0": "\0", "a": "\u{07}", "b": "\u{08}", "t": "\t", "n": "\n", "v": "\u{0B}", "f": "\u{0C}", "r": "\r",
                                           "e": "\u{1B}", " ": " ", "\"": "\"", "/": "/", "\\": "\\", "N": "\u{85}", "_": "\u{A0}",
                                           "L": "\u{2028}", "P": "\u{2029}"]
        if let value = simple[code] { return value }
        guard let length = ["x": 2, "u": 4, "U": 8][String(code)] else { throw failure("échappement « \\\(code) » inconnu.") }
        func hex() throws -> UInt32 {
            var digits = ""
            for _ in 0..<length { if let digit = current, digit != "\n" { digits.append(digit); advance() } }
            guard digits.count == length, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else {
                throw failure("« \\\(code) » exige \(length) chiffres hexadécimaux.")
            }
            return value
        }
        var value = try hex()
        // JSON écrit un émoji en deux moitiés \ud83d\udc4b, et ce JSON est aussi du YAML.
        if (0xD800..<0xDC00).contains(value), current == "\\" {
            advance(); advance()
            let low = try hex()
            guard (0xDC00..<0xE000).contains(low) else { throw failure("paire Unicode invalide.") }
            value = 0x10000 + (value - 0xD800) << 10 + (low - 0xDC00)
        }
        guard let scalar = UnicodeScalar(value) else { throw failure("caractère Unicode invalide.") }
        return String(scalar)
    }

    mutating func skipFlowSpaces() {
        while let character = current {
            if character == " " || character == "\t" || character == "\n" { advance() }
            else if character == "#", column == 0 || isSpace(lines[row], column - 1) { column = lines[row].count }
            else { return }
        }
    }

    mutating func parseFlow(tag outerTag: String? = nil) throws -> JSONValue {
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maxDepth { throw failure("plus de \(Self.maxDepth) niveaux d'imbrication.") }
        var anchor: String?, tag = outerTag
        while current == "&" || current == "!" {
            let token = readToken()
            if token.hasPrefix("&") { anchor = String(token.dropFirst()) } else { tag = token }
            skipFlowSpaces()
        }
        let before = nodes
        let value: JSONValue
        switch current {
        case "[": value = try parseFlowSequence()
        case "{": value = try parseFlowMapping()
        case "\"", "'":
            try count()
            value = Self.tagged(try parseQuoted(), tag)
        case "*":
            let name = String(readToken().dropFirst())
            guard let target = anchors[name] else { throw failure("l'ancre « \(name) » n'existe pas.") }
            try count(max(target.nodes, 1))
            value = target.value
        default:
            try count()
            value = Self.typed(try parseFlowPlain(), tag: tag)
        }
        if let anchor { anchors[anchor] = (value, nodes - before) }
        return value
    }

    mutating func readToken() -> String {
        var token = ""
        while let character = current, !" \t\n,[]{}".contains(character) { token.append(character); advance() }
        return token
    }

    mutating func parseFlowPlain() throws -> String {
        var text = ""
        while let character = current {
            if ",[]{}".contains(character) { break }
            if character == ":" {
                let next = column + 1 < lines[row].count ? lines[row][column + 1] : "\n"
                if " \t\n,[]{}".contains(next) { break }
            }
            if character == "#", text.last == " " { break }
            if character == "\n" {
                while text.last == " " { text.removeLast() }
                foldLine(into: &text)
                continue
            }
            text.append(character)
            advance()
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    mutating func parseFlowSequence() throws -> JSONValue {
        let opening = row
        try count()
        advance()
        var items: [JSONValue] = []
        while true {
            skipFlowSpaces()
            guard let character = current else { row = opening; throw failure("la liste ouverte ici n'est pas fermée par « ] ».") }
            if character == "]" { advance(); return .array(items) }
            if character == "," { throw failure("élément vide dans la liste.") }
            let item = try parseFlow()
            skipFlowSpaces()
            if current == ":" {   // [a: 1] est une liste qui contient l'objet {a: 1}.
                advance()
                skipFlowSpaces()
                items.append(.object([.init(rawKey: try keyText(item), value: try parseFlowMember())]))
                skipFlowSpaces()
            } else { items.append(item) }
            if current == "," { advance() } else if current != "]", current != nil { throw failure("« , » ou « ] » attendu.") }
        }
    }

    mutating func parseFlowMember() throws -> JSONValue {
        if current == "," || current == "}" || current == "]" || current == nil { return .null }
        return try parseFlow()
    }

    mutating func parseFlowMapping() throws -> JSONValue {
        let opening = row
        try count()
        advance()
        var members: [JSONValue.Member] = [], seen = Set<String>(), merged: [JSONValue] = []
        while true {
            skipFlowSpaces()
            guard let character = current else { row = opening; throw failure("l'objet ouvert ici n'est pas fermé par « } ».") }
            if character == "}" { advance(); return .object(try merge(merged, into: members, seen: seen)) }
            if character == "," { throw failure("clé vide dans l'objet.") }
            if isExplicitKey(lines[row], column) { advance(); skipFlowSpaces() }
            guard let character = current else { continue }
            let isPlain = character != "\"" && character != "'"
            // Le texte d'origine de la clé compte : {1.0: a} a pour clé « 1.0 ».
            let key = isPlain && !"[{*&!".contains(character) ? JSONText.escape(try parseFlowPlain()) : try keyText(try parseFlow())
            skipFlowSpaces()
            var value = JSONValue.null
            if current == ":" { advance(); skipFlowSpaces(); value = try parseFlowMember() }
            skipFlowSpaces()
            if key == "<<", isPlain { merged.append(value) } else {
                guard seen.insert(JSONText.unescape(key)).inserted else { throw failure("la clé « \(JSONText.unescape(key)) » apparaît deux fois.") }
                members.append(.init(rawKey: key, value: value))
            }
            if current == "," { advance() } else if current != "}", current != nil { throw failure("« , » ou « } » attendu.") }
        }
    }

    /// Contenu d'une clé, échappé pour JSON.
    func keyText(_ value: JSONValue) throws -> String {
        switch value {
        case .string(let raw): return raw
        case .array, .object: throw failure("une liste ou un objet ne peut pas servir de clé en JSON.")
        default: break
        }
        return JSONText.escape(value.serialized(indent: nil))
    }
}
