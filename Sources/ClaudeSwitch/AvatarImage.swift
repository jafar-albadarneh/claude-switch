import AppKit

/// Tailscale-style colored circle with one or two initials. Used as the menu
/// item's `image` so we get an avatar next to each account without dragging in
/// NSHostingView for a single decorative shape.
enum AvatarImage {
    static func make(initials: String, hex: String, size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        defer { img.unlockFocus() }

        let color = NSColor(hex: hex) ?? .systemGray
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: size, height: size)).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size * 0.5, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let s = NSString(string: initials)
        let textSize = s.size(withAttributes: attrs)
        let point = NSPoint(
            x: (size - textSize.width) / 2,
            y: (size - textSize.height) / 2 - 1)
        s.draw(at: point, withAttributes: attrs)
        return img
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt64(s, radix: 16) else { return nil }
        self.init(
            calibratedRed: CGFloat((v >> 16) & 0xFF) / 255,
            green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255,
            alpha: 1
        )
    }
}
