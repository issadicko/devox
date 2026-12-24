import Foundation

public struct ResultRow: Identifiable, Equatable {
    public enum Tone { case neutral, good, warning, bad }
    public let id = UUID()
    public let label: String
    public let value: String
    public let tone: Tone
    public init(_ label: String, _ value: String, tone: Tone = .neutral) {
        self.label = label; self.value = value; self.tone = tone
    }
    public static func == (a: Self, b: Self) -> Bool { a.label == b.label && a.value == b.value && a.tone == b.tone }
}

public enum Syntax: String { case plain, json, xml, sql, yaml, code }

public struct ToolResult: Equatable {
    public enum Body: Equatable { case text(String, Syntax), rows([ResultRow]), image(Data) }
    public var body: Body
    public var note: String?
    public var swatch: RGBAColor?
    public init(_ body: Body, note: String? = nil, swatch: RGBAColor? = nil) {
        self.body = body; self.note = note; self.swatch = swatch
    }
    static func text(_ text: String, _ syntax: Syntax = .plain, note: String? = nil) -> ToolResult { .init(.text(text, syntax), note: note) }
    static func rows(_ rows: [ResultRow]) -> ToolResult { .init(.rows(rows)) }

    public var copyText: String? {
        switch body {
        case .text(let text, _): return text
        case .rows(let rows): return rows.map { "\($0.label) : \($0.value)" }.joined(separator: "\n")
        case .image: return nil
        }
    }
}

public struct ToolOption: Identifiable {
    public struct Choice: Identifiable {
        public let id: String, label: String
        init(_ id: String, _ label: String) { self.id = id; self.label = label }
    }
    public enum Kind {
        case choice([Choice]), toggle, number(ClosedRange<Int>), text(placeholder: String)
    }
    public let id: String
    public let label: String
    public let kind: Kind
    public let initial: String
    /// L'option n'apparaît que si une autre a l'une de ces valeurs.
    public let condition: (option: String, values: Set<String>)?

    static func choice(_ id: String, _ label: String, _ choices: [(String, String)], initial: String? = nil,
                       when condition: (String, Set<String>)? = nil) -> ToolOption {
        .init(id: id, label: label, kind: .choice(choices.map { Choice($0.0, $0.1) }), initial: initial ?? choices[0].0,
              condition: condition.map { (option: $0.0, values: $0.1) })
    }
    static func toggle(_ id: String, _ label: String, _ on: Bool = false, when condition: (String, Set<String>)? = nil) -> ToolOption {
        .init(id: id, label: label, kind: .toggle, initial: on ? "true" : "false", condition: condition.map { (option: $0.0, values: $0.1) })
    }
    static func number(_ id: String, _ label: String, _ range: ClosedRange<Int>, _ initial: Int,
                       when condition: (String, Set<String>)? = nil) -> ToolOption {
        .init(id: id, label: label, kind: .number(range), initial: "\(initial)", condition: condition.map { (option: $0.0, values: $0.1) })
    }
    static func text(_ id: String, _ label: String, _ placeholder: String, initial: String = "",
                     when condition: (String, Set<String>)? = nil) -> ToolOption {
        .init(id: id, label: label, kind: .text(placeholder: placeholder), initial: initial, condition: condition.map { (option: $0.0, values: $0.1) })
    }
}

public struct OptionValues: Equatable {
    public var values: [String: String]
    public init(_ values: [String: String] = [:]) { self.values = values }
    public subscript(_ key: String) -> String { get { values[key] ?? "" } set { values[key] = newValue } }
    func bool(_ key: String) -> Bool { self[key] == "true" }
    func int(_ key: String) -> Int { Int(self[key]) ?? 0 }
}

public struct Tool: Identifiable {
    public enum Category: String, CaseIterable, Identifiable {
        case format = "Formater", encode = "Encoder", generate = "Générer", text = "Texte", time = "Temps et web"
        public var id: String { rawValue }
    }
    public enum Interface { case transform(input: Syntax), generator, diff, regex }

    public let id: String
    public let name: String
    public let summary: String
    public let category: Category
    public let symbol: String
    public let keywords: String
    public let interface: Interface
    public let options: [ToolOption]
    public let sample: String
    /// Les résultats de cet outil sont des secrets : l'historique ne les enregistre pas.
    public let isSensitive: Bool
    /// L'outil donne un résultat utile même sans saisie.
    public let runsWhenEmpty: Bool
    public let run: @Sendable (String, OptionValues) throws -> ToolResult

    public var defaults: OptionValues { OptionValues(Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0.initial) })) }

    public func matches(_ query: String) -> Bool {
        let haystack = Self.fold("\(name) \(summary) \(keywords) \(category.rawValue)")
        return Self.fold(query).split(separator: " ").allSatisfy { haystack.contains($0) }
    }
    static func fold(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }

    init(_ id: String, _ name: String, _ summary: String, _ category: Category, symbol: String, keywords: String = "",
         interface: Interface = .transform(input: .plain), options: [ToolOption] = [], sample: String = "",
         isSensitive: Bool = false, runsWhenEmpty: Bool = false,
         run: @escaping @Sendable (String, OptionValues) throws -> ToolResult = { _, _ in .text("") }) {
        self.id = id; self.name = name; self.summary = summary; self.category = category; self.symbol = symbol
        self.keywords = keywords; self.interface = interface; self.options = options; self.sample = sample
        self.isSensitive = isSensitive; self.runsWhenEmpty = runsWhenEmpty; self.run = run
    }
}

public enum ToolCatalog {
    private static let indentation = ToolOption.choice("indent", "Mise en forme",
        [("2", "2 espaces"), ("4", "4 espaces"), ("tab", "Tabulation"), ("min", "Compact")])

    private static func indent(_ options: OptionValues) -> String? {
        switch options["indent"] {
        case "min": return nil
        case "tab": return "\t"
        case "4": return "    "
        default: return "  "
        }
    }

    private static func sizeNote(_ before: String, _ after: String) -> String {
        func size(_ text: String) -> String {
            let count = text.utf8.count
            return count < 1024 ? "\(count) o" : String(format: "%.1f Ko", locale: Locale(identifier: "fr_FR"), Double(count) / 1024)
        }
        return "\(size(before)) → \(size(after))"
    }

    private static let direction = ToolOption.choice("mode", "Sens", [("encode", "Encoder"), ("decode", "Décoder")])

    public static func tool(_ id: String) -> Tool? { all.first { $0.id == id } }

    public static let all: [Tool] = [
        // MARK: Formater
        Tool("json", "JSON", "Valide, indente ou compacte un JSON. L'erreur indique la ligne et la colonne.", .format,
             symbol: "curlybraces", keywords: "format formatter beautify minify valider pretty", interface: .transform(input: .json),
             options: [indentation, .toggle("sort", "Trier les clés")],
             sample: #"{"service":"devox","version":1.10,"actif":true,"tags":["mac","dev"],"auteur":{"nom":"Ada","id":12345678901234567890}}"#) { input, o in
            let output = try JSONValue.parse(input).serialized(indent: indent(o), sortKeys: o.bool("sort"))
            return .text(output, .json, note: "JSON valide · \(sizeNote(input, output))")
        },
        Tool("xml", "XML", "Valide, indente ou compacte un XML ou un SVG.", .format, symbol: "chevron.left.forwardslash.chevron.right",
             keywords: "format formatter beautify svg minify pom maven", interface: .transform(input: .xml), options: [indentation],
             sample: #"<?xml version="1.0" encoding="UTF-8"?><projet nom="devox"><!-- outils --><module id="1"><nom>Core</nom><actif/></module><note>Texte avec <b>du gras</b> dedans</note></projet>"#) { input, o in
            let output = try XMLFormatter.format(input, indent: indent(o))
            return .text(output, .xml, note: "XML valide · \(sizeNote(input, output))")
        },
        Tool("sql", "SQL", "Met en forme une requête SQL. La syntaxe n'est pas vérifiée.", .format, symbol: "cylinder.split.1x2",
             keywords: "format requete postgres mysql query", interface: .transform(input: .sql),
             options: [indentation, .toggle("upper", "Mots-clés en majuscules", true)],
             sample: "select u.id, u.nom, count(c.id) as total from utilisateurs u left join commandes c on c.user_id = u.id where u.actif = true and c.date between '2026-01-01' and '2026-12-31' and u.pays in ('BF','FR') group by u.id, u.nom having count(c.id) > 3 order by total desc limit 20;") { input, o in
            guard let indent = indent(o) else {
                let output = SQLFormatter.minify(input)
                return .text(output, .sql, note: "\(sizeNote(input, output)) · commentaires retirés")
            }
            return .text(try SQLFormatter.format(input, indent: indent, uppercase: o.bool("upper")), .sql)
        },
        Tool("json-yaml", "JSON → YAML", "Convertit un JSON en YAML.", .format, symbol: "list.bullet.indent",
             keywords: "convertir kubernetes docker compose yml", interface: .transform(input: .json),
             sample: #"{"services":{"web":{"image":"nginx:1.27","ports":["8080:80"],"environment":{"DEBUG":"no","PAYS":"NO"}}}}"#) { input, _ in
            .text(YAMLWriter.write(try JSONValue.parse(input)), .yaml)
        },
        Tool("yaml-json", "YAML → JSON", "Convertit un YAML en JSON. Plusieurs documents deviennent un tableau.", .format, symbol: "list.bullet.rectangle",
             keywords: "convertir kubernetes docker compose yml", interface: .transform(input: .yaml), options: [indentation],
             sample: "defaut: &defaut\n  image: nginx:1.27\n  relance: true\nservices:\n  web:\n    <<: *defaut\n    ports: [8080, \"443:443\"]\n  # pays en ISO\n  pays: NO\n  message: |\n    Bonjour\n    Ouaga\n") { input, o in
            let documents = try YAML.parse(input)
            let value = documents.count == 1 ? documents[0] : .array(documents)
            return .text(value.serialized(indent: indent(o)), .json, note: documents.count > 1 ? "\(documents.count) documents" : nil)
        },
        Tool("json-types", "JSON → Types", "Déduit les types TypeScript, Swift, Kotlin ou Java d'un exemple JSON.", .format,
             symbol: "shippingbox", keywords: "interface struct data class record codable generer code dto", interface: .transform(input: .json),
             options: [.choice("lang", "Langage", [("typescript", "TypeScript"), ("swift", "Swift"), ("kotlin", "Kotlin"), ("java", "Java")]),
                       .text("root", "Type racine", "Root", initial: "Root")],
             sample: #"{"id":42,"full_name":"Ada Lovelace","email":null,"orders":[{"id":1,"total":19.9},{"id":2,"total":5,"coupon":"NOEL"}]}"#) { input, o in
            let language = TypeGenerator.Language(rawValue: o["lang"]) ?? .typescript
            let output = TypeGenerator.generate(try JSONValue.parse(input), language: language, rootName: o["root"])
            let usesPlaceholder = language == .swift && output.contains("JSONValue")
            return .text(output, .code, note: usesPlaceholder ? "JSONValue marque un type que l'exemple ne suffit pas à déduire. À remplacer." : nil)
        },
        Tool("csv", "CSV ↔ JSON", "Convertit un CSV avec en-tête en JSON, et l'inverse.", .format, symbol: "tablecells",
             keywords: "convertir excel tsv tableau",
             options: [.choice("mode", "Sens", [("tojson", "CSV → JSON"), ("tocsv", "JSON → CSV")]),
                       .choice("sep", "Séparateur", [("auto", "Auto"), (",", "Virgule"), (";", "Point-virgule"), ("\t", "Tabulation")]),
                       .toggle("infer", "Reconnaître nombres et booléens", true, when: ("mode", ["tojson"]))],
             sample: "code;ville;population;capitale\n01;Ouagadougou;2415266;true\n02;\"Bobo-Dioulasso; centre\";904920;false") { input, o in
            let separator = o["sep"] == "auto" ? nil : o["sep"].first
            if o["mode"] == "tocsv" { return .text(try CSV.fromJSON(try JSONValue.parse(input), delimiter: separator ?? ",")) }
            let value = try CSV.toJSON(input, delimiter: separator, inferTypes: o.bool("infer"))
            guard case .array(let rows) = value else { return .text("") }
            return .text(value.serialized(indent: "  "), .json, note: "\(rows.count) ligne\(rows.count > 1 ? "s" : "")")
        },

        // MARK: Encoder
        Tool("base64", "Base64", "Encode un texte en Base64 ou le décode.", .encode, symbol: "textformat.123", keywords: "b64 decoder",
             options: [direction, .toggle("safe", "Compatible URL", when: ("mode", ["encode"]))], sample: "Bonjour Devox 👋") { input, o in
            .text(o["mode"] == "decode" ? try Base64Codec.decode(input) : Base64Codec.encode(input, urlSafe: o.bool("safe")))
        },
        Tool("url", "URL encode", "Encode ou décode les caractères réservés d'une URL.", .encode, symbol: "percent", keywords: "percent uri decode",
             options: [direction, .toggle("plus", "Espace = +")], sample: "café & thé=2 sucres?") { input, o in
            .text(o["mode"] == "decode" ? try URLCodec.decode(input, plusForSpace: o.bool("plus")) : URLCodec.encode(input, plusForSpace: o.bool("plus")))
        },
        Tool("html", "Entités HTML", "Échappe un texte pour l'insérer dans du HTML, ou décode ses entités.", .encode, symbol: "lessthan.square",
             keywords: "escape amp lt gt", options: [direction, .toggle("ascii", "Encoder aussi les accents", when: ("mode", ["encode"]))],
             sample: "<a href=\"/été\">L'été & l'hiver</a>") { input, o in
            .text(o["mode"] == "decode" ? HTMLCodec.decode(input) : HTMLCodec.encode(input, nonASCII: o.bool("ascii")))
        },
        Tool("jwt", "JWT", "Lit un token, contrôle son expiration et vérifie une signature HMAC. Rien ne quitte ton Mac.", .encode,
             symbol: "key.horizontal", keywords: "token bearer json web auth", options: [.text("secret", "Secret HMAC", "Facultatif")],
             sample: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c",
             isSensitive: true) { input, o in .rows(try JWT.inspect(input, secret: o["secret"])) },
        Tool("escape", "Échapper une chaîne", "Échappe un texte pour le coller entre guillemets dans du code, ou l'inverse.", .encode,
             symbol: "quote.closing", keywords: "escape unescape string json java backslash",
             options: [.choice("mode", "Sens", [("encode", "Échapper"), ("decode", "Rétablir")]), .toggle("quotes", "Ajouter les guillemets", when: ("mode", ["encode"]))],
             sample: "Ligne 1\nElle dit \"oui\"\tC:\\temp") { input, o in
            if o["mode"] == "decode" {
                let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                let isQuoted = trimmed.count > 1 && trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")
                return .text(JSONText.unescape(isQuoted ? String(trimmed.dropFirst().dropLast()) : input))
            }
            let escaped = JSONText.escape(input)
            return .text(o.bool("quotes") ? "\"\(escaped)\"" : escaped)
        },
        Tool("base", "Bases numériques", "Convertit un entier entre décimal, hexadécimal, octal et binaire.", .encode, symbol: "number",
             keywords: "hex binaire octal decimal radix",
             options: [.choice("base", "Base d'entrée", [("auto", "Auto"), ("2", "2"), ("8", "8"), ("10", "10"), ("16", "16")])], sample: "0xFF") { input, o in
            .rows(try NumberBase.rows(input, base: Int(o["base"])))
        },

        // MARK: Générer
        Tool("uuid", "UUID", "Génère des UUID v4, des UUID v7 triables par date ou des ULID.", .generate, symbol: "number.square",
             keywords: "guid identifiant ulid v4 v7 gen", interface: .generator,
             options: [.choice("format", "Format", [("v4", "UUID v4"), ("v7", "UUID v7"), ("ulid", "ULID")]), .number("count", "Quantité", 1...500, 5),
                       .toggle("upper", "Majuscules", when: ("format", ["v4", "v7"])), .toggle("bare", "Sans tirets", when: ("format", ["v4", "v7"]))]) { _, o in
            let format = Generators.IDFormat(rawValue: o["format"]) ?? .v4
            let ids = (0..<o.int("count")).map { _ -> String in
                var id = Generators.identifier(format)
                if format != .ulid {
                    if o.bool("bare") { id = id.replacingOccurrences(of: "-", with: "") }
                    if o.bool("upper") { id = id.uppercased() }
                }
                return id
            }
            return .text(ids.joined(separator: "\n"))
        },
        Tool("password", "Mot de passe", "Génère un mot de passe, une phrase secrète ou un code PIN.", .generate, symbol: "lock.shield",
             keywords: "password passphrase pin secret gen", interface: .generator,
             options: [.choice("mode", "Type", [("random", "Aléatoire"), ("phrase", "Phrase"), ("pin", "PIN")]),
                       .number("length", "Longueur", 8...128, 20, when: ("mode", ["random"])),
                       .number("words", "Mots", 3...12, 6, when: ("mode", ["phrase"])),
                       .number("digits", "Chiffres", 4...12, 6, when: ("mode", ["pin"])),
                       .number("count", "Quantité", 1...50, 1),
                       .toggle("upper", "A-Z", true, when: ("mode", ["random"])), .toggle("lower", "a-z", true, when: ("mode", ["random"])),
                       .toggle("numbers", "0-9", true, when: ("mode", ["random"])), .toggle("symbols", "!@#", true, when: ("mode", ["random"])),
                       .toggle("clear", "Exclure les sosies (l, 1, O, 0)", true, when: ("mode", ["random"])),
                       .text("sep", "Séparateur", "-", initial: "-", when: ("mode", ["phrase"])),
                       .toggle("caps", "Majuscule initiale", when: ("mode", ["phrase"]))], isSensitive: true) { _, o in
            let count = max(o.int("count"), 1)
            func many(_ make: () throws -> String) rethrows -> String { try (0..<count).map { _ in try make() }.joined(separator: "\n") }
            switch o["mode"] {
            case "phrase":
                let words = o.int("words"), bits = Double(words) * log2(Double(WordList.french.count))
                return .text(many { Generators.passphrase(words: words, separator: o["sep"], capitalize: o.bool("caps")) },
                             note: Generators.entropyNote(bits: bits))
            case "pin":
                let digits = o.int("digits")
                return .text(many { (0..<digits).map { _ in "\(Int.random(in: 0...9))" }.joined() },
                             note: Generators.entropyNote(bits: Double(digits) * log2(10)))
            default:
                var rules = Generators.PasswordRules()
                rules.length = o.int("length"); rules.uppercase = o.bool("upper"); rules.lowercase = o.bool("lower")
                rules.digits = o.bool("numbers"); rules.symbols = o.bool("symbols"); rules.avoidAmbiguous = o.bool("clear")
                return .text(try many { try Generators.password(rules) }, note: Generators.entropyNote(bits: Generators.entropy(rules)))
            }
        },
        Tool("token", "Clé secrète", "Génère une clé aléatoire pour une API, une session ou un fichier .env.", .generate, symbol: "key",
             keywords: "token secret api openssl rand hex", interface: .generator,
             options: [.choice("format", "Format", [("hex", "Hexadécimal"), ("base64", "Base64"), ("url", "Base64 URL")]),
                       .number("bytes", "Octets", 8...256, 32), .number("count", "Quantité", 1...50, 1)], isSensitive: true) { _, o in
            let keys = (0..<max(o.int("count"), 1)).map { _ -> String in
                let bytes = Generators.randomBytes(o.int("bytes"))
                return o["format"] == "hex" ? bytes.map { String(format: "%02x", $0) }.joined()
                    : Base64Codec.encode(Data(bytes), urlSafe: o["format"] == "url")
            }
            return .text(keys.joined(separator: "\n"), note: "\(o.int("bytes") * 8) bits aléatoires par clé")
        },
        Tool("hash", "Hash", "Calcule SHA-256, SHA-512, SHA-1 et MD5. Avec une clé, calcule un HMAC.", .generate, symbol: "grid",
             keywords: "sha256 sha512 md5 hmac checksum empreinte", options: [.text("key", "Clé HMAC", "Facultatif")], sample: "Bonjour Devox") { input, o in
            .rows(Hashes.rows(input, key: o["key"]))
        },
        Tool("qr", "QR code", "Transforme un texte ou un lien en QR code PNG.", .generate, symbol: "qrcode", keywords: "qrcode image lien",
             options: [.choice("level", "Correction d'erreur", [("L", "7 %"), ("M", "15 %"), ("Q", "25 %"), ("H", "30 %")], initial: "M")],
             sample: "https://www.swift.org") { input, o in
            .init(.image(try Generators.qrCode(input, correction: o["level"])))
        },
        Tool("lorem", "Lorem ipsum", "Génère du faux texte pour une maquette.", .generate, symbol: "text.alignleft", keywords: "faux texte maquette",
             interface: .generator, options: [.choice("unit", "Unité", [("paragraphs", "Paragraphes"), ("sentences", "Phrases"), ("words", "Mots")]),
                                              .number("count", "Quantité", 1...200, 3)]) { _, o in
            .text(Generators.loremIpsum(unit: o["unit"], count: max(o.int("count"), 1)))
        },

        // MARK: Texte
        Tool("case", "Casse", "Convertit un nom en camelCase, snake_case, kebab-case, slug et autres.", .text, symbol: "textformat",
             keywords: "camel snake kebab pascal slug majuscule minuscule", sample: "Numéro de commande client") { input, _ in .rows(CaseConverter.rows(input)) },
        Tool("diff", "Comparer", "Compare deux textes ligne par ligne.", .text, symbol: "arrow.left.arrow.right", keywords: "diff difference comparer",
             interface: .diff),
        Tool("regex", "Regex", "Teste une expression régulière et son remplacement. Moteur ICU, celui de Swift et Objective-C.", .text,
             symbol: "asterisk", keywords: "expression reguliere regexp test", interface: .regex),
        Tool("lines", "Lignes", "Trie, dédoublonne et assemble des lignes.", .text, symbol: "line.3.horizontal.decrease",
             keywords: "trier sort unique doublon join sql in",
             options: [.choice("sort", "Ordre", [("none", "Inchangé"), ("asc", "A → Z"), ("desc", "Z → A"), ("length", "Longueur"), ("reverse", "Inversé"), ("shuffle", "Hasard")]),
                       .toggle("unique", "Sans doublons"), .toggle("trim", "Retirer les espaces", true), .toggle("empty", "Retirer les lignes vides", true),
                       .text("prefix", "Avant", "'"), .text("suffix", "Après", "'"), .text("sep", "Entre", ", ou \\n")],
             sample: "fichier10\nfichier2\nfichier1\nfichier2") { input, o in
            var rules = LineTools.Rules()
            rules.sort = o["sort"]; rules.unique = o.bool("unique"); rules.trim = o.bool("trim"); rules.dropEmpty = o.bool("empty")
            rules.prefix = o["prefix"]; rules.suffix = o["suffix"]; rules.separator = o["sep"]
            return .text(LineTools.apply(input, rules))
        },
        Tool("stats", "Compteur", "Compte les caractères, les mots, les lignes et les octets.", .text, symbol: "sum",
             keywords: "compter mots caracteres longueur", sample: "Un texte court, pour voir.") { input, _ in .rows(TextStats.rows(input)) },

        // MARK: Temps et web
        Tool("timestamp", "Timestamp", "Convertit un timestamp Unix ou une date. Sans saisie, affiche l'instant présent.", .time, symbol: "clock",
             keywords: "unix epoch date heure iso", options: [.choice("zone", "Date sans fuseau", [("local", "Heure locale"), ("utc", "UTC")])],
             sample: "1767225600", runsWhenEmpty: true) { input, o in .rows(try TimeTools.rows(input, utc: o["zone"] == "utc")) },
        Tool("cron", "Cron", "Explique une expression cron et liste ses 5 prochaines exécutions.", .time, symbol: "calendar.badge.clock",
             keywords: "crontab planification schedule", sample: "*/15 9-17 * * 1-5") { input, _ in .rows(try Cron.rows(input)) },
        Tool("color", "Couleur", "Convertit HEX, RGB, HSL et OKLCH, et mesure le contraste WCAG.", .time, symbol: "paintpalette",
             keywords: "color hex rgb hsl oklch contraste swiftui css", sample: "#F2A20C") { input, _ in
            guard let color = RGBAColor(input) else { throw ToolError("Couleur inconnue. Essaie #F2A20C, rgb(242 162 12) ou hsl(39 90% 50%).") }
            return .init(.rows(color.rows), swatch: color)
        },
        Tool("url-parse", "Analyser une URL", "Découpe une URL et décode chacun de ses paramètres.", .time, symbol: "link", keywords: "query params parse",
             sample: "https://api.exemple.com:8443/v1/recherche?q=caf%C3%A9&page=2&tri=date#resultats") { input, _ in .rows(try URLInspector.rows(input)) },
        Tool("curl", "cURL → code", "Convertit une commande cURL en JavaScript, Python ou Java. La requête n'est pas envoyée.", .time, symbol: "terminal",
             keywords: "http api fetch requests httpclient request convertir",
             options: [.choice("lang", "Langage", [("javascript", "JavaScript"), ("python", "Python"), ("java", "Java")])],
             sample: "curl https://api.exemple.com/v1/clients \\\n  -H 'Content-Type: application/json' \\\n  -H 'Accept: application/json' \\\n  -d '{\"nom\": \"Ada\", \"ville\": \"Ouagadougou\", \"actif\": true}'") { input, o in
            let (code, notes) = try Curl.generate(input, language: Curl.Language(rawValue: o["lang"]) ?? .javascript)
            return .text(code, .code, note: notes.isEmpty ? nil : notes.joined(separator: " "))
        },
        Tool("cidr", "Sous-réseau IPv4", "Calcule la plage d'adresses, le masque et la taille d'un bloc CIDR.", .time, symbol: "network",
             keywords: "ip cidr masque subnet reseau", sample: "10.0.12.0/22") { input, _ in .rows(try Subnet.rows(input)) },
        Tool("chmod", "Droits chmod", "Convertit des droits Unix entre 755 et rwxr-xr-x.", .time, symbol: "lock.open", keywords: "permissions unix octal",
             sample: "755") { input, _ in .rows(try FileMode.rows(input)) },
    ]
}
