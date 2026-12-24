import Testing
@testable import DevoxCore

@Suite struct CurlTests {
    @Test func options() throws {
        let request = try Curl.parse("$ curl -sSL -XPUT 'https://a.b/c?d=1' -H 'X-Id: 7' -H \"Accept:\" -u ada:s3cret -m 2.5 -k --compressed -o out.txt -d a=1 -d 'b=l'\\''été' | jq .")
        #expect(request.method == "PUT" && request.url == "https://a.b/c?d=1" && request.body == .text("a=1&b=l'été"))
        #expect(request.headers.map(\.name) == ["X-Id", "Content-Type"] && request.header("content-type") == "application/x-www-form-urlencoded")
        #expect(request.user?.password == "s3cret" && request.timeout == 2.5 && request.isInsecure && request.followsRedirects && request.notes.isEmpty)
    }

    @Test func methodsAndBodies() throws {
        #expect(try Curl.parse("curl a.b").url == "http://a.b")
        #expect(try Curl.parse("curl -I https://a.b").method == "HEAD")
        #expect(try Curl.parse("curl -G https://a.b/s --data-urlencode 'q=café & thé' -d p=2").url == "https://a.b/s?q=caf%C3%A9+%26+th%C3%A9&p=2")
        #expect(try Curl.parse("curl https://a.b --json '{\"a\":1}'").header("Accept") == "application/json")
        #expect(try Curl.parse("curl https://a.b -d @f.json").body == .file("f.json"))
        #expect(try Curl.parse("curl https://a.b -F n=v -F 'p=@/tmp/x.png;type=image/png'").body
                == .form([.init(name: "n", value: "v", isFile: false), .init(name: "p", value: "/tmp/x.png", isFile: true)]))
        #expect(try Curl.parse("curl 'https://a.b' --data-raw $'l\\'\\u00e9t\\u00e9\\n\\x41'").body == .text("l'été\nA"))
        #expect(try Curl.parse("curl https://a.b -H 'A: -d' -d -x").body == .text("-x"))
        #expect(try Curl.parse("curl -x proxy:8080 https://a.b --inconnue").notes.count == 2)
    }

    @Test func invalidCommands() {
        for bad in ["", "wget a.b", "curl", "curl 'https://a.b", "curl https://a.b -H", "curl \"x"] {
            #expect(throws: ToolError.self, "\(bad)") { try Curl.parse(bad) }
        }
    }

    @Test func code() throws {
        let command = "curl https://a.b -H 'Content-Type: application/json' -d '{\"a\":true,\"b\":null,\"é\":\"\\ud83d\\udc4b\"}'"
        let js = try Curl.generate(command, language: .javascript).code
        #expect(js.contains("body: JSON.stringify({\n    \"a\": true,\n    \"b\": null,\n    \"é\": \"👋\",\n  })") && js.contains("method: \"POST\""))
        let python = try Curl.generate(command, language: .python).code
        #expect(python.contains("requests.post(") && python.contains("\"a\": True") && python.contains("\"b\": None"))
        #expect(try Curl.generate(command, language: .java).code.contains(".method(\"POST\", HttpRequest.BodyPublishers.ofString(\"{\\\"a\\\":true"))
        // Un grand identifiant ne doit pas être arrondi.
        #expect(try Curl.generate("curl a.b --json '{\"id\":12345678901234567890}'", language: .javascript).code.contains("body: \"{\\\"id\\\":12345678901234567890}\""))
        #expect(throws: ToolError.self) { try Curl.generate("curl a.b -F a=b", language: .java) }
        #expect(try Curl.generate("curl a.b -H 'Host: x'", language: .java).code.contains("Host") == false)
    }

    @Test func detectionAndSecrets() {
        #expect(ContentDetector.toolID(for: "curl -s https://a.b/c") == "curl")
        #expect(ContentDetector.toolID(for: "curl est un outil") == "curl" || ContentDetector.toolID(for: "curl est un outil") == nil)
        #expect(ContentDetector.toolID(for: "services:\n  web:\n    image: nginx") == "yaml-json")
        #expect(ContentDetector.toolID(for: "ports:\n- 80\n- 443") == "yaml-json")
        for text in ["Nom: Ada\nVille: Ouaga", "Bonjour :\n- un\n- deux", "Host: a.b\nAccept: */*"] { #expect(ContentDetector.toolID(for: text) == nil, "\(text)") }
        #expect(SecretDetector.containsSecret("curl a.b -H 'Authorization: Bearer " + "abcdef123456'"))
        #expect(SecretDetector.containsSecret("curl -s a.b \\\n -u ada:" + "motdepasse"))
        #expect(!SecretDetector.containsSecret("curl -s https://a.b/c -H 'Accept: text/html'"))
    }
}
