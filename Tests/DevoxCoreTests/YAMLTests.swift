import Testing
@testable import DevoxCore

@Suite struct YAMLTests {
    private func json(_ yaml: String) throws -> String {
        let documents = try YAML.parse(yaml)
        return (documents.count == 1 ? documents[0] : .array(documents)).serialized(indent: nil)
    }

    @Test func structures() throws {
        #expect(try json("a: 1\nb:\n  - x\n  - y: 2\n    z: 3\n  -\n    - 1\n    - 2\nc:\n- m\n- n\n") == #"{"a":1,"b":["x",{"y":2,"z":3},[1,2]],"c":["m","n"]}"#)
        #expect(try json("- - 1\n  - 2\n- a:\n    b: 1\n") == #"[[1,2],{"a":{"b":1}}]"#)
        #expect(try json("a:\nb: ~\nc: null\n") == #"{"a":null,"b":null,"c":null}"#)
        #expect(try json("a: {x: 1, 'y z': [a, b], w}\nb: [c: 1, \"d\",\n  e]\n") == #"{"a":{"x":1,"y z":["a","b"],"w":null},"b":[{"c":1},"d","e"]}"#)
        #expect(try json("") == "null")
        #expect(try json(#"{"a": [1, "\ud83d\udc4b"], "b":{"c":null}}"#) == #"{"a":[1,"👋"],"b":{"c":null}}"#)
    }

    @Test func scalars() throws {
        let yaml = "a: no\nb: true\nc: 0644\nd: 0x1F\ne: .5\nf: 1.10\ng: 12345678901234567890\nh: +3\ni: 1.\nj: 2026-01-01\nk: 1:30\nl: .inf\nm: !!str 12\nn: \"12\"\no: http://a.b/c#d\np: x # note\nq: 0o17\n"
        #expect(try json(yaml) == #"{"a":"no","b":true,"c":"0644","d":31,"e":0.5,"f":1.10,"g":12345678901234567890,"h":3,"i":1.0,"j":"2026-01-01","k":"1:30","l":".inf","m":"12","n":"12","o":"http://a.b/c#d","p":"x","q":15}"#)
        #expect(try json("a: un\n  deux\n\n  trois\nb: \"x\n  y\\n\\\n  z\"\nc: 'l''été'\n") == #"{"a":"un deux\ntrois","b":"x y\nz","c":"l'été"}"#)
    }

    @Test func blocks() throws {
        #expect(try json("a: |\n  l1\n    l2\n\n  l3\n\nb: >-\n  un\n  deux\n\n  trois\nc: |+\n  x\n\nd: |2\n    y\ne: 1") == #"{"a":"l1\n  l2\n\nl3\n","b":"un deux\ntrois","c":"x\n\n","d":"  y\n","e":1}"#)
        #expect(try json("- |\n # pas un commentaire\n - ni une liste\n- 2") == ##"["# pas un commentaire\n- ni une liste\n",2]"##)
    }

    @Test func anchorsAndMerges() throws {
        #expect(try json("d: &d\n  a: 1\n  b: 2\ne:\n  <<: *d\n  b: 3\nf: [&x 5, *x]\n") == #"{"d":{"a":1,"b":2},"e":{"b":3,"a":1},"f":[5,5]}"#)
        #expect(try json("a: &t texte\nb: *t\n") == #"{"a":"texte","b":"texte"}"#)
    }

    @Test func documents() throws {
        #expect(try json("%YAML 1.2\n---\na: 1\n") == #"{"a":1}"#)
        #expect(try json("a: 1\n---\nb: 2\n...\n") == #"[{"a":1},{"b":2}]"#)
        #expect(try json("--- texte\n") == #""texte""#)
        #expect(try json("a: 1\r\nb: 2\r\n") == #"{"a":1,"b":2}"#)
    }

    @Test func explicitKeysAndTags() throws {
        #expect(try json("? a\n: 1\n? |\n  b\n: - x\n  - y\n? c\n") == #"{"a":1,"b\n":["x","y"],"c":null}"#)
        #expect(try json("- ? k\n  : v\n- {? '' : 1}\n- !!int \"3\"\n- !!bool >-\n  true\n") == #"[{"k":"v"},{"":1},3,true]"#)
    }

    @Test func errorsGiveTheLine() {
        func message(_ yaml: String) -> String { do { _ = try YAML.parse(yaml); return "" } catch { return error.localizedDescription } }
        #expect(message("a: 1\n\tb: 2").hasPrefix("Ligne 2 : YAML interdit les tabulations"))
        #expect(message("a: 1\na: 2").hasPrefix("Ligne 2") || message("a: 1\na: 2").contains("deux fois"))
        #expect(message("x: 1\n---\na: \"non fermé").hasPrefix("Ligne 3"))
        for bad in ["a: b: c", "a: 1\n   b: 2", "a: [1, 2", "a: {x: 1", "a: *absent", "a: 'x' y", "? [a]\n: b", "a: 1\n- b", "a: \"\\q\"", "a: @x", "a: |x\n  y", "- a\nb: 1", "a:\n  - 1\n c: 2"] {
            #expect(message(bad).hasPrefix("Ligne "), "\(bad)")
        }
    }

    @Test func hostileInputStops() {
        var bomb = "a0: &a0 [x, x, x, x, x, x, x, x, x, x]\n"
        for i in 1...12 { bomb += "a\(i): &a\(i) [" + Array(repeating: "*a\(i - 1)", count: 10).joined(separator: ", ") + "]\n" }
        #expect(throws: ToolError.self) { try YAML.parse(bomb) }
        #expect(throws: ToolError.self) { try YAML.parse(String(repeating: "[", count: 50_000)) }
        #expect(throws: ToolError.self) { try YAML.parse((0..<500).map { String(repeating: " ", count: $0) + "a:" }.joined(separator: "\n")) }
    }

    /// Ce que Devox écrit en YAML, il doit le relire à l'identique.
    @Test func roundTrip() throws {
        for source in [ToolCatalog.tool("json")!.sample, ToolCatalog.tool("json-yaml")!.sample,
                       #"{"a":"","b":" x ","c":"- d","d":"no","e":"1.0","f":["",[],{},[[1]],[{"g":null}]],"h: i":"l1\nl2 # é","-":"~","k":"x: y","l":"!t","m":"a #b"}"#] {
            let value = try JSONValue.parse(source)
            #expect(try YAML.parse(YAMLWriter.write(value)) == [value])
        }
    }
}
