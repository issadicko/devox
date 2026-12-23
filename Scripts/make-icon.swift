// Dessine l'icône de Devox. Usage : swift Scripts/make-icon.swift <dossier.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    // Grille Apple : un carré de 824 points au centre d'une image de 1024.
    let base = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0x33383F), ending: color(0x14171B))!.draw(in: base, angle: -90)
    base.addClip()

    // Trois cartes empilées : l'historique. La carte de devant porte des accolades : les outils.
    func card(_ rect: NSRect, _ fill: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = color(0, 0.35); shadow.shadowBlurRadius = 24 * CGFloat(size) / 1024; shadow.shadowOffset = NSSize(width: 0, height: 6 * CGFloat(size) / 1024)
        shadow.set()
        fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 72, yRadius: 72).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    card(NSRect(x: 322, y: 430, width: 380, height: 360), color(0x6B4A12))
    card(NSRect(x: 282, y: 350, width: 460, height: 370), color(0xB37A12))
    card(NSRect(x: 236, y: 226, width: 552, height: 420), color(0xF6AE24))

    let font = NSFont.systemFont(ofSize: 300, weight: .bold)
    let rounded = NSFont(descriptor: font.fontDescriptor.withDesign(.rounded)!, size: 300)!
    let text = NSAttributedString(string: "{ }", attributes: [.font: rounded, .foregroundColor: color(0x1D1300), .kern: 6])
    let box = text.boundingRect(with: NSSize(width: 1000, height: 1000), options: [.usesDeviceMetrics])
    text.draw(with: NSRect(x: 512 - box.midX, y: 436 - box.midY, width: 0, height: 0), options: [])
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: output.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: output.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
