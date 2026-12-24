import AppKit
import DevoxCore
import SwiftUI

/// Champ de texte pour du code : police à chasse fixe, coloration, aucune correction automatique.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var syntax: Syntax = .plain
    var isEditable = true
    var highlights: [NSRange] = []
    var label = ""

    /// Au-delà, recolorer à chaque frappe ralentirait la saisie.
    static let highlightLimit = 120_000

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        var applied: (syntax: Syntax, highlights: [NSRange])?
        init(_ parent: CodeEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
            color(view)
        }

        func color(_ view: NSTextView) {
            guard let storage = view.textStorage else { return }
            applied = (parent.syntax, parent.highlights)
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes([.font: Theme.codeFont, .foregroundColor: NSColor.textColor, .paragraphStyle: CodeEditor.paragraph], range: full)
            if storage.length <= CodeEditor.highlightLimit { Highlighter.apply(parent.syntax, to: storage) }
            for (index, range) in parent.highlights.enumerated() where NSMaxRange(range) <= storage.length {
                // Deux teintes alternées séparent deux correspondances collées.
                let alpha = index.isMultiple(of: 2) ? 0.45 : 0.25
                storage.addAttribute(.backgroundColor, value: NSColor(Theme.accent).withAlphaComponent(alpha), range: range)
            }
            storage.endEditing()
        }
    }

    static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.18
        return style
    }()

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.drawsBackground = false
        view.insertionPointColor = NSColor(Theme.accentText)
        view.typingAttributes = [.font: Theme.codeFont, .foregroundColor: NSColor.textColor, .paragraphStyle: Self.paragraph]
        view.setAccessibilityLabel(label)
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let view = scroll.documentView as! NSTextView
        let coordinator = context.coordinator
        coordinator.parent = self
        view.isEditable = isEditable
        let changed = view.string != text
        if changed {
            view.string = text
            view.undoManager?.removeAllActions(withTarget: view.textStorage as Any)
        }
        if changed || coordinator.applied?.syntax != syntax || coordinator.applied?.highlights != highlights { coordinator.color(view) }
    }
}

enum Highlighter {
    private typealias Rule = (regex: NSRegularExpression, color: NSColor)

    private static func rule(_ pattern: String, _ color: NSColor, _ options: NSRegularExpression.Options = []) -> Rule {
        (try! NSRegularExpression(pattern: pattern, options: options), color)
    }

    /// Les règles s'appliquent dans l'ordre : la dernière gagne, donc chaînes et commentaires viennent à la fin.
    private static let rules: [Syntax: [Rule]] = [
        .json: [
            rule(#"-?\b\d+(\.\d+)?([eE][+-]?\d+)?\b"#, Theme.syntaxNumber), rule(#"\b(true|false|null)\b"#, Theme.syntaxKeyword),
            rule(#""(?:[^"\\\n]|\\.)*+""#, Theme.syntaxString), rule(#""(?:[^"\\\n]|\\.)*+"(?=\s*:)"#, Theme.syntaxKey),
        ],
        .yaml: [
            rule(#"(?<=[:\-] )-?\d+(\.\d+)?$"#, Theme.syntaxNumber, .anchorsMatchLines), rule(#"\b(true|false|null)$"#, Theme.syntaxKeyword, .anchorsMatchLines),
            rule(#""(?:[^"\\\n]|\\.)*+""#, Theme.syntaxString), rule(#"^[\s-]*("[^"\n]*"|[^\s:"][^:\n]*)(?=:)"#, Theme.syntaxKey, .anchorsMatchLines),
            rule(#"(?<=^|\s)#.*$"#, Theme.syntaxComment, .anchorsMatchLines),
        ],
        .xml: [
            rule(#"</?[\w:.-]+|/?>"#, Theme.syntaxKey), rule(#"\s[\w:.-]+(?==["'])"#, Theme.syntaxNumber),
            rule(#"(?<==)("[^"<]*"|'[^'<]*')"#, Theme.syntaxString), rule(#"<\?.*?\?>|<!\[CDATA\[.*?\]\]>|<!DOCTYPE[^>]*>"#, Theme.syntaxKeyword, .dotMatchesLineSeparators),
            rule(#"<!--.*?-->"#, Theme.syntaxComment, .dotMatchesLineSeparators),
        ],
        .sql: [
            rule(#"\b\d+(\.\d+)?\b"#, Theme.syntaxNumber),
            rule(#"\b(select|from|where|and|or|not|null|is|in|as|on|join|left|right|inner|outer|full|cross|using|group|by|order|having|limit|offset|union|all|except|intersect|insert|into|values|update|set|delete|create|table|alter|drop|index|view|primary|key|foreign|references|default|unique|constraint|case|when|then|else|end|distinct|between|like|ilike|exists|asc|desc|with|recursive|returning|over|partition|true|false|conflict|do|nothing)\b"#, Theme.syntaxKeyword, .caseInsensitive),
            rule(#"'(?:[^']|'')*+'"#, Theme.syntaxString), rule(#"--[^\n]*|/\*.*?\*/"#, Theme.syntaxComment, .dotMatchesLineSeparators),
        ],
        .code: [
            rule(#"\b(string|number|boolean|unknown|null|String|Int|Long|Double|Bool|Boolean|Any|Object|List|long|double)\b"#, Theme.syntaxNumber),
            rule(#"\b(export|interface|type|struct|let|enum|case|data|class|val|public|record|typealias|const|await|import|from|new|None|True|False|true|false|null|Codable|CodingKey|CodingKeys)\b"#, Theme.syntaxKeyword),
            rule(#"@\w+"#, Theme.syntaxKey), rule(#""(?:[^"\\\n]|\\.)*+""#, Theme.syntaxString), rule(#"^//.*$"#, Theme.syntaxComment, .anchorsMatchLines),
        ],
    ]

    static func apply(_ syntax: Syntax, to storage: NSTextStorage) {
        let text = storage.string, full = NSRange(location: 0, length: storage.length)
        for rule in rules[syntax] ?? [] {
            rule.regex.enumerateMatches(in: text, range: full) { match, _, _ in
                if let match { storage.addAttribute(.foregroundColor, value: rule.color, range: match.range) }
            }
        }
    }
}
