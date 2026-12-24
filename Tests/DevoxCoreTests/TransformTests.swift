import Testing
@testable import DevoxCore

@Suite struct TransformTests {
    private func apply(_ id: String, _ text: String) throws -> String { try #require(Transform.all.first { $0.id == id }).apply(text) }

    @Test func results() throws {
        #expect(try apply("json-min", "{ \"a\" : 1.10 }") == "{\"a\":1.10}")
        #expect(try apply("lines-sql", "b\nl'été") == "'b', 'l''été'")
        #expect(try apply("snake", "Numéro Client") == "numéro_client")
        #expect(try apply("one-line", " a\n  b\n") == "a b")
        #expect(try apply("time-iso", "1767225600") == "2026-01-01T00:00:00.000Z")
        #expect(try apply("color-rgb", "#f00") == "rgb(255 0 0)")
        #expect(try apply("jwt-payload", ToolCatalog.tool("jwt")!.sample).contains("John Doe"))
        #expect(try apply("b64-decode-typed", apply("b64", "é 👋")) == "é 👋")
        #expect(throws: ToolError.self) { try apply("json-pretty", "{") }
    }

    @Test func suggestionsFollowTheContent() {
        #expect(Transform.available(for: "{\"a\":1}", toolID: "json").first?.id == "json-pretty")
        let plain = Transform.available(for: "bonjour", toolID: nil).map(\.id)
        #expect(!plain.contains("json-pretty") && !plain.contains("lines-sort") && !plain.contains("url-decode") && plain.contains("camel"))
        #expect(Set(Transform.all.map(\.id)).count == Transform.all.count)
    }

    /// Une transformation proposée pour un exemple ne doit pas échouer dessus.
    @Test func proposedTransformsWork() {
        for tool in ToolCatalog.all where !tool.sample.isEmpty {
            for transform in Transform.available(for: tool.sample, toolID: ContentDetector.toolID(for: tool.sample)) {
                #expect(throws: Never.self, "\(tool.id) \(transform.id)") { try transform.apply(tool.sample) }
            }
        }
    }
}
