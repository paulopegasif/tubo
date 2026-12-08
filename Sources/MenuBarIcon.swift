import AppKit

/// Menu bar glyph: the Tubo mark, a "T" drawn as one tube with round ends.
enum MenuBarIcon {
    /// 18×18pt template image; the system tints it for light and dark menu bars.
    @MainActor static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.move(to: CGPoint(x: 4, y: 13))
            ctx.addLine(to: CGPoint(x: 14, y: 13))
            ctx.move(to: CGPoint(x: 9, y: 13))
            ctx.addLine(to: CGPoint(x: 9, y: 4))
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(4)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}
