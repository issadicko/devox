import CoreText
import Foundation
import ImageIO
import SQLite3
import Testing
import UniformTypeIdentifiers
@testable import DevoxCore

/// Trousseau de test, avec un refus d'accès simulé.
private final class MemoryKeyStore: KeyStore {
    var key: Data?
    var isDenied = false
    func load() throws -> Data? { if isDenied { throw ToolError("Accès refusé.") }; return key }
    func create() throws -> Data { key = newKey(); return key! }
}

@Suite final class ClipHistoryTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("devox-\(UUID().uuidString)")
    private let keys = MemoryKeyStore()
    var url: URL { folder.appendingPathComponent("history.sqlite") }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func add(_ history: ClipHistory, _ text: String, at seconds: Double = 0) {
        history.add(ClipContent(text: text), appName: "Test", appBundleID: "t", now: Date(timeIntervalSince1970: seconds))
    }

    @Test func persistsAndDeduplicates() throws {
        let history = ClipHistory(url: url, keys: keys)
        add(history, "un", at: 1); add(history, "deux", at: 2); add(history, "un", at: 3)
        #expect(history.items.map(\.text) == ["un", "deux"] && history.items[0].copies == 2)
        let reloaded = ClipHistory(url: url, keys: keys)
        #expect(reloaded.items == history.items)
        #expect(reloaded.storageError == nil)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func keepsRichTextAndImages() {
        let history = ClipHistory(url: url, keys: keys)
        history.add(ClipContent(text: "gras", rtf: Data([1]), html: Data([2, 0, 3])), appName: nil, appBundleID: nil)
        history.add(ClipContent(image: Data([9, 9]), description: "Image 1 × 1"), appName: nil, appBundleID: nil)
        let reloaded = ClipHistory(url: url, keys: keys)
        #expect(reloaded.content(of: reloaded.items[0]).image == Data([9, 9]))
        #expect(reloaded.content(of: reloaded.items[1]).html == Data([2, 0, 3]))
    }

    @Test func secretsNeverReachTheDisk() throws {
        let secret = "ghp_" + String(repeating: "z", count: 36)
        let history = ClipHistory(url: url, keys: keys)
        add(history, secret)
        #expect(history.items[0].isSecret && !history.items[0].title.contains("ghp_"))
        history.togglePin(history.items[0].id)
        history.markUsed(history.items[0].id)
        #expect(history.content(of: history.items[0]).text == secret)
        #expect(try Data(contentsOf: url).range(of: Data(secret.utf8)) == nil)
        #expect(ClipHistory(url: url, keys: keys).items.isEmpty)
    }

    private func fileContains(_ text: String) throws -> Bool { try Data(contentsOf: url).range(of: Data(text.utf8)) != nil }

    @Test func nothingReadableReachesTheDisk() throws {
        let history = ClipHistory(url: url, keys: keys)
        history.add(ClipContent(text: "phrase-tres-privee", rtf: Data("rtf-prive".utf8)), appName: "AppPrivee", appBundleID: "bundle.prive")
        history.add(ClipContent(image: Data("image-privee".utf8), description: "Image"), appName: nil, appBundleID: nil)
        history.setRecognizedText("texte-lu-prive", for: history.items[0].id)
        for text in ["phrase-tres-privee", "rtf-prive", "AppPrivee", "bundle.prive", "image-privee", "texte-lu-prive"] {
            #expect(try !fileContains(text), "\(text)")
        }
        let reloaded = ClipHistory(url: url, keys: keys)
        #expect(reloaded.items == history.items && reloaded.items[0].recognizedText == "texte-lu-prive")
        #expect(reloaded.search("lu-prive").count == 1)
        #expect(reloaded.content(of: reloaded.items[1]).rtf == Data("rtf-prive".utf8))
    }

    /// Une base de la version 1.0, écrite en clair, doit être reprise puis disparaître du fichier.
    @Test func migratesPlainHistory() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        #expect(sqlite3_open(url.path, &handle) == SQLITE_OK)
        let sql = """
            CREATE TABLE clips (id TEXT PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, created REAL NOT NULL, used REAL NOT NULL,
            app TEXT, bundle TEXT, pinned INTEGER NOT NULL, copies INTEGER NOT NULL, hash TEXT NOT NULL UNIQUE, bytes INTEGER NOT NULL,
            rich INTEGER NOT NULL, tool TEXT, rtf BLOB, html BLOB, image BLOB);
            INSERT INTO clips VALUES ('\(UUID().uuidString)','text','ancien-texte-clair',1,5,'Mail','m',1,4,'h1',18,1,NULL,NULL,CAST('html-clair' AS BLOB),NULL);
            INSERT INTO clips VALUES ('\(UUID().uuidString)','link','https://ancien.fr',1,9,NULL,NULL,0,1,'h2',17,0,NULL,NULL,NULL,NULL);
            """
        #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
        #expect(try fileContains("ancien-texte-clair"))

        let history = ClipHistory(url: url, keys: keys)
        #expect(history.storageError == nil && history.lock == nil)
        #expect(history.items.map(\.text) == ["https://ancien.fr", "ancien-texte-clair"])
        #expect(history.items[1].isPinned && history.items[1].copies == 4 && history.items[1].appName == "Mail")
        #expect(history.content(of: history.items[1]).html == Data("html-clair".utf8))
        for text in ["ancien-texte-clair", "html-clair", "ancien.fr"] { #expect(try !fileContains(text)) }
        #expect(ClipHistory(url: url, keys: keys).items == history.items)
    }

    @Test func refusedKeyLosesNothing() throws {
        add(ClipHistory(url: url, keys: keys), "ancien", at: 1)
        keys.isDenied = true
        let history = ClipHistory(url: url, keys: keys)
        #expect(history.lock == .denied("Accès refusé.") && history.items.isEmpty)
        history.add(ClipContent(text: "nouveau", html: Data([7])), appName: nil, appBundleID: nil, now: Date(timeIntervalSince1970: 2))
        #expect(history.content(of: history.items[0]).html == Data([7]))
        keys.isDenied = false
        history.unlock()
        #expect(history.lock == nil && history.items.map(\.text) == ["nouveau", "ancien"])
        let reloaded = ClipHistory(url: url, keys: keys)
        #expect(reloaded.items.map(\.text) == ["nouveau", "ancien"] && reloaded.content(of: reloaded.items[0]).html == Data([7]))
    }

    @Test func lostKeyIsNeverReplacedSilently() throws {
        add(ClipHistory(url: url, keys: keys), "ancien")
        let original = keys.key
        for wrong in [nil, Data(repeating: 1, count: 32)] {
            keys.key = wrong
            let history = ClipHistory(url: url, keys: keys)
            #expect(history.lock == .unreadable && keys.key == wrong)
        }
        keys.key = original
        #expect(ClipHistory(url: url, keys: keys).items.count == 1)
        keys.key = nil
        let history = ClipHistory(url: url, keys: keys)
        add(history, "nouveau")
        history.reset()
        #expect(history.lock == nil && ClipHistory(url: url, keys: keys).items.map(\.text) == ["nouveau"])
    }

    @Test func snippetsAreEncryptedAndSurviveClearing() throws {
        let history = ClipHistory(url: url, keys: keys)
        add(history, "copie")
        var snippet = Snippet(name: "Réponse-privée", text: "corps-du-snippet", now: Date(timeIntervalSince1970: 1))
        history.save(snippet)
        snippet.text = "corps-modifie"
        history.save(snippet)
        history.save(Snippet(name: "Autre", text: "b", now: Date(timeIntervalSince1970: 2)))
        history.markUsed(snippet: snippet.id, now: Date(timeIntervalSince1970: 3))
        history.clear(includingPinned: true)
        #expect(try !fileContains("corps-") && !fileContains("privée"))
        let reloaded = ClipHistory(url: url, keys: keys)
        #expect(reloaded.lock == nil && reloaded.items.isEmpty)
        #expect(reloaded.snippets.map(\.text) == ["corps-modifie", "b"])
        reloaded.deleteSnippet(snippet.id)
        #expect(ClipHistory(url: url, keys: keys).snippets.map(\.name) == ["Autre"])

        // Un historique vide ne doit pas faire croire qu'une nouvelle clé est sans danger.
        keys.key = nil
        let locked = ClipHistory(url: url, keys: keys)
        #expect(locked.lock == .unreadable && keys.key == nil && !locked.canSaveSnippets)
        locked.save(snippet)
        #expect(locked.snippets.isEmpty)
    }

    @Test func deletedRowLeavesTheFile() throws {
        let history = ClipHistory(url: url, keys: keys)
        add(history, "a")
        let id = history.items[0].id.uuidString
        #expect(try fileContains(id))
        history.delete(history.items[0].id)
        #expect(try !fileContains(id))
    }

    @Test func readsTextInImage() throws {
        let context = try #require(CGContext(data: nil, width: 900, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 200))
        for (index, text) in ["Erreur 404", "Fichier introuvable"].enumerated() {
            let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
            context.textPosition = CGPoint(x: 40, y: 120 - index * 80)
            CTLineDraw(line, context)
        }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        CGImageDestinationFinalize(destination)
        #expect(try TextRecognizer.text(in: data as Data) == "Erreur 404\nFichier introuvable")
        #expect(throws: (any Error).self) { try TextRecognizer.text(in: Data([1, 2, 3])) }
    }

    @Test func limitsSparePinnedItems() {
        let history = ClipHistory(url: url, keys: keys, maxItems: 3)
        add(history, "garde", at: 0)
        history.togglePin(history.items[0].id)
        for i in 1...10 { add(history, "t\(i)", at: Double(i)) }
        #expect(history.items.map(\.text) == ["t10", "t9", "t8", "garde"])
        history.maxAge = 60
        #expect(history.items.map(\.text) == ["garde"])
        #expect(ClipHistory(url: url, keys: keys).items.map(\.text) == ["garde"])
        history.clear(includingPinned: false)
        #expect(history.items.count == 1)
        history.clear(includingPinned: true)
        #expect(history.items.isEmpty)
    }

    @Test func search() {
        let history = ClipHistory(url: url, keys: keys)
        add(history, "Été à Ouaga", at: 1); add(history, "https://swift.org", at: 2); add(history, "#FF0000", at: 3)
        #expect(history.search("ete ouaga").map(\.text) == ["Été à Ouaga"])
        #expect(history.search("", filter: .link).count == 1 && history.search("", filter: .color).count == 1)
        history.togglePin(history.items[2].id)
        #expect(history.search("").first?.text == "Été à Ouaga")
    }
}
