import Foundation
import Testing
@testable import DevoxCore

@Suite struct SnippetTests {
    private func snippet(_ text: String) -> Snippet { Snippet(name: "", text: text) }

    @Test func fields() {
        let mail = snippet("Bonjour {prénom},\nRendez-vous le {jour=lundi} à {heure du rdv}.\n{prénom} : {date}")
        #expect(mail.fields == [.init(name: "prénom", initial: ""), .init(name: "jour", initial: "lundi"), .init(name: "heure du rdv", initial: "")])
        #expect(mail.fieldRanges.count == 5 && mail.title == "Bonjour {prénom},")
    }

    @Test func codeIsNotAField() {
        for text in ["${HOME}", "{{ nom }}", "{{nom}}", "{\"a\": 1}", "{ return 1 }", "{1}", "{}", "if (x) {\n}", "${{ github.ref }}"] {
            #expect(snippet(text).fields.isEmpty, "\(text)")
            #expect(snippet(text).render([:]) == text)
        }
    }

    @Test func rendering() {
        let utc = TimeZone(identifier: "UTC")!, date = Date(timeIntervalSince1970: 1_767_225_600)
        let result = snippet("{a}-{b=2}-{a} {date} {date-iso} {heure} [{presse-papiers}] é👋").render(["a": "{b}"], clipboard: "x{a}", now: date, zone: utc)
        #expect(result == "{b}-2-{b} 01/01/2026 2026-01-01 00:00 [x{a}] é👋")
        #expect(snippet("{b=2}").render(["b": ""]) == "")
        #expect(UUID(uuidString: snippet("{uuid}").render([:])) != nil)
        #expect(snippet("{x=1} {x}").render([:]) == "1 1")
    }
}

@Suite struct PasteSeriesTests {
    private func item(_ text: String) -> ClipItem {
        ClipItem(id: UUID(), kind: .text, text: text, createdAt: Date(), usedAt: Date(), appName: nil, appBundleID: nil, isPinned: false, copies: 1,
                 fingerprint: text, byteCount: 1, hasRichText: false, isSecret: false, toolID: nil)
    }

    @Test func collectsThenPastesInOrder() {
        var series = PasteSeries()
        let a = item("a"), b = item("b")
        series.collect(a)
        #expect(!series.isActive)
        series.startCollecting()
        series.collect(a); series.collect(b); series.collect(a)
        #expect(series.remaining == 3 && series.rank(of: b.id) == 2)
        #expect(series.next()?.text == "a" && !series.isCollecting)
        series.collect(b)
        #expect(series.next()?.text == "b" && series.next()?.text == "a" && series.next() == nil && !series.isActive)
    }

    @Test func manualChoice() {
        var series = PasteSeries()
        let a = item("a"), b = item("b")
        series.toggle(a); series.toggle(b); series.toggle(a)
        #expect(series.items == [b] && series.rank(of: a.id) == nil)
        _ = series.next()
        series.toggle(a)
        #expect(series.items == [a] && series.position == 0)
    }
}
