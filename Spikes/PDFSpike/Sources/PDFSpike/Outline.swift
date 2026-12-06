import Foundation
import PDFKit

func normLabel(_ s: String) -> String {
    s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
}

func readOutline(doc: PDFDocument, pages: [PageData]) -> [OutlineEntry] {
    guard let root = doc.outlineRoot else { return [] }
    var out: [OutlineEntry] = []
    func walk(_ o: PDFOutline, depth: Int) {
        for i in 0..<o.numberOfChildren {
            guard let c = o.child(at: i) else { continue }
            var dest = c.destination
            if dest == nil, let a = c.action as? PDFActionGoTo { dest = a.destination }
            var e = OutlineEntry(label: c.label ?? "", depth: depth, hasChildren: c.numberOfChildren > 0,
                                 pageIndex: nil, destX: nil, destY: nil, destUnspecified: false,
                                 offsetByLines: nil, offsetByCharIndex: nil, methodsAgree: nil, preview: nil, labelMatchesText: nil)
            if let d = dest, let pg = d.page {
                let pi = doc.index(for: pg)
                if pi >= 0 && pi < pages.count {
                    e.pageIndex = pi
                    let pt = d.point
                    let unspecified = !pt.y.isFinite || pt.y > 1e5 || pt.y < -1e5 || pt.y > pages[pi].height + 50
                    e.destUnspecified = unspecified
                    e.destX = Double(pt.x); e.destY = Double(pt.y)
                    map(&e, pdfPage: pg, page: pages[pi], point: pt, unspecified: unspecified)
                }
            }
            out.append(e)
            walk(c, depth: depth + 1)
        }
    }
    func map(_ e: inout OutlineEntry, pdfPage: PDFPage, page: PageData, point: CGPoint, unspecified: Bool) {
        // Method A: nearest body line whose vertical centre is at/below the destination (tolerance 6pt).
        let cands = page.lines.filter { $0.hasBounds && !$0.isHeaderFooter }
        var chosen: LineInfo? = nil
        if unspecified { chosen = cands.first } else {
            chosen = cands.filter { $0.midY <= Double(point.y) + 6 }.max { $0.midY < $1.midY }
        }
        if chosen == nil { chosen = cands.first ?? page.lines.first }
        e.offsetByLines = chosen?.start

        // Method B: characterIndex(at:) probing downward from the destination (destination is usually just above the glyphs).
        if !unspecified {
            var found = -1
            var dy: CGFloat = -1
            while dy > -60 && found < 0 {
                for dx in [CGFloat(4), 20, 60] {
                    let idx = pdfPage.characterIndex(at: CGPoint(x: max(point.x, 0) + dx, y: point.y + dy))
                    if idx >= 0 && idx != NSNotFound && idx < page.string.utf16.count { found = idx; break }
                }
                dy -= 3
            }
            if found >= 0 {
                let ns = page.string as NSString
                var pos = found
                // quirk: PDFKit sometimes reports the newline *before* the glyph under the point
                while pos < ns.length, [10, 13, 32].contains(ns.character(at: pos)) { pos += 1 }
                if pos < ns.length { e.offsetByCharIndex = ns.lineRange(for: NSRange(location: pos, length: 0)).location }
            }
        }
        if let a = e.offsetByLines, let b = e.offsetByCharIndex { e.methodsAgree = (a == b) }
        if let a = e.offsetByLines {
            let ns = page.string as NSString
            let end = min(ns.length, a + 60)
            e.preview = ns.substring(with: NSRange(location: a, length: end - a)).replacingOccurrences(of: "\n", with: " ⏎ ")
            if let l = page.lines.first(where: { $0.start == a }) {
                let a1 = normLabel(l.text), b1 = normLabel(e.label)
                e.labelMatchesText = !b1.isEmpty && (a1.contains(b1) || b1.contains(a1) || normLabel(page.string.dropFirst(a).prefix(200).description).hasPrefix(b1))
            }
        }
    }
    walk(root, depth: 0)
    return out
}

func classifyKind(_ title: String) -> String {
    let t = title.lowercased()
    let front = "^(title page|half title|copyright|contents|table of contents|dedication|epigraph|cover|also by|praise for|about this book)"
    let back = "^(index|notes|endnotes|bibliography|references|acknowledg|about the author|glossary|further reading|appendix|permissions)"
    if t.range(of: front, options: .regularExpression) != nil { return "front" }
    if t.range(of: back, options: .regularExpression) != nil { return "back" }
    return "chapter"
}
