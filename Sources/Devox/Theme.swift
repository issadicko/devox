import AppKit
import DevoxCore
import SwiftUI

extension NSColor {
    static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) }
    }
}

enum Theme {
    /// Ambre des anciens terminaux. Fond des sélections, toujours avec du texte `onAccent`.
    static let accent = Color(nsColor: .adaptive(light: 0xF2A20C, dark: 0xF2A20C))
    static let onAccent = Color(nsColor: .adaptive(light: 0x241700, dark: 0x241700))
    /// Même teinte, lisible comme texte ou icône sur le fond de la fenêtre.
    static let accentText = Color(nsColor: .adaptive(light: 0x945F00, dark: 0xF6B43C))
    /// Fond des contrôles sélectionnés que macOS dessine avec un texte blanc.
    static let control = Color(nsColor: .adaptive(light: 0x945F00, dark: 0x9E6808))
    static let good = Color(nsColor: .adaptive(light: 0x1B7F46, dark: 0x5CD18B))
    static let bad = Color(nsColor: .adaptive(light: 0xBE2F26, dark: 0xFF7F73))
    static let editor = Color(nsColor: .textBackgroundColor)

    static let syntaxKey = NSColor.adaptive(light: 0x1F5FAE, dark: 0x86B9F5)
    static let syntaxString = NSColor.adaptive(light: 0x2C7A3F, dark: 0x92D39A)
    static let syntaxNumber = NSColor.adaptive(light: 0xA65300, dark: 0xF2B266)
    static let syntaxKeyword = NSColor.adaptive(light: 0x9A2F7C, dark: 0xF093C8)
    static let syntaxComment = NSColor.adaptive(light: 0x6F7680, dark: 0x8D95A1)

    static let codeFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
}

extension ResultRow.Tone {
    var color: Color? {
        switch self {
        case .neutral: return nil
        case .good: return Theme.good
        case .warning: return Theme.accentText
        case .bad: return Theme.bad
        }
    }
    var symbol: String? {
        switch self {
        case .neutral: return nil
        case .good: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .bad: return "xmark.octagon.fill"
        }
    }
}

/// Place ses vues en ligne et passe à la ligne suivante quand la largeur manque.
struct FlowLayout: Layout {
    var spacing: CGFloat = 16
    var lineSpacing: CGFloat = 8

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var rows: [[(index: Int, size: CGSize)]] = [[]], x: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        var points = [CGPoint](repeating: .zero, count: subviews.count), y: CGFloat = 0, widest: CGFloat = 0
        for row in rows where !row.isEmpty {
            let height = row.map(\.size.height).max() ?? 0
            var x: CGFloat = 0
            for item in row {
                points[item.index] = CGPoint(x: x, y: y + (height - item.size.height) / 2)
                x += item.size.width + spacing
            }
            widest = max(widest, x - spacing)
            y += height + lineSpacing
        }
        return (points, CGSize(width: widest, height: max(0, y - lineSpacing)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(bounds.width, subviews).points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}

/// Bouton qui confirme la copie en changeant d'icône pendant 1,2 s.
struct CopyButton: View {
    var title: String?
    let action: () -> Void
    @State private var done = false

    var body: some View {
        Button {
            action()
            done = true
            Task { try? await Task.sleep(for: .seconds(1.2)); done = false }
        } label: {
            if let title {
                Label(done ? "Copié" : title, systemImage: done ? "checkmark" : "doc.on.doc")
            } else {
                Image(systemName: done ? "checkmark" : "doc.on.doc").frame(width: 16)
            }
        }
        .help("Copier")
        .accessibilityLabel(title ?? "Copier")
    }
}

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .medium, design: .rounded))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
    }
}
