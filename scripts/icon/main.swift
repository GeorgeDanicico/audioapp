// Renders Resources/AppIcon.icns from LogoArt (Sources/AudioApp/LogoArt.swift).
// Usage: scripts/make-icons.sh  (args: <iconset dir> [preview dir])
import AppKit
import ImageIO
import UniformTypeIdentifiers

func png(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest), "could not write \(url.path)")
}

func renderIcon(pixels: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    // Flip to the y-down space LogoArt draws in.
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)
    LogoArt.drawAppIcon(in: ctx)
    return ctx.makeImage()!
}

let args = CommandLine.arguments
let iconset = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    png(renderIcon(pixels: points), to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    png(renderIcon(pixels: points * 2), to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}

// Optional previews: the menu bar glyph at 4x, on light and dark bars.
if args.count > 2 {
    let dir = URL(fileURLWithPath: args[2], isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let glyph = LogoArt.menuBarImage()
    for (name, bg, fg) in [("light", NSColor(white: 0.93, alpha: 1), NSColor.black),
                           ("dark", NSColor(white: 0.18, alpha: 1), NSColor.white)] {
        let w = 200, h = 90
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        bg.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        let tinted = NSImage(size: NSSize(width: 80, height: 72), flipped: false) { r in
            glyph.draw(in: r); fg.set(); r.fill(using: .sourceAtop); return true
        }
        tinted.draw(in: NSRect(x: 60, y: 9, width: 80, height: 72))
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("menubar-\(name).png"))
    }
}
