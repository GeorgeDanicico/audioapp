import Foundation
import CoreGraphics

/// Measures a book once: body column, line pitch, header/footer zones and running-head keys.
public struct LayoutProfiler: Sendable {
    public init() {}

    /// Books with fewer pages than this are measured on every page.
    static let shortBookPages = 20
    static let minPagesForRunningHeads = 4
    static let defaultMargin = 72.0

    /// Normalizes a zone line for comparison: lowercase, digits and punctuation dropped, spaces collapsed, trimmed.
    public static func headKey(_ text: String) -> String {
        let kept = text.lowercased().unicodeScalars.map { scalar -> Character in
            if CharacterSet.letters.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        return String(kept).split(whereSeparator: { $0 == " " }).joined(separator: " ")
    }

    public func profile(_ document: ExtractedDocument) -> BookLayout {
        let pages = document.pages
        let body = document.bodyFontSize
        let topZone = 0.09, bottomZone = 0.09

        // Body pages: skip front and back matter in long books.
        var measured = pages
        if pages.count >= Self.shortBookPages {
            let skip = min(5, Int((Double(pages.count) * 0.05).rounded(.up)))
            measured = Array(pages[skip..<(pages.count - skip)])
        }

        var lefts: [Double] = []
        var widths: [Double] = []
        var gaps: [Double] = []
        for page in measured {
            var tops: [(top: Double, bottom: Double)] = []
            for line in page.lines {
                guard let b = line.bounds, abs(line.fontSize - body) <= 0.5 else { continue }
                if Self.inZone(b, page: page, topZone: topZone, bottomZone: bottomZone) { continue }
                lefts.append(Double(b.minX)); widths.append(Double(b.width))
                tops.append((Double(b.minY), Double(b.maxY)))
            }
            tops.sort { $0.top < $1.top }
            for i in 1..<max(tops.count, 1) {
                let gap = tops[i].top - tops[i - 1].top
                if gap > 0 { gaps.append(gap) }
            }
        }

        var columnLeft = Self.defaultMargin
        var columnWidth = (pages.first?.width ?? 432) - 2 * Self.defaultMargin
        if !lefts.isEmpty {
            columnLeft = Self.percentile(lefts, 0.5)
            columnWidth = Self.percentile(widths, 0.9)
        }
        var pitch = body * 1.2
        if !gaps.isEmpty {
            let first = Self.percentile(gaps, 0.5)
            let kept = gaps.filter { $0 <= 3 * first }
            pitch = Self.percentile(kept.isEmpty ? gaps : kept, 0.5)
        }

        var layout = BookLayout(bodyFontSize: body, columnLeft: columnLeft, columnWidth: columnWidth,
                                linePitch: pitch, topZone: topZone, bottomZone: bottomZone,
                                runningHeadKeys: runningHeadKeys(pages, topZone: topZone, bottomZone: bottomZone),
                                pageCount: pages.count)
        layout.headingKeys = FurnitureFilter.headingKeys(document: document, layout: layout)
        return layout
    }

    private func runningHeadKeys(_ pages: [PageText], topZone: Double, bottomZone: Double) -> [String] {
        guard pages.count >= Self.minPagesForRunningHeads else { return [] }
        var counts: [String: Int] = [:]
        for page in pages {
            var keys = Set<String>()
            for line in page.lines {
                guard let b = line.bounds, Self.inZone(b, page: page, topZone: topZone, bottomZone: bottomZone) else { continue }
                let key = Self.headKey(line.text)
                if !key.isEmpty { keys.insert(key) }
            }
            for key in keys { counts[key, default: 0] += 1 }
        }
        let total = Double(pages.count)
        return counts.filter { _, n in
            Double(n) >= 0.5 * total || (n >= 3 && Double(n) >= 0.25 * total)
        }.keys.sorted()
    }

    private static func inZone(_ b: CGRect, page: PageText, topZone: Double, bottomZone: Double) -> Bool {
        guard page.height > 0 else { return false }
        let mid = Double(b.midY)
        return mid < topZone * page.height || mid > (1 - bottomZone) * page.height
    }

    /// Linear-rank percentile of an unsorted, non-empty array (nearest rank, interpolated for the median).
    private static func percentile(_ values: [Double], _ p: Double) -> Double {
        let s = values.sorted()
        let pos = p * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Int(pos.rounded(.up))
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }
}
