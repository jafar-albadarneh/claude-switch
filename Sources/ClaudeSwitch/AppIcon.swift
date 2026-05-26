import AppKit

/// Programmatic app icon: rounded-rect brand gradient with a white "switch"
/// glyph. Used as `NSApp.applicationIconImage` so every alert and any future
/// Dock appearance gets the same look without shipping an .icns file.
enum AppIcon {
    static func make() -> NSImage {
        let size = NSSize(width: 512, height: 512)
        let img = NSImage(size: size)
        img.lockFocus()
        defer { img.unlockFocus() }

        let inset: CGFloat = 32
        let rect = NSRect(
            x: inset, y: inset,
            width: size.width - 2 * inset,
            height: size.height - 2 * inset)
        let path = NSBezierPath(roundedRect: rect, xRadius: 110, yRadius: 110)

        NSGraphicsContext.current?.saveGraphicsState()
        path.addClip()
        let bg = NSGradient(
            starting: NSColor(hex: "#5B7CFA") ?? .systemBlue,
            ending: NSColor(hex: "#7B61FF") ?? .systemIndigo)!
        bg.draw(in: rect, angle: 135)
        NSGraphicsContext.current?.restoreGraphicsState()

        // White SF Symbol on top.
        let baseCfg = NSImage.SymbolConfiguration(pointSize: 260, weight: .bold)
        let colorCfg = NSImage.SymbolConfiguration(paletteColors: [NSColor.white])
        if let sym = NSImage(
            systemSymbolName: "arrow.left.arrow.right",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(baseCfg.applying(colorCfg)) {
            let symRect = NSRect(
                x: (size.width - sym.size.width) / 2,
                y: (size.height - sym.size.height) / 2,
                width: sym.size.width,
                height: sym.size.height)
            sym.draw(in: symRect)
        }

        return img
    }
}
