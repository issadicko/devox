import Foundation

public enum XMLFormatter {
    /// `indent == nil` produit une version compacte.
    public static func format(_ text: String, indent: String?) throws -> String {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let document: XMLDocument
        do {
            // Aucune entité externe n'est chargée : un XML collé ne doit pas lire un fichier ni appeler le réseau.
            document = try XMLDocument(
                xmlString: source,
                options: [.nodeLoadExternalEntitiesNever, .nodePreserveCDATA, .nodePreserveEmptyElements,
                          .nodePreserveAttributeOrder])
        } catch {
            let first = (error as NSError).localizedDescription.split(separator: "\n").first.map(String.init)
            throw ToolError("XML invalide. \(first ?? "")")
        }

        var parts: [String] = []
        // XMLDocument annonce standalone="yes" même quand la source n'en dit rien : la déclaration est recopiée.
        if source.hasPrefix("<?xml "), let end = source.range(of: "?>") {
            parts.append(String(source[..<end.upperBound]))
        }
        if let dtd = document.dtd { parts.append(dtd.xmlString) }
        for node in document.children ?? [] where node.kind != .DTDKind {
            parts.append(render(node, indent: indent, depth: 0))
        }
        return parts.joined(separator: indent == nil ? "" : "\n")
    }

    private static func render(_ node: XMLNode, indent: String?, depth: Int) -> String {
        let pad = String(repeating: indent ?? "", count: depth)
        guard let element = node as? XMLElement else {
            return pad + node.xmlString.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let children = element.children ?? []
        let hasText = children.contains {
            $0.kind == .text && !($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // Un élément qui mélange texte et balises reste sur une ligne : l'indenter changerait son contenu.
        if hasText || children.isEmpty || element.attribute(forName: "xml:space")?.stringValue == "preserve" {
            return pad + element.xmlString(options: [.nodePreserveCDATA, .nodeCompactEmptyElement])
        }
        let visible = children.filter { $0.kind != .text }
        let attributes = ((element.namespaces ?? []) + (element.attributes ?? [])).map { " " + $0.xmlString }.joined()
        let name = element.name ?? ""
        guard !visible.isEmpty else { return pad + "<\(name)\(attributes)/>" }
        let separator = indent == nil ? "" : "\n"
        let body = visible.map { render($0, indent: indent, depth: depth + 1) }.joined(separator: separator)
        return pad + "<\(name)\(attributes)>" + separator + body + separator + pad + "</\(name)>"
    }
}
