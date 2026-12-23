import CryptoKit
import Foundation

public enum Base64Codec {
    public static func encode(_ text: String, urlSafe: Bool) -> String {
        encode(Data(text.utf8), urlSafe: urlSafe)
    }

    static func encode(_ data: Data, urlSafe: Bool) -> String {
        let standard = data.base64EncodedString()
        guard urlSafe else { return standard }
        return standard.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Accepte les deux alphabets, avec ou sans « = » final.
    static func data(_ text: String) -> Data? {
        var clean = text.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while clean.hasSuffix("=") { clean.removeLast() }
        clean += String(repeating: "=", count: (4 - clean.count % 4) % 4)
        return Data(base64Encoded: clean)
    }

    public static func decode(_ text: String) throws -> String {
        guard let data = data(text) else { throw ToolError("Ce texte n'est pas du Base64 valide.") }
        guard let decoded = String(data: data, encoding: .utf8) else {
            throw ToolError("Le Base64 est valide, mais il contient \(data.count) octets binaires et non du texte UTF-8.")
        }
        return decoded
    }
}

public enum URLCodec {
    public static func encode(_ text: String, plusForSpace: Bool) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
        return plusForSpace ? encoded.replacingOccurrences(of: "%20", with: "+") : encoded
    }

    public static func decode(_ text: String, plusForSpace: Bool) throws -> String {
        let source = plusForSpace ? text.replacingOccurrences(of: "+", with: " ") : text
        guard let decoded = source.removingPercentEncoding else {
            throw ToolError("Une séquence « % » est incomplète ou ne forme pas de l'UTF-8.")
        }
        return decoded
    }
}

public enum HTMLCodec {
    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "©", "reg": "®",
        "trade": "™", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "sect": "§", "deg": "°", "plusmn": "±",
        "hellip": "…", "mdash": "—", "ndash": "–", "laquo": "«", "raquo": "»", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "times": "×", "divide": "÷", "larr": "←", "rarr": "→",
        "uarr": "↑", "darr": "↓", "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë", "agrave": "à", "acirc": "â",
        "ccedil": "ç", "icirc": "î", "iuml": "ï", "ocirc": "ô", "ouml": "ö", "ugrave": "ù", "ucirc": "û", "uuml": "ü",
        "Eacute": "É", "Egrave": "È", "Agrave": "À", "Ccedil": "Ç", "oelig": "œ", "aelig": "æ", "szlig": "ß", "ntilde": "ñ",
    ]

    public static func encode(_ text: String, nonASCII: Bool) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default:
                if nonASCII, !scalar.isASCII { out += "&#\(scalar.value);" } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    public static func decode(_ text: String) -> String {
        let regex = try! NSRegularExpression(pattern: "&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[A-Za-z]{2,8});")
        let source = text as NSString
        var out = "", last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            out += source.substring(with: NSRange(location: last, length: match.range.location - last))
            let body = source.substring(with: match.range(at: 1))
            var replacement = named[body]
            if body.hasPrefix("#") {
                let digits = body.dropFirst()
                let code = digits.first.map { "xX".contains($0) } == true ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                replacement = code.flatMap(UnicodeScalar.init).map(String.init)
            }
            out += replacement ?? source.substring(with: match.range)
            last = NSMaxRange(match.range)
        }
        return out + source.substring(from: last)
    }
}

public enum JWT {
    public static func inspect(_ token: String, secret: String, now: Date = Date()) throws -> [ResultRow] {
        var token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.lowercased().hasPrefix("bearer ") { token = String(token.dropFirst(7)) }
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3 else { throw ToolError("Un JWT a 3 parties séparées par des points. Ce texte en a \(parts.count).") }
        let header = try part(parts[0], name: "en-tête"), payload = try part(parts[1], name: "contenu")

        var rows: [ResultRow] = []
        if let expiry = date("exp", in: payload) {
            let expired = expiry <= now
            rows.append(ResultRow(expired ? "Expiré" : "Expire", "\(TimeTools.local(expiry)) (\(TimeTools.relative(expiry, to: now)))",
                                  tone: expired ? .bad : .good))
        } else {
            rows.append(ResultRow("Expiration", "Aucune : ce token n'expire jamais.", tone: .warning))
        }
        if let start = date("nbf", in: payload), start > now {
            rows.append(ResultRow("Valide à partir du", TimeTools.local(start), tone: .warning))
        }
        if let issued = date("iat", in: payload) { rows.append(ResultRow("Émis", TimeTools.local(issued))) }

        let algorithm = string("alg", in: header) ?? "inconnu"
        rows.append(signatureRow(algorithm: algorithm, signed: parts[0] + "." + parts[1], signature: parts[2], secret: secret))
        rows.append(ResultRow("En-tête", header.serialized(indent: "  ")))
        rows.append(ResultRow("Contenu", payload.serialized(indent: "  ")))
        return rows
    }

    private static func part(_ text: String, name: String) throws -> JSONValue {
        guard let data = Base64Codec.data(text), let json = String(data: data, encoding: .utf8),
              let value = try? JSONValue.parse(json), case .object = value else {
            throw ToolError("La partie « \(name) » n'est pas un objet JSON encodé en Base64URL.")
        }
        return value
    }

    private static func member(_ key: String, in value: JSONValue) -> JSONValue? {
        guard case .object(let members) = value else { return nil }
        return members.first { $0.key == key }?.value
    }

    private static func string(_ key: String, in value: JSONValue) -> String? {
        if case .string(let raw)? = member(key, in: value) { return JSONText.unescape(raw) }
        return nil
    }

    private static func date(_ key: String, in value: JSONValue) -> Date? {
        if case .number(let raw)? = member(key, in: value) { return Double(raw).map(Date.init(timeIntervalSince1970:)) }
        return nil
    }

    private static func signatureRow(algorithm: String, signed: String, signature: String, secret: String) -> ResultRow {
        let label = "Signature \(algorithm)"
        if algorithm.lowercased() == "none" { return ResultRow(label, "Token non signé. Ne lui fais pas confiance.", tone: .bad) }
        guard algorithm.hasPrefix("HS") else {
            return ResultRow(label, "Non vérifiée : Devox vérifie HS256, HS384 et HS512.", tone: .warning)
        }
        guard !secret.isEmpty else { return ResultRow(label, "Non vérifiée : saisis le secret pour la contrôler.", tone: .warning) }
        let key = SymmetricKey(data: Data(secret.utf8)), message = Data(signed.utf8)
        guard let expected = Base64Codec.data(signature) else { return ResultRow(label, "Signature illisible.", tone: .bad) }
        let valid: Bool
        switch algorithm {
        case "HS256": valid = HMAC<SHA256>.isValidAuthenticationCode(expected, authenticating: message, using: key)
        case "HS384": valid = HMAC<SHA384>.isValidAuthenticationCode(expected, authenticating: message, using: key)
        case "HS512": valid = HMAC<SHA512>.isValidAuthenticationCode(expected, authenticating: message, using: key)
        default: return ResultRow(label, "Algorithme inconnu.", tone: .bad)
        }
        return valid ? ResultRow(label, "Valide avec ce secret.", tone: .good)
            : ResultRow(label, "Invalide avec ce secret.", tone: .bad)
    }
}

public enum Hashes {
    public static func rows(_ text: String, key: String) -> [ResultRow] {
        let data = Data(text.utf8)
        func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 { bytes.map { String(format: "%02x", $0) }.joined() }
        if !key.isEmpty {
            let key = SymmetricKey(data: Data(key.utf8))
            return [ResultRow("HMAC-SHA256", hex(HMAC<SHA256>.authenticationCode(for: data, using: key))),
                    ResultRow("HMAC-SHA384", hex(HMAC<SHA384>.authenticationCode(for: data, using: key))),
                    ResultRow("HMAC-SHA512", hex(HMAC<SHA512>.authenticationCode(for: data, using: key))),
                    ResultRow("HMAC-SHA1", hex(HMAC<Insecure.SHA1>.authenticationCode(for: data, using: key)))]
        }
        return [ResultRow("SHA-256", hex(SHA256.hash(data: data))), ResultRow("SHA-384", hex(SHA384.hash(data: data))),
                ResultRow("SHA-512", hex(SHA512.hash(data: data))), ResultRow("SHA-1", hex(Insecure.SHA1.hash(data: data))),
                ResultRow("MD5", hex(Insecure.MD5.hash(data: data)))]
    }
}

public enum NumberBase {
    public static func rows(_ text: String, base: Int?) throws -> [ResultRow] {
        var digits = text.filter { !$0.isWhitespace && $0 != "_" }.lowercased()
        let negative = digits.hasPrefix("-")
        if negative { digits.removeFirst() }
        var radix = base ?? 10
        for (prefix, value) in [("0x", 16), ("0b", 2), ("0o", 8)] where digits.hasPrefix(prefix) && (base == nil || base == value) {
            digits.removeFirst(2)
            radix = value
        }
        if base == nil, radix == 10, digits.contains(where: { "abcdef".contains($0) }) { radix = 16 }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              digits.allSatisfy({ Int(String($0), radix: 36)! < radix }) else {
            throw ToolError("Ce n'est pas un nombre entier en base \(radix).")
        }
        guard let magnitude = UInt64(digits, radix: radix) else { throw ToolError("Ce nombre dépasse 64 bits.") }
        let sign = negative ? "-" : ""
        func grouped(_ text: String, by size: Int) -> String {
            var groups: [Substring] = [], rest = Substring(text)
            while !rest.isEmpty { groups.insert(rest.suffix(size), at: 0); rest = rest.dropLast(size) }
            return groups.joined(separator: " ")
        }
        let binary = String(magnitude, radix: 2)
        var rows = [ResultRow("Décimal", sign + String(magnitude)),
                    ResultRow("Hexadécimal", sign + "0x" + String(magnitude, radix: 16, uppercase: true)),
                    ResultRow("Octal", sign + "0o" + String(magnitude, radix: 8)),
                    ResultRow("Binaire", sign + grouped(String(repeating: "0", count: (4 - binary.count % 4) % 4) + binary, by: 4)),
                    ResultRow("Base 36", sign + String(magnitude, radix: 36))]
        if negative, magnitude <= UInt64(Int64.max) + 1 {
            rows.append(ResultRow("Complément à deux (64 bits)", "0x" + String(~magnitude &+ 1, radix: 16, uppercase: true)))
        }
        return rows
    }
}
