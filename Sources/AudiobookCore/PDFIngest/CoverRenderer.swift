import AppKit
import CoreGraphics
import Foundation
import PDFKit

/// Renders a cover image (PNG) for a text PDF from its first non-blank early page.
public struct CoverRenderer: Sendable {
    /// Height in pixels of the rendered cover; width follows the page's aspect ratio.
    public let maxHeight: CGFloat

    public init(maxHeight: CGFloat = 600) {
        self.maxHeight = maxHeight
    }

    /// PNG of the first non-blank page among pages 0, 1, 2 (falls back to page 0).
    /// Nil if the document has no pages.
    public func coverPNG(for document: PDFDocument) -> Data? {
        let pageCount = document.pageCount
        guard pageCount > 0 else { return nil }

        var chosenIndex = 0
        for index in 0..<min(3, pageCount) {
            guard let page = document.page(at: index) else { continue }
            if !isLikelyBlank(page) {
                chosenIndex = index
                break
            }
        }

        guard let page = document.page(at: chosenIndex) else { return nil }
        return renderPNG(for: page)
    }

    /// True when the page has fewer than 20 non-whitespace characters of text AND its
    /// rendered thumbnail is almost all white (fewer than 1% of pixels darker than near-white).
    public func isLikelyBlank(_ page: PDFPage) -> Bool {
        let text = page.string ?? ""
        let nonWhitespaceCount = text.filter { !$0.isWhitespace }.count
        guard nonWhitespaceCount < 20 else { return false }

        let height = 100
        let width = pixelWidth(for: page, height: height)
        let thumbnail = page.thumbnail(of: CGSize(width: width, height: height), for: .cropBox)
        guard let context = rasterize(thumbnail,
                                      width: width,
                                      height: height,
                                      colorSpace: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let base = context.data?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }

        var darkPixels = 0
        for row in 0..<height {
            let line = base + row * context.bytesPerRow
            for x in 0..<width where Double(line[x]) / 255.0 < 0.95 {
                darkPixels += 1
            }
        }
        return Double(darkPixels) < Double(width * height) * 0.01
    }

    // MARK: - Private

    private func renderPNG(for page: PDFPage) -> Data? {
        let height = max(1, Int(maxHeight.rounded()))
        let width = pixelWidth(for: page, height: height)
        let thumbnail = page.thumbnail(of: CGSize(width: width, height: height), for: .cropBox)
        guard let context = rasterize(thumbnail,
                                      width: width,
                                      height: height,
                                      colorSpace: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage() else {
            return nil
        }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Width in pixels for a target height, keeping the page's displayed aspect ratio.
    private func pixelWidth(for page: PDFPage, height: Int) -> Int {
        let bounds = page.bounds(for: .cropBox)
        var aspect = bounds.width / bounds.height
        if !aspect.isFinite || aspect <= 0 {
            aspect = 612.0 / 792.0
        }
        // Quarter-turn rotations swap the displayed width and height.
        if page.rotation % 180 != 0 {
            aspect = 1 / aspect
        }
        return max(1, Int((CGFloat(height) * aspect).rounded()))
    }

    /// Draws the image, stretched to fill, over a white background in a new bitmap context.
    private func rasterize(_ image: NSImage,
                           width: Int,
                           height: Int,
                           colorSpace: CGColorSpace,
                           bitmapInfo: UInt32) -> CGContext? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(source, in: rect)
        return context
    }
}
