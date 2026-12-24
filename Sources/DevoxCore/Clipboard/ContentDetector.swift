import Foundation

/// Devine quel outil convient à un texte copié. Ne propose rien en cas de doute.
public enum ContentDetector {
    static let sizeLimit = 300_000

    public static func toolID(for text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 2, text.utf8.count <= sizeLimit else { return nil }
        func matches(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

        if let first = text.first, "{[".contains(first), (try? JSONValue.parse(text)) != nil { return "json" }
        if text.first == "<", text.last == ">", matches(#"^<(\?xml|!--|!doctype|[a-z])"#) {
            return (try? XMLFormatter.format(text, indent: nil)) != nil ? "xml" : nil
        }
        if matches(#"^(select\s.+\sfrom|insert\s+into|update\s+\S+\s+set|delete\s+from|create\s+(table|index|view)|alter\s+table|with\s+\S+\s+as\s*\()"#)
            || matches(#"^select\s[\s\S]+?\sfrom\s"#) { return "sql" }
        if matches(#"^(\$ )?curl\s"#), (try? Curl.parse(text)) != nil { return "curl" }
        // « Nom: Ada » sur deux lignes peut être un e-mail ou des en-têtes HTTP. Une clé suivie d'un bloc est bien du YAML.
        if matches(#"(^|\n)[ ]*[\w."/-]+:[ ]*\n+[ ]*(- |[\w."/-]+:(\s|$))"#), (try? YAML.parse(text)) != nil { return "yaml-json" }
        guard text.count <= 4096, !text.contains("\n") else { return nil }
        if matches(#"^(bearer )?eyJ[\w-]+\.[\w-]+\.[\w-]*$"#) { return "jwt" }
        if matches(#"^https?://\S+\?\S+=\S*$"#) { return "url-parse" }
        if matches(#"^#([0-9a-f]{3}|[0-9a-f]{4}|[0-9a-f]{6}|[0-9a-f]{8})$"#) || (matches(#"^(rgb|hsl)a?\("#) && RGBAColor(text) != nil) { return "color" }
        if matches(#"^1[0-9]{9}([0-9]{3})?$"#) || matches(#"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}"#) { return "timestamp" }
        if matches(#"^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$"#) { return "cidr" }
        if text.split(separator: " ").count == 5, matches(#"^[\d*/,\- a-z]+$"#), text.contains("*"), (try? Cron(text)) != nil { return "cron" }
        if matches(#"^([^\s%]*%[0-9a-f]{2})+[^\s%]*$"#) { return "url" }
        if text.count >= 16, text.count % 4 == 0, matches(#"^[a-z0-9+/]+={1,2}$"#), (try? Base64Codec.decode(text)) != nil { return "base64" }
        return nil
    }

    /// Réglage qui rend l'outil proposé utile tout de suite : un texte déjà encodé s'ouvre en décodage.
    public static func options(for toolID: String) -> [String: String] {
        ["base64", "url"].contains(toolID) ? ["mode": "decode"] : [:]
    }
}

public enum SecretDetector {
    private static let regex = try! NSRegularExpression(pattern: [
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"\b(AKIA|ASIA)[0-9A-Z]{16}\b"#,
        #"\bgh[pousr]_[A-Za-z0-9]{30,}"#, #"\bgithub_pat_[A-Za-z0-9_]{30,}"#, #"\bglpat-[\w-]{20,}"#,
        #"\bsk-[A-Za-z0-9_-]{20,}"#, #"\b[sr]k_live_[A-Za-z0-9]{16,}"#, #"\bxox[abprs]-[A-Za-z0-9-]{10,}"#,
        #"\bAIza[\w-]{35}"#, #"\bnpm_[A-Za-z0-9]{36}"#,
        #"\beyJ[\w-]{8,}\.eyJ[\w-]{8,}\.[\w-]+"#,
        #"(?i)\b[\w]*(password|passwd|secret|api_?key|access_?token)[\w]*["']?\s*[=:]\s*["']?[^\s"'(){}<>]{8,}+(?!\()"#,
        #"://[^/\s:@]+:[^/\s:@]+@"#,
        #"(?i)authorization["']?\s*[:,]\s*["']?(bearer|basic|token)\s+[\w.~+/=-]{8,}"#,
        #"(?i)\bcurl\s(.|\n)*?\s(-u|--user)\s*["']?[^\s:"']+:[^\s"']+"#,
    ].joined(separator: "|"))

    public static func containsSecret(_ text: String) -> Bool {
        let source = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: min(source.length, 200_000))) != nil
    }
}
