import AppKit

/// The app's logo: an open book with an audio waveform rising from it.
///
/// One drawing is shared by the Dock icon (rendered to `Resources/AppIcon.icns` by `scripts/make-icons.sh`),
/// the sidebar logo and the menu bar glyph. Everything is drawn in a 1024-unit, y-down space.
/// This file only depends on AppKit so the icon script can compile it on its own.
enum LogoArt {
    // Palette (matches Theme).
    private static let cover = CGColor(srgbRed: 0.486, green: 0.322, blue: 0.208, alpha: 1)      // #7C5235
    private static let page = CGColor(srgbRed: 0.992, green: 0.980, blue: 0.957, alpha: 1)       // #FDFAF4
    private static let pageLine = CGColor(srgbRed: 0.851, green: 0.780, blue: 0.659, alpha: 1)   // #D9C7A8
    private static let wave = CGColor(srgbRed: 0.663, green: 0.455, blue: 0.290, alpha: 1)       // #A9744A
    private static let bgTop = CGColor(srgbRed: 0.965, green: 0.933, blue: 0.875, alpha: 1)      // #F6EEDF
    private static let bgBottom = CGColor(srgbRed: 0.886, green: 0.812, blue: 0.686, alpha: 1)   // #E2CFAF

    // MARK: - Full-colour icon

    /// The complete app icon (beige rounded square with the mark), in a y-down 1024-unit context.
    static func drawAppIcon(in ctx: CGContext) {
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

        // Drop shadow under the tile, like system icons.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28,
                      color: CGColor(gray: 0, alpha: 0.28))
        ctx.addPath(tilePath)
        ctx.setFillColor(bgBottom)
        ctx.fillPath()
        ctx.restoreGState()

        // Warm beige gradient.
        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [bgTop, bgBottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: tile.minY),
                               end: CGPoint(x: 512, y: tile.maxY), options: [])
        // Soft glow behind the book.
        let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [CGColor(gray: 1, alpha: 0.55), CGColor(gray: 1, alpha: 0)] as CFArray,
                              locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 470), startRadius: 0,
                               endCenter: CGPoint(x: 512, y: 470), endRadius: 380, options: [])
        ctx.restoreGState()

        // Thin highlight on the rim.
        ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183,
                           transform: nil))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.6))
        ctx.setLineWidth(4)
        ctx.strokePath()

        ctx.saveGState()
        ctx.translateBy(x: 0, y: -28)
        drawColorMark(in: ctx)
        ctx.restoreGState()
    }

    private static func drawColorMark(in ctx: CGContext) {
        // Cover, peeking out below and beside the pages.
        ctx.setFillColor(cover)
        for side in [-1.0, 1.0] {
            ctx.addPath(pagePath(side: side, spineTop: 585, outerX: 244, outerTop: 556, outerBottom: 772,
                                 spineBottom: 805, curve: 128))
        }
        ctx.fillPath()

        // Pages.
        ctx.setFillColor(page)
        for side in [-1.0, 1.0] {
            ctx.addPath(pagePath(side: side, spineTop: 560, outerX: 280, outerTop: 530, outerBottom: 736,
                                 spineBottom: 772, curve: 112))
        }
        ctx.fillPath()

        // Lines of text on the pages.
        ctx.setStrokeColor(pageLine)
        ctx.setLineWidth(11)
        ctx.setLineCap(.round)
        for side in [-1.0, 1.0] {
            for i in 1...3 {
                let dy = CGFloat(i) * 44
                ctx.move(to: CGPoint(x: 512 + side * 34, y: 572 + dy))
                ctx.addQuadCurve(to: CGPoint(x: 512 + side * 200, y: 548 + dy),
                                 control: CGPoint(x: 512 + side * 110, y: 528 + dy))
            }
        }
        ctx.strokePath()

        // Spine crease.
        ctx.setStrokeColor(pageLine)
        ctx.setLineWidth(6)
        ctx.move(to: CGPoint(x: 512, y: 566))
        ctx.addLine(to: CGPoint(x: 512, y: 766))
        ctx.strokePath()

        // Audio waveform rising from the book.
        ctx.setFillColor(wave)
        addBars(to: ctx, centerY: 372, width: 46, gap: 30, heights: [84, 168, 250, 168, 84])
        ctx.fillPath()
    }

    // MARK: - Menu bar glyph

    /// Monochrome template image for the menu bar (macOS tints it for light and dark menu bars).
    static func menuBarImage() -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // The glyph's bounding box in mark space, fitted into the image.
            let box = CGRect(x: 214, y: 226, width: 596, height: 584)
            let scale = min(rect.width / box.width, rect.height / box.height)
            ctx.translateBy(x: (rect.width - box.width * scale) / 2, y: (rect.height - box.height * scale) / 2)
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            drawGlyph(in: ctx)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Audiobooks"
        return image
    }

    /// Simplified one-colour mark with heavier strokes so it reads at 18 pt.
    private static func drawGlyph(in ctx: CGContext) {
        ctx.setFillColor(.black)
        for side in [-1.0, 1.0] {
            // Pages pulled apart at the spine so the book reads as open.
            ctx.saveGState()
            ctx.translateBy(x: side * 22, y: 0)
            ctx.addPath(pagePath(side: side, spineTop: 590, outerX: 236, outerTop: 556, outerBottom: 770,
                                 spineBottom: 806, curve: 120))
            ctx.fillPath()
            ctx.restoreGState()
        }
        addBars(to: ctx, centerY: 376, width: 74, gap: 46, heights: [110, 210, 300, 210, 110])
        ctx.fillPath()
    }

    // MARK: - Images for SwiftUI

    /// The full-colour icon at a given point size (for the sidebar).
    static func appIconImage(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.scaleBy(x: rect.width / 1024, y: rect.height / 1024)
            drawAppIcon(in: ctx)
            return true
        }
    }

    // MARK: - Geometry

    /// One page of the open book. `side` is -1 for the left page, 1 for the right.
    private static func pagePath(side: CGFloat, spineTop: CGFloat, outerX: CGFloat, outerTop: CGFloat,
                                 outerBottom: CGFloat, spineBottom: CGFloat, curve: CGFloat) -> CGPath {
        let x = { (left: CGFloat) in 512 + side * (512 - left) }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 512, y: spineTop))
        path.addQuadCurve(to: CGPoint(x: x(outerX), y: outerTop),
                          control: CGPoint(x: x(512 - curve), y: outerTop - 36))
        path.addLine(to: CGPoint(x: x(outerX), y: outerBottom))
        path.addQuadCurve(to: CGPoint(x: 512, y: spineBottom),
                          control: CGPoint(x: x(512 - curve), y: outerBottom - 30))
        path.closeSubpath()
        return path
    }

    /// A row of capsule bars centred on `centerY`, like an audio level meter.
    private static func addBars(to ctx: CGContext, centerY: CGFloat, width: CGFloat, gap: CGFloat,
                                heights: [CGFloat]) {
        let total = CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap
        var x = 512 - total / 2
        for h in heights {
            let rect = CGRect(x: x, y: centerY - h / 2, width: width, height: h)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
            x += width + gap
        }
    }
}
