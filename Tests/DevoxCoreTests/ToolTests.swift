import Foundation
import Testing
@testable import DevoxCore

private func run(_ id: String, _ input: String, _ options: [String: String] = [:]) throws -> String {
    let tool = try #require(ToolCatalog.tool(id))
    var values = tool.defaults
    options.forEach { values[$0] = $1 }
    return try #require(try tool.run(input, values).copyText)
}

private func message(_ work: () throws -> Void) -> String {
    do { try work(); return "" } catch { return error.localizedDescription }
}

private func value(_ rows: [ResultRow], _ label: String) -> String? { rows.first { $0.label == label }?.value }

@Suite struct FormatTests {
    @Test func jsonKeepsNumbersOrderAndEscapes() throws {
        let source = #"{"b":1.10,"a":12345678901234567890,"c":"\u00e9\n","d":[],"e":{}}"#
        #expect(try run("json", source, ["indent": "min"]) == source)
        #expect(try run("json", #"{"b":1,"a":[1,2]}"#, ["sort": "true"]) == "{\n  \"a\": [\n    1,\n    2\n  ],\n  \"b\": 1\n}")
    }

    @Test func jsonErrorsGivePosition() {
        #expect(message { _ = try JSONValue.parse("{\n  \"a\": 1,\n}") }.hasPrefix("Ligne 3, colonne 1 : virgule en trop"))
        #expect(message { _ = try JSONValue.parse("[1, 02]") }.hasPrefix("Ligne 1, colonne 5"))
        for bad in ["", "{", "[1", "\"abc", "nul", "1 2", "{'a':1}", "[1,]", "\"\\x\"", "-", "1.", "\"\\u12\"", "\"\\"] {
            #expect(throws: ToolError.self, "\(bad)") { try JSONValue.parse(bad) }
        }
        #expect(throws: ToolError.self) { try JSONValue.parse(String(repeating: "[", count: 100_000)) }
    }

    @Test func jsonAgreesWithFoundation() throws {
        let source = #"{"a":[1,-2.5e3,true,null,"\ud83d\udc4b \"x\" \\ \/"],"é":{"z":[[],{}]}}"#
        let formatted = try run("json", source)
        let a = try JSONSerialization.jsonObject(with: Data(source.utf8)) as! NSDictionary
        let b = try JSONSerialization.jsonObject(with: Data(formatted.utf8)) as! NSDictionary
        #expect(a == b)
        #expect(JSONText.unescape(#"\ud83d\udc4b"#) == "👋")
    }

    @Test func xmlKeepsMixedContent() throws {
        let source = #"<?xml version="1.0" encoding="UTF-8"?><a x="1&amp;2" xmlns:n="urn:n"><!-- c --><n:b/><p>un <i>deux</i> trois</p><c><![CDATA[<x>]]></c></a>"#
        let pretty = try run("xml", source)
        #expect(pretty == """
        <?xml version="1.0" encoding="UTF-8"?>
        <a xmlns:n="urn:n" x="1&amp;2">
          <!-- c -->
          <n:b/>
          <p>un <i>deux</i> trois</p>
          <c><![CDATA[<x>]]></c>
        </a>
        """)
        #expect(try run("xml", pretty) == pretty)
        #expect(!(try run("xml", pretty, ["indent": "min"])).contains("\n"))
        #expect(throws: ToolError.self) { try run("xml", "<a><b></a>") }
    }

    @Test func xmlDoesNotReadExternalEntities() {
        let output = try? run("xml", #"<!DOCTYPE a [<!ENTITY x SYSTEM "file:///etc/passwd">]><a>&x;</a>"#)
        #expect(output?.contains("root:") != true)
    }

    @Test func sql() throws {
        let output = try run("sql", "select a.id, count(*) from t a left join u on u.id=a.id where a.x between 1 and 2 and b='it''s; ok' and c in (select id from z) order by a.id;")
        #expect(output == """
        SELECT
          a.id,
          count(*)
        FROM t a
        LEFT JOIN u ON u.id = a.id
        WHERE a.x BETWEEN 1 AND 2
          AND b = 'it''s; ok'
          AND c IN (
            SELECT
              id
            FROM z
          )
        ORDER BY a.id;
        """)
        let minified = try run("sql", "select 1 -- note\nfrom t", ["indent": "min"])
        #expect(minified == "select 1 from t")
        #expect(try run("sql", "insert into t (a, b) values (1, -2)") == "INSERT INTO t (a, b)\nVALUES (1, -2)")
    }

    /// Mettre en forme ne doit jamais changer les jetons de la requête.
    @Test func sqlKeepsEveryToken() throws {
        for source in [ToolCatalog.tool("sql")!.sample, "SELECT a::int, b->>'k' FROM t WHERE x = :id AND y <> $1 -- fin\nUNION ALL SELECT 1, 2",
                       "with x as (select 1), y as (select 2) select * from x, y", "insert into t(a) values (1) on conflict (a) do update set a = excluded.a",
                       "select 'é', \"Nom\", `b` /* c */ from t; delete from t where a = - 1"] {
            #expect(SQLFormatter.tokenize(try SQLFormatter.format(source, uppercase: false)) == SQLFormatter.tokenize(source))
        }
    }

    @Test func yaml() throws {
        let output = try run("json-yaml", #"{"pays":"NO","v":"1.0","no":true,"l":[{"a":1,"b":[1,2]},[3],[]],"t":"a: b","s":"deux mots"}"#)
        #expect(output == """
        pays: "NO"
        v: "1.0"
        "no": true
        l:
          - a: 1
            b:
              - 1
              - 2
          - - 3
          - []
        t: "a: b"
        s: deux mots
        """)
    }

    @Test func types() throws {
        let source = #"{"id":1,"full_name":"A","orders":[{"id":1,"total":2.5},{"id":2,"total":5,"coupon":"X"}]}"#
        let ts = try run("json-types", source)
        #expect(ts.contains("export interface Root {\n  id: number;\n  full_name: string;\n  orders: Order[];\n}"))
        #expect(ts.contains("coupon: string | null;"))
        let swift = try run("json-types", source, ["lang": "swift"])
        #expect(swift.contains("let fullName: String") && swift.contains("case fullName = \"full_name\"") && swift.contains("let total: Double"))
        #expect(try run("json-types", source, ["lang": "java"]).contains("@JsonProperty(\"full_name\") String fullName"))
        #expect(try run("json-types", source, ["lang": "kotlin"]).contains("val coupon: String? = null,"))
        #expect(try run("json-types", "[1,2]").contains("export type Root = number[];"))
    }

    @Test func csv() throws {
        let json = try run("csv", ToolCatalog.tool("csv")!.sample)
        #expect(json.contains(#""code": "01""#) && json.contains(#""population": 2415266"#) && json.contains("Bobo-Dioulasso; centre"))
        #expect(try run("csv", #"[{"a":"x,y","b":1},{"b":null,"c":"q\"r"}]"#, ["mode": "tocsv"]) == "a,b,c\n\"x,y\",1,\n,,\"q\"\"r\"")
        #expect(try CSV.parse("a,b\r\n1,\"l1\nl2\"\r\n", delimiter: ",") == [["a", "b"], ["1", "l1\nl2"]])
    }
}

@Suite struct EncodeTests {
    @Test func roundTrips() throws {
        let text = "é 👋 <a href=\"x\">&'</a> 100% \\ \t fin"
        for id in ["base64", "url", "html", "escape"] {
            #expect(try run(id, run(id, text), ["mode": "decode"]) == text, "\(id)")
        }
        #expect(try run("base64", "SGVsbG8", ["mode": "decode"]) == "Hello")
        #expect(HTMLCodec.decode("&eacute;&#233;&#xE9;&inconnu;") == "ééé&inconnu;")
        #expect(throws: ToolError.self) { try run("base64", "a", ["mode": "decode"]) }
        #expect(throws: ToolError.self) { try run("url", "%E9", ["mode": "decode"]) }
    }

    @Test func jwtSignature() throws {
        let token = ToolCatalog.tool("jwt")!.sample
        #expect(value(try JWT.inspect(token, secret: "your-256-bit-secret"), "Signature HS256")?.hasPrefix("Valide") == true)
        #expect(value(try JWT.inspect(token, secret: "faux"), "Signature HS256")?.hasPrefix("Invalide") == true)
        #expect(throws: ToolError.self) { try JWT.inspect("a.b", secret: "") }
    }

    @Test func hashes() {
        #expect(value(Hashes.rows("abc", key: ""), "MD5") == "900150983cd24fb0d6963f7d28e17f72")
        #expect(value(Hashes.rows("abc", key: ""), "SHA-256") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(value(Hashes.rows("what do ya want for nothing?", key: "Jefe"), "HMAC-SHA256") == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
    }

    @Test func bases() throws {
        #expect(value(try NumberBase.rows("0xFF", base: nil), "Binaire") == "1111 1111")
        #expect(value(try NumberBase.rows("ff", base: nil), "Décimal") == "255")
        #expect(value(try NumberBase.rows("-1", base: nil), "Complément à deux (64 bits)") == "0xFFFFFFFFFFFFFFFF")
        #expect(throws: ToolError.self) { try NumberBase.rows("129", base: 2) }
    }
}

@Suite struct GeneratorTests {
    @Test func identifiers() throws {
        #expect(UUID(uuidString: Generators.identifier(.v4)) != nil)
        let date = Date(timeIntervalSince1970: 1_645_557_742)   // vecteur de la RFC 9562
        let v7 = Generators.identifier(.v7, now: date)
        #expect(v7.hasPrefix("017f22e2-79b0-7") && UUID(uuidString: v7) != nil)
        #expect("89ab".contains(v7[v7.index(v7.startIndex, offsetBy: 19)]))
        let ulid = Generators.identifier(.ulid, now: Date(timeIntervalSince1970: 1469918176.385))
        #expect(ulid.count == 26 && ulid.hasPrefix("01ARYZ6S41"))
    }

    @Test func passwords() throws {
        for _ in 0..<200 {
            let password = try run("password", "")
            #expect(password.count == 20)
            #expect(password.contains(where: \.isUppercase) && password.contains(where: \.isNumber))
            #expect(!password.contains { "Il1O0".contains($0) })
        }
        #expect(throws: ToolError.self) { try run("password", "", ["upper": "false", "lower": "false", "numbers": "false", "symbols": "false"]) }
        #expect(WordList.french.count > 256)
        #expect(WordList.french.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isLetter } })
        #expect(try run("password", "", ["mode": "phrase"]).split(separator: "-").count == 6)
        #expect(try run("token", "").count == 64)
    }

    @Test func qr() throws {
        guard case .image(let data) = try ToolCatalog.tool("qr")!.run("https://swift.org", ToolCatalog.tool("qr")!.defaults).body else { Issue.record(); return }
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(throws: ToolError.self) { try run("qr", String(repeating: "x", count: 5000)) }
    }
}

@Suite struct TextTests {
    @Test func cases() {
        let rows = CaseConverter.rows("parseHTTPServer2 été")
        #expect(value(rows, "snake_case") == "parse_http_server2_été")
        #expect(value(rows, "slug-pour-url") == "parse-http-server2-ete")
        #expect(value(rows, "camelCase") == "parseHttpServer2Été")
    }

    @Test func lines() throws {
        #expect(try run("lines", " b10 \n\nb2\nb2", ["sort": "asc", "unique": "true", "prefix": "'", "suffix": "'", "sep": ", "]) == "'b2', 'b10'")
    }

    @Test func diff() {
        let lines = DiffTool.lines("a\nb\nc", "a\nx\nc\nd", ignoreWhitespace: false)
        #expect(lines.map(\.kind) == [.same, .removed, .added, .same, .added])
        #expect(DiffTool.lines("a  b", " a b", ignoreWhitespace: true).map(\.kind) == [.same])
    }

    @Test func regex() throws {
        let report = try RegexTool.run(pattern: #"(\w+)@(\w+)"#, flags: [], text: "a@b, c@d", replacement: "$2:$1")
        #expect(report.matches.map(\.groups) == [["a", "b"], ["c", "d"]])
        #expect(report.replaced == "b:a, d:c")
        #expect(throws: ToolError.self) { try RegexTool.run(pattern: "(", flags: [], text: "", replacement: nil) }
    }

    @Test func regexStopsOnBacktracking() {
        let start = Date()
        _ = try? RegexTool.run(pattern: "(a+)+$", flags: [], text: String(repeating: "a", count: 40) + "b", replacement: nil, timeout: 0.3)
        #expect(Date().timeIntervalSince(start) < 5)
    }
}

@Suite struct TimeAndWebTests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    @Test func timestamps() throws {
        let now = Date()
        for input in ["1767225600", "1767225600000", "1767225600000000", "2026-01-01T00:00:00Z", "2026-01-01", "01/01/2026"] {
            #expect(value(try TimeTools.rows(input, utc: true, now: now), "Secondes") == "1767225600", "\(input)")
        }
        #expect(throws: ToolError.self) { try TimeTools.rows("demain", utc: true) }
    }

    @Test func cron() throws {
        let start = Date(timeIntervalSince1970: 1_767_225_600)   // jeudi 1er janvier 2026
        #expect(try Cron("0 9 * * 1-5").nextRuns(3, after: start, calendar: utc).map { $0.timeIntervalSince(start) / 3600 } == [9, 33, 105])
        #expect(utc.component(.year, from: try Cron("0 0 29 2 *").nextRuns(1, after: start, calendar: utc)[0]) == 2028)
        #expect(try Cron("0 0 30 2 *").nextRuns(1, after: start, calendar: utc).isEmpty)
        // Le 13 du mois OU le vendredi : le 2 janvier est un vendredi.
        #expect(utc.component(.day, from: try Cron("0 0 13 * 5").nextRuns(1, after: start, calendar: utc)[0]) == 2)
        #expect(try Cron("0 9 * * 1-5").summary == "À 09:00, du lundi au vendredi.")
        #expect(try Cron("*/15 9-17 * * *").summary == "Toutes les 15 minutes, de 9 h à 17 h, tous les jours.")
        for bad in ["* * * *", "60 * * * *", "*/0 * * * *", "5-1 * * * *", "a * * * *", ", * * * *", "1- * * * *"] {
            #expect(throws: ToolError.self, "\(bad)") { try Cron(bad) }
        }
    }

    @Test func colors() throws {
        let red = try #require(RGBAColor("#f00"))
        #expect(value(red.rows, "HSL") == "hsl(0 100% 50%)")
        #expect(value(red.rows, "OKLCH") == "oklch(62.8% 0.2577 29.23)")
        #expect(RGBAColor("hsl(120, 100%, 25%)")?.hex == "#008000")
        #expect(RGBAColor("rgba(255, 0, 0, .5)")?.hex == "#FF000080")
        #expect(value(RGBAColor("#000")!.rows, "Contraste sur blanc") == "21.00:1, AAA")
        #expect(RGBAColor("#12345") == nil && RGBAColor("rgb(1,2)") == nil && RGBAColor("rgb(") == nil)
    }

    @Test func network() throws {
        let rows = try Subnet.rows("10.0.13.7/22")
        #expect(value(rows, "Réseau") == "10.0.12.0/22" && value(rows, "Diffusion") == "10.0.15.255" && value(rows, "Adresses utilisables") == "1022")
        #expect(value(try Subnet.rows("0.0.0.0/0"), "Adresses utilisables") == "4294967294")
        #expect(value(try Subnet.rows("1.2.3.4"), "Adresses utilisables") == "1")
        #expect(throws: ToolError.self) { try Subnet.rows("10.0.0.256/8") }
        #expect(value(try FileMode.rows("rwxr-xr-x"), "Octal") == "755")
        #expect(value(try FileMode.rows("4755"), "Symbolique") == "rwsr-xr-x")
        #expect(value(try FileMode.rows("-rwsr-xr-x"), "Octal") == "4755")
        #expect(value(try URLInspector.rows(ToolCatalog.tool("url-parse")!.sample), "? q") == "café")
    }
}

@Suite struct CatalogTests {
    @Test func everySampleRuns() throws {
        #expect(Set(ToolCatalog.all.map(\.id)).count == ToolCatalog.all.count)
        for tool in ToolCatalog.all {
            #expect(throws: Never.self, "\(tool.id)") { try tool.run(tool.sample, tool.defaults) }
        }
    }

    @Test func detection() {
        let cases: [(String, String?)] = [
            (#"{"a":1}"#, "json"), ("[1,2]", "json"), ("[note] à lire", nil), ("<a><b/></a>", "xml"), ("select * from t", "sql"),
            ("SELECT a\nFROM t", "sql"), ("with x as (select 1) select * from x", "sql"), ("select a colour", nil), ("#F2A20C", "color"), ("1767225600", "timestamp"), ("*/5 * * * *", "cron"), ("10.0.0.0/8", "cidr"),
            ("SGVsbG8gd29ybGQhIQ==", "base64"), ("caf%C3%A9", "url"), ("https://a.b/?q=1", "url-parse"), ("bonjour tout le monde", nil),
            (ToolCatalog.tool("jwt")!.sample, "jwt"),
        ]
        for (text, expected) in cases { #expect(ContentDetector.toolID(for: text) == expected, "\(text)") }
    }

    @Test func secrets() {
        // Les faux secrets sont assemblés ici pour ne pas déclencher les scanners de dépôt.
        for text in ["AKIA" + "IOSFODNN7EXAMPLE", "ghp_" + String(repeating: "a", count: 36), "DB_PASSWORD=" + "hunter2hunter2",
                     "postgres://moi:" + "motdepasse@db/x", "-----BEGIN RSA " + "PRIVATE KEY-----", ToolCatalog.tool("jwt")!.sample] {
            #expect(SecretDetector.containsSecret(text), "\(text)")
        }
        for text in ["mon mot de passe", "let password = readPassword()", "https://a.b/c:d", "password: short"] {
            #expect(!SecretDetector.containsSecret(text), "\(text)")
        }
    }
}
