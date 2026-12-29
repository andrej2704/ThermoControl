import AppKit

@MainActor
enum MenuBarLabelImage {
    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
    private static let symbols = ["fan", "fan.fill", "exclamationmark.triangle.fill"]
        .reduce(into: [String: NSImage]()) { images, name in
            images[name] = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        }
    private static let glyphWidth = ceil(symbols.values.map(\.size.width).max() ?? 17)
    private static let height = ceil(max(16, symbols.values.map(\.size.height).max() ?? 0))

    static func make(glyph: String?, text: String) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let label = text as NSString
        let textHeight = label.size(withAttributes: attributes).height
        let textX = glyph == nil ? 0 : glyphWidth + 4
        let columnWidth = ("0" as NSString).size(withAttributes: attributes).width
        let textWidth = ceil(columnWidth * CGFloat(text.count))
        // Use character columns, not the bounds of the currently drawn glyphs.
        let size = NSSize(width: textX + textWidth, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            if let glyph, let symbol = symbols[glyph] {
                symbol.draw(in: NSRect(x: (glyphWidth - symbol.size.width) / 2,
                                      y: (height - symbol.size.height) / 2,
                                      width: symbol.size.width, height: symbol.size.height))
            }
            label.draw(at: NSPoint(x: textX, y: (height - textHeight) / 2), withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }
}
