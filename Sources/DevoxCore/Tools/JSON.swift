import Foundation

/// Erreur montrée telle quelle à l'utilisateur.
public struct ToolError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Valeur JSON qui garde l'ordre des clés et l'écriture exacte des nombres et des chaînes.
/// `JSONSerialization` perd les deux : 1.10 devient 1.1 et 12345678901234567890 est arrondi.
public indirect enum JSONValue: Equatable {
    public struct Member: Equatable {
        public let rawKey: String
        public let value: JSONValue
        public var key: String { JSONText.unescape(rawKey) }
    }

    case object([Member])
    case array([JSONValue])
    /// Contenu entre guillemets, échappements compris.
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    public static func parse(_ text: String) throws -> JSONValue {
        var parser = JSONParser(text)
        return try parser.parseDocument()
    }

    /// `indent == nil` produit une version compacte.
    public func serialized(indent: String?, sortKeys: Bool = false) -> String {
        var out = ""
        write(to: &out, indent: indent, sortKeys: sortKeys, depth: 0)
        return out
    }

    private func write(to out: inout String, indent: String?, sortKeys: Bool, depth: Int) {
        func newline(_ level: Int) {
            guard let indent else { return }
            out += "\n"
            for _ in 0..<level { out += indent }
        }
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .number(let raw): out += raw
        case .string(let raw): out += "\"\(raw)\""
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                newline(depth + 1)
                item.write(to: &out, indent: indent, sortKeys: sortKeys, depth: depth + 1)
            }
            newline(depth)
            out += "]"
        case .object(let members):
            if members.isEmpty { out += "{}"; return }
            out += "{"
            let ordered = sortKeys ? members.sorted { $0.key < $1.key } : members
            for (index, member) in ordered.enumerated() {
                if index > 0 { out += "," }
                newline(depth + 1)
                out += "\"\(member.rawKey)\":"
                if indent != nil { out += " " }
                member.value.write(to: &out, indent: indent, sortKeys: sortKeys, depth: depth + 1)
            }
            newline(depth)
            out += "}"
        }
    }
}

public enum JSONText {
    public static func escape(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    /// Un échappement inconnu est recopié tel quel.
    public static func unescape(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }
        var units: [UInt16] = []
        let source = Array(raw.utf16)
        var index = 0
        while index < source.count {
            let unit = source[index]
            guard unit == 0x5C, index + 1 < source.count else {
                units.append(unit)
                index += 1
                continue
            }
            let next = source[index + 1]
            index += 2
            switch next {
            case 0x6E: units.append(0x0A)
            case 0x74: units.append(0x09)
            case 0x72: units.append(0x0D)
            case 0x62: units.append(0x08)
            case 0x66: units.append(0x0C)
            case 0x22, 0x5C, 0x2F, 0x27: units.append(next)
            case 0x75:
                if index + 4 <= source.count,
                   let hex = String(utf16CodeUnits: Array(source[index..<index + 4]), count: 4) as String?,
                   hex.allSatisfy(\.isHexDigit), let code = UInt16(hex, radix: 16) {
                    units.append(code)
                    index += 4
                } else {
                    units += [0x5C, next]
                }
            default: units += [0x5C, next]
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}

private struct JSONParser {
    /// Au-delà, la récursion risquerait de déborder la pile d'un thread secondaire (512 Ko).
    static let maxDepth = 256

    let bytes: [UInt8]
    var position = 0

    init(_ text: String) {
        var bytes = Array(text.utf8)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        self.bytes = bytes
    }

    var current: UInt8? { position < bytes.count ? bytes[position] : nil }

    func failure(_ message: String, at offset: Int? = nil) -> ToolError {
        let end = min(offset ?? position, bytes.count)
        let before = bytes[0..<end]
        let line = before.reduce(1) { $1 == 0x0A ? $0 + 1 : $0 }
        let lineStart = before.lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
        let column = String(decoding: bytes[lineStart..<end], as: UTF8.self).count + 1
        return ToolError("Ligne \(line), colonne \(column) : \(message)")
    }

    mutating func skipSpaces() {
        while let byte = current, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { position += 1 }
    }

    mutating func parseDocument() throws -> JSONValue {
        let value = try parseValue(depth: 0)
        skipSpaces()
        if current != nil { throw failure("texte en trop après la fin du JSON.") }
        return value
    }

    mutating func parseValue(depth: Int) throws -> JSONValue {
        if depth > Self.maxDepth { throw failure("plus de \(Self.maxDepth) niveaux d'imbrication.") }
        skipSpaces()
        guard let byte = current else { throw failure("le JSON s'arrête trop tôt, il manque une valeur.") }
        switch byte {
        case UInt8(ascii: "{"): return try parseObject(depth: depth)
        case UInt8(ascii: "["): return try parseArray(depth: depth)
        case UInt8(ascii: "\""): return .string(try parseString())
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(try parseNumber())
        case UInt8(ascii: "'"): throw failure("JSON exige des guillemets doubles, pas des apostrophes.")
        case UInt8(ascii: "/"): throw failure("JSON n'accepte pas les commentaires.")
        default:
            for (word, value) in [("true", JSONValue.bool(true)), ("false", .bool(false)), ("null", .null)]
            where bytes[position...].starts(with: word.utf8) {
                position += word.utf8.count
                return value
            }
            throw failure("valeur attendue.")
        }
    }

    mutating func parseObject(depth: Int) throws -> JSONValue {
        position += 1
        var members: [JSONValue.Member] = []
        skipSpaces()
        if current == UInt8(ascii: "}") { position += 1; return .object([]) }
        while true {
            skipSpaces()
            guard current == UInt8(ascii: "\"") else {
                if current == UInt8(ascii: "}") { throw failure("virgule en trop avant « } ».") }
                throw failure("clé entre guillemets doubles attendue.")
            }
            let key = try parseString()
            skipSpaces()
            guard current == UInt8(ascii: ":") else { throw failure("« : » attendu après la clé.") }
            position += 1
            members.append(.init(rawKey: key, value: try parseValue(depth: depth + 1)))
            skipSpaces()
            switch current {
            case UInt8(ascii: ","): position += 1
            case UInt8(ascii: "}"): position += 1; return .object(members)
            case nil: throw failure("l'objet n'est pas fermé, il manque « } ».")
            default: throw failure("« , » ou « } » attendu.")
            }
        }
    }

    mutating func parseArray(depth: Int) throws -> JSONValue {
        position += 1
        var items: [JSONValue] = []
        skipSpaces()
        if current == UInt8(ascii: "]") { position += 1; return .array([]) }
        while true {
            skipSpaces()
            if current == UInt8(ascii: "]") { throw failure("virgule en trop avant « ] ».") }
            items.append(try parseValue(depth: depth + 1))
            skipSpaces()
            switch current {
            case UInt8(ascii: ","): position += 1
            case UInt8(ascii: "]"): position += 1; return .array(items)
            case nil: throw failure("le tableau n'est pas fermé, il manque « ] ».")
            default: throw failure("« , » ou « ] » attendu.")
            }
        }
    }

    mutating func parseString() throws -> String {
        let opening = position
        position += 1
        let start = position
        while let byte = current {
            switch byte {
            case UInt8(ascii: "\""):
                let raw = String(decoding: bytes[start..<position], as: UTF8.self)
                position += 1
                return raw
            case UInt8(ascii: "\\"):
                let next = position + 1 < bytes.count ? bytes[position + 1] : 0
                if next == UInt8(ascii: "u") {
                    let hex = bytes.dropFirst(position + 2).prefix(4)
                    guard hex.count == 4, hex.allSatisfy({ Character(UnicodeScalar($0)).isHexDigit }) else {
                        throw failure("« \\u » exige 4 chiffres hexadécimaux.")
                    }
                    position += 6
                } else if "\"\\/bfnrt".utf8.contains(next) {
                    position += 2
                } else {
                    throw failure("échappement inconnu.")
                }
            case 0..<0x20:
                throw failure("caractère de contrôle ou retour à la ligne interdit dans une chaîne.")
            default: position += 1
            }
        }
        throw failure("la chaîne ouverte ici n'est pas fermée.", at: opening)
    }

    mutating func parseNumber() throws -> String {
        let start = position
        func isDigit(_ byte: UInt8?) -> Bool { byte.map { (0x30...0x39).contains($0) } ?? false }
        if current == UInt8(ascii: "-") { position += 1 }
        guard isDigit(current) else { throw failure("chiffre attendu après « - ».") }
        if current == UInt8(ascii: "0") {
            position += 1
            if isDigit(current) { throw failure("un nombre ne commence pas par un zéro.", at: start) }
        }
        while isDigit(current) { position += 1 }
        if current == UInt8(ascii: ".") {
            position += 1
            guard isDigit(current) else { throw failure("chiffre attendu après « . ».") }
            while isDigit(current) { position += 1 }
        }
        if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
            position += 1
            if current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { position += 1 }
            guard isDigit(current) else { throw failure("chiffre attendu dans l'exposant.") }
            while isDigit(current) { position += 1 }
        }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }
}
