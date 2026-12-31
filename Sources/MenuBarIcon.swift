import AppKit

/// Silence turning into sound, or into an exclamation mark when the user has to do something.
enum MenuBarIcon {
    static func image(needsAttention: Bool, description: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            if needsAttention {
                for x in [2, 5.5, 9] { bar(at: x, height: 1.9) }
                bar(at: 14, height: 6.4, width: 2.1, middle: 7.2)
                bar(at: 14, height: 2.6, width: 2.6, middle: 13.1)
            } else {
                for (x, height) in [(2, 1.9), (5.5, 1.9), (9, 7), (12.5, 14), (16, 9.5)] { bar(at: x, height: height) }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private static func bar(at x: CGFloat, height: CGFloat, width: CGFloat = 1.9, middle: CGFloat = 9) {
        let frame = NSRect(x: x - width / 2, y: middle - height / 2, width: width, height: height)
        NSBezierPath(roundedRect: frame, xRadius: width / 2, yRadius: width / 2).fill()
    }
}
