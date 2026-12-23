import Foundation

public struct RGBAColor: Equatable {
    /// Composantes de 0 à 1, en sRGB.
    public let red, green, blue, alpha: Double

    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

        if text.hasPrefix("rgb") || text.hasPrefix("hsl") {
            guard text.range(of: #"^(rgb|hsl)a?\([^()]*\)$"#, options: .regularExpression) != nil else { return nil }
            let isRGB = text.hasPrefix("rgb")
            let parts = text.drop { $0 != "(" }.dropFirst().dropLast().split { " ,/".contains($0) }.map(String.init)
            guard parts.count == 3 || parts.count == 4 else { return nil }
            func value(_ part: String, scale: Double) -> Double? {
                part.hasSuffix("%") ? Double(part.dropLast()).map { $0 / 100 } : Double(part).map { $0 / scale }
            }
            guard let alpha = parts.count == 4 ? value(parts[3], scale: 1) : 1 else { return nil }
            if isRGB {
                guard let r = value(parts[0], scale: 255), let g = value(parts[1], scale: 255), let b = value(parts[2], scale: 255) else { return nil }
                (red, green, blue, self.alpha) = (clamp(r), clamp(g), clamp(b), clamp(alpha))
            } else {
                guard let h = Double(parts[0].replacingOccurrences(of: "deg", with: "")), h.isFinite,
                      let s = value(parts[1], scale: 100), let l = value(parts[2], scale: 100) else { return nil }
                let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
                let a = clamp(s) * min(clamp(l), 1 - clamp(l))
                func channel(_ n: Double) -> Double {
                    let k = (n + hue / 30).truncatingRemainder(dividingBy: 12)
                    return clamp(l) - a * max(-1, min(k - 3, 9 - k, 1))
                }
                (red, green, blue, self.alpha) = (channel(0), channel(8), channel(4), clamp(alpha))
            }
            return
        }

        var hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
        if hex.count == 6 { hex += "ff" }
        guard hex.count == 8, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }), let value = UInt32(hex, radix: 16) else { return nil }
        func byte(_ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) / 255 }
        (red, green, blue, alpha) = (byte(24), byte(16), byte(8), byte(0))
    }

    private var bytes: [Int] { [red, green, blue].map { Int(($0 * 255).rounded()) } }

    public var hex: String {
        let base = "#" + bytes.map { String(format: "%02X", $0) }.joined()
        return alpha < 1 ? base + String(format: "%02X", Int((alpha * 255).rounded())) : base
    }

    private static func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }

    /// Luminance relative définie par WCAG 2.
    public var luminance: Double { 0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue) }

    private var hsl: (Double, Double, Double) {
        let high = max(red, green, blue), low = min(red, green, blue), delta = high - low, light = (high + low) / 2
        guard delta > 0 else { return (0, 0, light) }
        let saturation = delta / (1 - abs(2 * light - 1))
        let sector = high == red ? (green - blue) / delta : high == green ? (blue - red) / delta + 2 : (red - green) / delta + 4
        return ((sector * 60 + 360).truncatingRemainder(dividingBy: 360), saturation, light)
    }

    private var oklch: (Double, Double, Double) {
        let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let chroma = (a * a + bb * bb).squareRoot()
        let hue = chroma < 0.0005 ? 0 : (atan2(bb, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        return (lightness, chroma, hue)
    }

    public var rows: [ResultRow] {
        func number(_ value: Double, _ digits: Int) -> String {
            var text = String(format: "%.\(digits)f", value)
            if text.contains(".") {
                while text.hasSuffix("0") { text.removeLast() }
                if text.hasSuffix(".") { text.removeLast() }
            }
            return text
        }
        let (h, s, l) = hsl, (ol, oc, oh) = oklch
        let slash = alpha < 1 ? " / \(number(alpha, 2))" : ""
        func contrast(_ other: Double) -> ResultRow {
            let ratio = (max(luminance, other) + 0.05) / (min(luminance, other) + 0.05)
            let level = ratio >= 7 ? "AAA" : ratio >= 4.5 ? "AA" : ratio >= 3 ? "AA grands titres seulement" : "insuffisant"
            return ResultRow(other == 1 ? "Contraste sur blanc" : "Contraste sur noir", String(format: "%.2f:1", ratio) + ", \(level)",
                             tone: ratio >= 4.5 ? .good : ratio >= 3 ? .warning : .bad)
        }
        return [
            ResultRow("HEX", hex),
            ResultRow("RGB", "rgb(\(bytes.map(String.init).joined(separator: " "))\(slash))"),
            ResultRow("HSL", "hsl(\(number(h, 1)) \(number(s * 100, 1))% \(number(l * 100, 1))%\(slash))"),
            ResultRow("OKLCH", "oklch(\(number(ol * 100, 2))% \(number(oc, 4)) \(number(oh, 2))\(slash))"),
            ResultRow("SwiftUI", "Color(red: \(number(red, 3)), green: \(number(green, 3)), blue: \(number(blue, 3)))"
                      + (alpha < 1 ? ".opacity(\(number(alpha, 2)))" : "")),
            contrast(1), contrast(0),
        ]
    }
}

public enum URLInspector {
    public static func rows(_ text: String) throws -> [ResultRow] {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = parts.scheme else {
            throw ToolError("URL invalide. Elle doit commencer par un schéma comme https://.")
        }
        var rows = [ResultRow("Schéma", scheme)]
        if let user = parts.user { rows.append(ResultRow("Utilisateur", user)) }
        if parts.password != nil { rows.append(ResultRow("Mot de passe", "Présent en clair dans l'URL.", tone: .warning)) }
        if let host = parts.host, !host.isEmpty { rows.append(ResultRow("Hôte", host)) }
        if let port = parts.port { rows.append(ResultRow("Port", "\(port)")) }
        if !parts.path.isEmpty { rows.append(ResultRow("Chemin", parts.path)) }
        for item in parts.queryItems ?? [] { rows.append(ResultRow("? \(item.name)", item.value ?? "")) }
        if let fragment = parts.fragment { rows.append(ResultRow("Fragment", fragment)) }
        return rows
    }
}

public enum Subnet {
    public static func rows(_ text: String) throws -> [ResultRow] {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/", omittingEmptySubsequences: false)
        let octets = (parts.first ?? "").split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard (1...2).contains(parts.count), octets.count == 4, !octets.contains(nil) else {
            throw ToolError("Adresse IPv4 attendue, par exemple 10.0.12.0/22.")
        }
        guard let prefix = parts.count == 2 ? Int(parts[1]) : 32, (0...32).contains(prefix) else {
            throw ToolError("Le préfixe doit être entre 0 et 32.")
        }
        let address = octets.reduce(UInt32(0)) { $0 << 8 | UInt32($1!) }
        let mask: UInt32 = prefix == 0 ? 0 : ~UInt32(0) << UInt32(32 - prefix)
        let network = address & mask, broadcast = network | ~mask
        func dotted(_ value: UInt32) -> String { [24, 16, 8, 0].map { String((value >> $0) & 255) }.joined(separator: ".") }
        // En /31 (RFC 3021) et /32, toutes les adresses sont utilisables.
        let total = UInt64(1) << UInt64(32 - prefix), small = prefix >= 31
        let kinds: [(UInt32, Int, String)] = [
            (0x0A000000, 8, "Privée (RFC 1918)"), (0xAC100000, 12, "Privée (RFC 1918)"), (0xC0A80000, 16, "Privée (RFC 1918)"),
            (0x7F000000, 8, "Bouclage local"), (0xA9FE0000, 16, "Lien local"), (0x64400000, 10, "NAT opérateur (RFC 6598)"),
            (0xE0000000, 4, "Multicast"),
        ]
        let kind = kinds.first { address & (~UInt32(0) << UInt32(32 - $0.1)) == $0.0 }?.2 ?? "Publique ou réservée"
        return [
            ResultRow("Réseau", "\(dotted(network))/\(prefix)"),
            ResultRow("Masque", dotted(mask)),
            ResultRow("Masque inversé", dotted(~mask)),
            ResultRow("Première adresse", dotted(small ? network : network + 1)),
            ResultRow("Dernière adresse", dotted(small ? broadcast : broadcast - 1)),
            ResultRow("Diffusion", small ? "Aucune" : dotted(broadcast)),
            ResultRow("Adresses utilisables", "\(small ? total : total - 2)"),
            ResultRow("Type", kind),
        ]
    }
}

public enum FileMode {
    public static func rows(_ text: String) throws -> [ResultRow] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var mode = 0
        if text.range(of: "^[0-7]{3,4}$", options: .regularExpression) != nil {
            mode = Int(text, radix: 8)!
        } else if text.range(of: "^[-dlbcps]?([r-][w-][xsS-]){2}[r-][w-][xtT-][@+.]?$", options: .regularExpression) != nil {
            let trimmed = "@+.".contains(text.last!) ? String(text.dropLast()) : text
            for (index, character) in trimmed.suffix(9).enumerated() {
                if !"-ST".contains(character) { mode |= 1 << (8 - index) }
                if "sStT".contains(character) { mode |= 1 << (11 - index / 3) }
            }
        } else {
            throw ToolError("Écris un mode octal comme 755, ou symbolique comme rwxr-xr-x.")
        }
        var symbolic = (0..<9).map { mode & (1 << (8 - $0)) != 0 ? Array("rwx")[$0 % 3] : Character("-") }
        for (bit, index, letter) in [(11, 2, "s"), (10, 5, "s"), (9, 8, "t")] where mode & (1 << bit) != 0 {
            symbolic[index] = Character(symbolic[index] == "x" ? letter : letter.uppercased())
        }
        let octal = String(format: mode > 0o777 ? "%04o" : "%03o", mode)
        func rights(_ shift: Int) -> String {
            let names = [(4, "lire"), (2, "écrire"), (1, "exécuter")].filter { (mode >> shift) & $0.0 != 0 }.map(\.1)
            return names.isEmpty ? "aucun droit" : names.joined(separator: ", ")
        }
        var rows = [ResultRow("Octal", octal), ResultRow("Symbolique", String(symbolic)), ResultRow("Commande", "chmod \(octal) fichier"),
                    ResultRow("Propriétaire", rights(6)), ResultRow("Groupe", rights(3)),
                    ResultRow("Autres", rights(0), tone: mode & 2 != 0 ? .warning : .neutral)]
        if mode & 0o4000 != 0 { rows.append(ResultRow("Setuid", "Le fichier s'exécute avec les droits de son propriétaire.", tone: .warning)) }
        return rows
    }
}
