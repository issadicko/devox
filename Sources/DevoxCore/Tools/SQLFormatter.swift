import Foundation

public enum SQLFormatter {
    enum Token: Equatable {
        case word(String), literal(String), symbol(String), lineComment(String), blockComment(String)
    }

    static let keywords: Set<String> = Set("""
    SELECT FROM WHERE AND OR NOT NULL IS IN AS ON JOIN LEFT RIGHT INNER OUTER FULL CROSS NATURAL USING GROUP BY ORDER \
    HAVING LIMIT OFFSET UNION ALL EXCEPT INTERSECT INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE ALTER DROP INDEX \
    VIEW PRIMARY KEY FOREIGN REFERENCES DEFAULT UNIQUE CHECK CONSTRAINT CASE WHEN THEN ELSE END DISTINCT BETWEEN LIKE \
    ILIKE EXISTS ASC DESC WITH RECURSIVE RETURNING OVER PARTITION FETCH NEXT ROWS ONLY TRUE FALSE BEGIN COMMIT \
    ROLLBACK EXPLAIN ANALYZE CONFLICT DO NOTHING IF REPLACE FOR LATERAL WINDOW FILTER NULLS FIRST LAST ADD COLUMN
    """.split(separator: " ").map(String.init))

    /// Clauses qui ouvrent une nouvelle ligne, les plus longues d'abord.
    static let clauses: [[String]] = [
        ["LEFT", "OUTER", "JOIN"], ["RIGHT", "OUTER", "JOIN"], ["FULL", "OUTER", "JOIN"],
        ["ON", "CONFLICT"], ["ON", "DUPLICATE"],
        ["LEFT", "JOIN"], ["RIGHT", "JOIN"], ["INNER", "JOIN"], ["FULL", "JOIN"], ["CROSS", "JOIN"], ["NATURAL", "JOIN"],
        ["GROUP", "BY"], ["ORDER", "BY"], ["UNION", "ALL"], ["INSERT", "INTO"], ["DELETE", "FROM"],
        ["SELECT", "DISTINCT"], ["SELECT"], ["FROM"], ["WHERE"], ["JOIN"], ["HAVING"], ["LIMIT"], ["OFFSET"],
        ["UNION"], ["EXCEPT"], ["INTERSECT"], ["VALUES"], ["UPDATE"], ["SET"], ["RETURNING"], ["WITH"],
    ]

    static func tokenize(_ text: String) -> [Token] {
        let chars = Array(text)
        var tokens: [Token] = []
        var i = 0
        func at(_ index: Int) -> Character? { index < chars.count ? chars[index] : nil }
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "$" || c == "@" || c == "#" }

        while i < chars.count {
            let c = chars[i], start = i
            if c.isWhitespace { i += 1; continue }
            if c == "-", at(i + 1) == "-" {
                while i < chars.count, !chars[i].isNewline { i += 1 }
                tokens.append(.lineComment(String(chars[start..<i])))
            } else if c == "/", at(i + 1) == "*" {
                i += 2
                while i < chars.count, !(chars[i] == "*" && at(i + 1) == "/") { i += 1 }
                i = min(i + 2, chars.count)
                tokens.append(.blockComment(String(chars[start..<i])))
            } else if c == "'" || c == "\"" || c == "`" {
                i += 1
                while i < chars.count {
                    if chars[i] == c {
                        if at(i + 1) == c { i += 2; continue }   // '' est une apostrophe échappée
                        break
                    }
                    i += 1
                }
                i = min(i + 1, chars.count)
                tokens.append(.literal(String(chars[start..<i])))
            } else if c.isNumber {
                while i < chars.count, isWord(chars[i]) || (chars[i] == "." && at(i + 1)?.isNumber == true) { i += 1 }
                tokens.append(.literal(String(chars[start..<i])))
            } else if isWord(c) || (c == ":" && at(i + 1).map { $0.isLetter || $0 == "_" } == true) {
                i += 1
                while i < chars.count, isWord(chars[i]) { i += 1 }
                tokens.append(.word(String(chars[start..<i])))
            } else {
                let three = String(chars[i..<min(i + 3, chars.count)]), two = String(three.prefix(2))
                if ["->>", "#>>", "<=>", "!~*"].contains(three) { i += 3 }
                else if [">=", "<=", "<>", "!=", "::", "||", "->", "#>", "@>", "<@", "&&", ":=", "~*", "!~"].contains(two) { i += 2 }
                else { i += 1 }
                tokens.append(.symbol(String(chars[start..<i])))
            }
        }
        return tokens
    }

    public static func format(_ text: String, indent: String = "  ", uppercase: Bool = true) throws -> String {
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { throw ToolError("Colle une requête SQL.") }

        /// Une parenthèse ouverte. `isBlock` : elle contient une sous-requête, donc elle a son propre niveau.
        struct Scope { var isBlock: Bool; var clause: String; var level: Int }
        var scopes = [Scope(isBlock: true, clause: "", level: 0)]
        var out = ""
        var lineLevel = 0, atLineStart = true, glueNext = false, pendingBetween = false
        var previous: Token?

        func upper(_ index: Int) -> String? {
            guard index < tokens.count, case .word(let word) = tokens[index] else { return nil }
            return word.uppercased()
        }
        func newline(_ level: Int) {
            while out.hasSuffix(" ") { out.removeLast() }
            if !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
            out += String(repeating: indent, count: level)
            lineLevel = level
            atLineStart = true
        }
        func emit(_ piece: String, spaceBefore: Bool = true) {
            if !atLineStart, !glueNext, spaceBefore { out += " " }
            out += piece
            atLineStart = false
            glueNext = false
        }
        func cased(_ word: String) -> String {
            uppercase && keywords.contains(word.uppercased()) ? word.uppercased() : word
        }

        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            let scope = scopes[scopes.count - 1]
            let level = scope.level

            // « table.from » : après un point, un mot est un identifiant.
            if scope.isBlock, previous != .symbol("."), upper(i) != nil,
               let clause = clauses.first(where: { names in
                   names.enumerated().allSatisfy { upper(i + $0.offset) == $0.element }
               }) {
                // « DO UPDATE SET » reste sur la ligne de ON CONFLICT.
                let staysInline = clause == ["UPDATE"] && upper(max(i - 1, 0)) == "DO"
                if !out.isEmpty, !staysInline { newline(level) }
                for offset in clause.indices {
                    if case .word(let word) = tokens[i + offset] { emit(cased(word)) }
                }
                i += clause.count
                previous = tokens[i - 1]
                scopes[scopes.count - 1].clause = clause[0]
                pendingBetween = false
                if clause[0] == "SELECT" || clause[0] == "SET" { newline(level + 1) }
                continue
            }

            switch token {
            case .word(let word):
                let name = word.uppercased()
                if name == "BETWEEN" { pendingBetween = true }
                if (name == "AND" || name == "OR"), scope.isBlock, ["WHERE", "HAVING"].contains(scope.clause) {
                    if name == "AND", pendingBetween { pendingBetween = false } else { newline(level + 1) }
                }
                emit(cased(word))
            case .literal(let literal): emit(literal)
            case .lineComment(let comment):
                emit(comment)
                newline(["SELECT", "SET"].contains(scope.clause) ? level + 1 : level)
            case .blockComment(let comment): emit(comment)
            case .symbol(let symbol):
                switch symbol {
                case ",":
                    emit(",", spaceBefore: false)
                    if scope.isBlock, ["SELECT", "SET"].contains(scope.clause) { newline(level + 1) }
                    else if scope.isBlock, scope.clause == "WITH" { newline(level) }
                case ";":
                    emit(";", spaceBefore: false)
                    scopes = [Scope(isBlock: true, clause: "", level: 0)]
                    if i + 1 < tokens.count { out += "\n\n"; atLineStart = true }
                case ".", "::":
                    emit(symbol, spaceBefore: false)
                    glueNext = true
                case "(":
                    var isCall = false
                    if case .word(let word)? = previous { isCall = !keywords.contains(word.uppercased()) }
                    if ["INSERT", "WITH"].contains(scope.clause) { isCall = false }
                    emit("(", spaceBefore: !isCall)
                    let isBlock = upper(i + 1) == "SELECT" || upper(i + 1) == "WITH"
                    scopes.append(Scope(isBlock: isBlock, clause: "", level: isBlock ? lineLevel + 1 : level))
                    if isBlock { newline(lineLevel + 1) } else { glueNext = true }
                case ")":
                    glueNext = false
                    if scopes.count > 1 {
                        let closed = scopes.removeLast()
                        if closed.isBlock { newline(closed.level - 1) }
                    }
                    emit(")", spaceBefore: false)
                case "-", "+":
                    emit(symbol)
                    // Signe d'un nombre (« = -1 »), et non soustraction (« a - 1 »).
                    switch previous {
                    case .symbol(let before)? where before != ")": glueNext = true
                    case .word(let before)? where keywords.contains(before.uppercased()): glueNext = true
                    default: break
                    }
                default: emit(symbol)
                }
            }
            previous = token
            i += 1
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func minify(_ text: String) -> String {
        // Un commentaire « -- » avalerait la suite une fois tout sur une ligne : il est retiré.
        var out = ""
        var previous: Token?
        for token in tokenize(text) {
            let piece: String
            switch token {
            case .lineComment, .blockComment: continue
            case .word(let s), .literal(let s), .symbol(let s): piece = s
            }
            let tight: Set<Token?> = [.symbol("("), .symbol("."), .symbol("::")]
            let closes = [",", ")", ";", ".", "::"].contains(piece)
            if !out.isEmpty, !closes, !tight.contains(previous) { out += " " }
            out += piece
            previous = token
        }
        return out
    }
}

extension SQLFormatter.Token: Hashable {}
