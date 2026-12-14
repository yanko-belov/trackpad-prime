import AppKit

/// A crisp template counterpart of the blue app icon. AppKit supplies the
/// correct light, dark and highlighted colours for the user's menu bar.
enum MenuBarIcon {
    static func make(panelOpen: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let pad = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 3, width: 17, height: 12), xRadius: 3, yRadius: 3)
            pad.lineWidth = 1.4
            pad.stroke()
            let rail = NSBezierPath()
            rail.move(to: NSPoint(x: 14.5, y: 5.3))
            rail.line(to: NSPoint(x: 14.5, y: 12.7))
            rail.lineWidth = 1.3
            rail.lineCapStyle = .round
            rail.stroke()
            let thumb = NSBezierPath(ovalIn: NSRect(x: 12.6, y: panelOpen ? 9.1 : 6.4, width: 3.8, height: 3.8))
            thumb.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Trackpad Prime"
        return image
    }
}
