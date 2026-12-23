import Foundation

public enum CaseConverter {
    /// « HTTPServer2 » donne HTTP, Server2.
    static func words(_ text: String) -> [String] {
        let spaced = text
            .replacingOccurrences(of: #"(\p{Ll}|\p{N})(\p{Lu})"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"(\p{Lu})(\p{Lu}\p{Ll})"#, with: "$1 $2", options: .regularExpression)
        return spaced.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func capitalized(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst().lowercased() }
    public static func pascal(_ text: String) -> String { words(text).map(capitalized).joined() }
    public static func camel(_ text: String) -> String {
        let words = words(text)
        return (words.first?.lowercased() ?? "") + words.dropFirst().map(capitalized).joined()
    }

    public static func rows(_ text: String) -> [ResultRow] {
        func each(_ transform: ([String]) -> String) -> String {
            text.components(separatedBy: .newlines).map { transform(words($0)) }.joined(separator: "\n")
        }
        func ascii(_ word: String) -> String { word.folding(options: .diacriticInsensitive, locale: nil).lowercased() }
        return [
            ResultRow("camelCase", text.components(separatedBy: .newlines).map(camel).joined(separator: "\n")),
            ResultRow("PascalCase", each { $0.map(capitalized).joined() }),
            ResultRow("snake_case", each { $0.map { $0.lowercased() }.joined(separator: "_") }),
            ResultRow("CONSTANT_CASE", each { $0.map { $0.uppercased() }.joined(separator: "_") }),
            ResultRow("kebab-case", each { $0.map { $0.lowercased() }.joined(separator: "-") }),
            ResultRow("Train-Case", each { $0.map(capitalized).joined(separator: "-") }),
            ResultRow("dot.case", each { $0.map { $0.lowercased() }.joined(separator: ".") }),
            ResultRow("slug-pour-url", each { $0.map(ascii).joined(separator: "-") }),
            ResultRow("minuscules", text.lowercased()),
            ResultRow("MAJUSCULES", text.uppercased()),
        ]
    }
}

public enum LineTools {
    public struct Rules {
        public var sort = "none"
        public var trim = true, dropEmpty = true, unique = false
        public var prefix = "", suffix = "", separator = ""
        public init() {}
    }

    public static func apply(_ text: String, _ rules: Rules) -> String {
        var lines = text.components(separatedBy: .newlines)
        if rules.trim { lines = lines.map { $0.trimmingCharacters(in: .whitespaces) } }
        if rules.dropEmpty { lines = lines.filter { !$0.allSatisfy(\.isWhitespace) } }
        if rules.unique {
            var seen = Set<String>()
            lines = lines.filter { seen.insert($0).inserted }
        }
        switch rules.sort {
        case "asc": lines.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        case "desc": lines.sort { $0.localizedStandardCompare($1) == .orderedDescending }
        case "length": lines.sort { $0.count < $1.count }
        case "reverse": lines.reverse()
        case "shuffle": lines.shuffle()
        default: break
        }
        let separator = rules.separator.isEmpty ? "\n"
            : rules.separator.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
        return lines.map { rules.prefix + $0 + rules.suffix }.joined(separator: separator)
    }
}

public enum TextStats {
    public static func rows(_ text: String) -> [ResultRow] {
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
        let lines = text.isEmpty ? 0 : text.components(separatedBy: "\n").count
        let minutes = Double(words) / 230
        return [
            ResultRow("Caractères", "\(text.count)"),
            ResultRow("Sans espaces", "\(text.filter { !$0.isWhitespace }.count)"),
            ResultRow("Mots", "\(words)"),
            ResultRow("Lignes", "\(lines)"),
            ResultRow("Octets en UTF-8", "\(text.utf8.count)"),
            ResultRow("Unités UTF-16", "\(text.utf16.count)"),
            ResultRow("Temps de lecture", minutes < 1 ? "\(Int((minutes * 60).rounded())) s" : "\(Int(minutes.rounded())) min"),
        ]
    }
}

public enum DiffTool {
    public enum Kind: Equatable { case same, added, removed }
    public struct Line: Identifiable, Equatable {
        public let id: Int
        public let kind: Kind
        public let text: String
        public let oldNumber: Int?
        public let newNumber: Int?
    }

    public static func lines(_ old: String, _ new: String, ignoreWhitespace: Bool) -> [Line] {
        let a = old.isEmpty ? [] : old.components(separatedBy: "\n"), b = new.isEmpty ? [] : new.components(separatedBy: "\n")
        func key(_ line: String) -> String {
            ignoreWhitespace ? line.split(whereSeparator: \.isWhitespace).joined(separator: " ") : line
        }
        var removed = Set<Int>(), added = Set<Int>()
        for change in b.map(key).difference(from: a.map(key)) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var out: [Line] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                out.append(Line(id: out.count, kind: .removed, text: a[i], oldNumber: i + 1, newNumber: nil)); i += 1
            } else if j < b.count, added.contains(j) {
                out.append(Line(id: out.count, kind: .added, text: b[j], oldNumber: nil, newNumber: j + 1)); j += 1
            } else {
                out.append(Line(id: out.count, kind: .same, text: b[j], oldNumber: i + 1, newNumber: j + 1)); i += 1; j += 1
            }
        }
        return out
    }
}

public enum RegexTool {
    public struct Match: Identifiable, Equatable {
        public let id: Int
        public let range: NSRange
        public let text: String
        public let groups: [String?]
    }
    public struct Report: Equatable {
        public var matches: [Match] = []
        public var replaced: String?
        public var isTruncated = false
        public init() {}
    }

    static let matchLimit = 2000

    public static func run(pattern: String, flags: Set<Character>, text: String, replacement: String?,
                           timeout: TimeInterval = 1.5) throws -> Report {
        guard !pattern.isEmpty else { return Report() }
        var options: NSRegularExpression.Options = []
        if flags.contains("i") { options.insert(.caseInsensitive) }
        if flags.contains("m") { options.insert(.anchorsMatchLines) }
        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
        if flags.contains("x") { options.insert(.allowCommentsAndWhitespace) }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            throw ToolError("Expression invalide : vérifie les parenthèses, les crochets et les quantificateurs.")
        }
        let source = text as NSString
        var report = Report(), found: [NSTextCheckingResult] = [], timedOut = false
        let deadline = Date().addingTimeInterval(timeout)
        // Une expression comme (a+)+$ peut tourner des heures : le rappel de progression donne la main pour l'arrêter.
        regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: source.length)) { result, _, stop in
            if Date() > deadline { timedOut = true; stop.pointee = true; return }
            guard let result else { return }
            if found.count == matchLimit { report.isTruncated = true; stop.pointee = true; return }
            found.append(result)
        }
        if timedOut { throw ToolError("Recherche arrêtée après \(timeout) s. L'expression provoque trop de retours en arrière.") }
        report.matches = found.enumerated().map { index, result in
            Match(id: index, range: result.range, text: source.substring(with: result.range),
                  groups: (1..<max(result.numberOfRanges, 1)).map { group in
                      let range = result.range(at: group)
                      return range.location == NSNotFound ? nil : source.substring(with: range)
                  })
        }
        if let replacement {
            var out = "", last = 0
            for result in found {
                out += source.substring(with: NSRange(location: last, length: result.range.location - last))
                out += regex.replacementString(for: result, in: text, offset: 0, template: replacement)
                last = NSMaxRange(result.range)
            }
            report.replaced = out + source.substring(from: last)
        }
        return report
    }
}
