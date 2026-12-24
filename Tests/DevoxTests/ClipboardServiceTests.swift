import AppKit
import DevoxCore
import Testing
@testable import Devox

@MainActor
@Suite final class ClipboardServiceTests {
    let pasteboard = NSPasteboard.withUniqueName()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("devox-\(UUID().uuidString)")
    let service: ClipboardService
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    init() { service = ClipboardService(pasteboard: pasteboard, folder: folder) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func copyFromAnotherApp(_ text: String, concealed: Bool = false) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if concealed { item.setString("", forType: Self.concealed) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        service.poll()
    }

    @Test func recordsTextOnce() {
        copyFromAnotherApp("bonjour")
        service.poll()
        #expect(service.history.items.map(\.text) == ["bonjour"] && service.history.items[0].copies == 1)
    }

    @Test func ignoresConcealedText() {
        copyFromAnotherApp("motdepasse", concealed: true)
        #expect(service.history.items.isEmpty)
    }

    /// ⌘C sur un mot de passe affiché par Devox.
    @Test func hidesTextCopiedFromSensitiveTool() {
        service.showsSensitiveTool = { true }
        copyFromAnotherApp("x7!kQ")
        service.poll()
        #expect(service.history.items.isEmpty)
        #expect(pasteboard.types?.contains(Self.concealed) == true)
        #expect(pasteboard.string(forType: .string) == "x7!kQ")
    }

    @Test func sensitiveCopyStaysOut() {
        service.copy("secret", sensitive: true)
        service.poll()
        #expect(service.history.items.isEmpty && pasteboard.types?.contains(Self.concealed) == true)
    }

    @Test func restoresOldCopyWithItsFormatting() {
        let item = NSPasteboardItem()
        item.setString("gras", forType: .string)
        item.setData(Data("<b>gras</b>".utf8), forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        service.poll()
        copyFromAnotherApp("autre")
        let old = service.history.items[1]
        service.restore(old)
        service.poll()
        #expect(pasteboard.string(forType: .string) == "gras" && pasteboard.data(forType: .html) != nil)
        #expect(service.history.items.map(\.text) == ["gras", "autre"])
        service.restore(old, plainText: true)
        #expect(pasteboard.string(forType: .string) == "gras" && pasteboard.data(forType: .html) == nil)
    }

    @Test func recordsAndRestoresImages() async throws {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        pasteboard.clearContents()
        pasteboard.setData(bitmap.tiffRepresentation!, forType: .tiff)
        service.poll()
        for _ in 0..<100 where service.history.items.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let item = try #require(service.history.items.first)
        #expect(item.kind == .image && item.text == "Image 4 × 3")
        pasteboard.clearContents()
        service.restore(item)
        #expect(pasteboard.data(forType: .png) != nil)
    }

    @Test func seriesPastesCopiesInOrder() async throws {
        Toast.shared.isEnabled = false
        // Sans ce réglage, le test enverrait un vrai ⌘V à l'app ouverte.
        let pastesDirectly = Preferences.shared.pastesDirectly
        Preferences.shared.pastesDirectly = false
        defer { Preferences.shared.pastesDirectly = pastesDirectly }
        let series = SeriesController(clipboard: service)
        copyFromAnotherApp("avant")
        series.toggleCollecting()
        for text in ["un", "deux", "un"] { copyFromAnotherApp(text) }
        copyFromAnotherApp("motdepasse", concealed: true)
        series.toggleCollecting()
        copyFromAnotherApp("après")
        #expect(series.series.items.map(\.text) == ["un", "deux", "un"])
        for expected in ["un", "deux", "un", "un"] {
            series.pasteNext()
            try await Task.sleep(for: .milliseconds(60))
            service.poll()
            #expect(pasteboard.string(forType: .string) == expected)
        }
        #expect(!series.series.isActive)
        // Coller une série ne change pas l'ordre de l'historique.
        #expect(service.history.items.map(\.text) == ["après", "un", "deux", "avant"])
    }

    @Test func snippetIsNotRecorded() {
        service.copy("Bonjour Ada", isRecorded: false)
        service.poll()
        #expect(service.history.items.isEmpty && pasteboard.string(forType: .string) == "Bonjour Ada")
    }
}
