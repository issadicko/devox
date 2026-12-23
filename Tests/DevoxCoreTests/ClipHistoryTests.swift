import Foundation
import Testing
@testable import DevoxCore

@Suite final class ClipHistoryTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("devox-\(UUID().uuidString)")
    var url: URL { folder.appendingPathComponent("history.sqlite") }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func add(_ history: ClipHistory, _ text: String, at seconds: Double = 0) {
        history.add(ClipContent(text: text), appName: "Test", appBundleID: "t", now: Date(timeIntervalSince1970: seconds))
    }

    @Test func persistsAndDeduplicates() throws {
        let history = ClipHistory(url: url)
        add(history, "un", at: 1); add(history, "deux", at: 2); add(history, "un", at: 3)
        #expect(history.items.map(\.text) == ["un", "deux"] && history.items[0].copies == 2)
        let reloaded = ClipHistory(url: url)
        #expect(reloaded.items == history.items)
        #expect(reloaded.storageError == nil)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func keepsRichTextAndImages() {
        let history = ClipHistory(url: url)
        history.add(ClipContent(text: "gras", rtf: Data([1]), html: Data([2, 0, 3])), appName: nil, appBundleID: nil)
        history.add(ClipContent(image: Data([9, 9]), description: "Image 1 × 1"), appName: nil, appBundleID: nil)
        let reloaded = ClipHistory(url: url)
        #expect(reloaded.content(of: reloaded.items[0]).image == Data([9, 9]))
        #expect(reloaded.content(of: reloaded.items[1]).html == Data([2, 0, 3]))
    }

    @Test func secretsNeverReachTheDisk() throws {
        let secret = "ghp_" + String(repeating: "z", count: 36)
        let history = ClipHistory(url: url)
        add(history, secret)
        #expect(history.items[0].isSecret && !history.items[0].title.contains("ghp_"))
        history.togglePin(history.items[0].id)
        history.markUsed(history.items[0].id)
        #expect(history.content(of: history.items[0]).text == secret)
        #expect(try Data(contentsOf: url).range(of: Data(secret.utf8)) == nil)
        #expect(ClipHistory(url: url).items.isEmpty)
    }

    @Test func deletedTextLeavesTheFile() throws {
        let history = ClipHistory(url: url)
        add(history, "texte-a-oublier-12345")
        #expect(try Data(contentsOf: url).range(of: Data("texte-a-oublier-12345".utf8)) != nil)
        history.delete(history.items[0].id)
        #expect(try Data(contentsOf: url).range(of: Data("texte-a-oublier-12345".utf8)) == nil)
    }

    @Test func limitsSparePinnedItems() {
        let history = ClipHistory(url: url, maxItems: 3)
        add(history, "garde", at: 0)
        history.togglePin(history.items[0].id)
        for i in 1...10 { add(history, "t\(i)", at: Double(i)) }
        #expect(history.items.map(\.text) == ["t10", "t9", "t8", "garde"])
        history.maxAge = 60
        #expect(history.items.map(\.text) == ["garde"])
        #expect(ClipHistory(url: url).items.map(\.text) == ["garde"])
        history.clear(includingPinned: false)
        #expect(history.items.count == 1)
        history.clear(includingPinned: true)
        #expect(history.items.isEmpty)
    }

    @Test func search() {
        let history = ClipHistory(url: url)
        add(history, "Été à Ouaga", at: 1); add(history, "https://swift.org", at: 2); add(history, "#FF0000", at: 3)
        #expect(history.search("ete ouaga").map(\.text) == ["Été à Ouaga"])
        #expect(history.search("", filter: .link).count == 1 && history.search("", filter: .color).count == 1)
        history.togglePin(history.items[2].id)
        #expect(history.search("").first?.text == "Été à Ouaga")
    }
}
