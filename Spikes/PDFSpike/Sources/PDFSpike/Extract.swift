import Foundation
import PDFKit
import AppKit

func fontIsBold(_ f: NSFont) -> Bool {
    if f.fontDescriptor.symbolicTraits.contains(.bold) { return true }
    let n = f.fontName.lowercased()
    return n.contains("bold") || n.contains("black") || n.contains("heavy") || n.contains("semibold")
}

func extractPage(_ page: PDFPage, index: Int) -> PageData {
    let box = page.bounds(for: .cropBox)
    let attr = page.attributedString ?? NSAttributedString()
    let ns = attr.string as NSString
    var lines: [LineInfo] = []
    ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, r, _, _ in
        guard r.length > 0 else { return }
        let raw = ns.substring(with: r)
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        struct Run { var range: NSRange; var size: Double; var bold: Bool }
        var runs: [Run] = []
        attr.enumerateAttribute(.font, in: r, options: []) { v, sub, _ in
            if let f = v as? NSFont { runs.append(Run(range: sub, size: Double(f.pointSize), bold: fontIsBold(f))) }
            else { runs.append(Run(range: sub, size: 0, bold: false)) }
        }
        var sizeW: [Double: Int] = [:]
        var boldN = 0, total = 0
        for run in runs {
            let n = ns.substring(with: run.range).filter { !$0.isWhitespace }.count
            total += n
            if run.bold { boldN += n }
            sizeW[(run.size * 10).rounded() / 10, default: 0] += n
        }
        let dom = sizeW.max { $0.value < $1.value }?.key ?? 0
        var out = ""
        var supRemoved = 0
        for run in runs {
            let s = ns.substring(with: run.range)
            let core = s.trimmingCharacters(in: .whitespaces)
            let isDigits = !core.isEmpty && core.allSatisfy { $0.isASCII && $0.isNumber }
            if isDigits, run.size > 0, run.size < dom * 0.8, let last = out.last, !last.isWhitespace {
                supRemoved += 1
                continue
            }
            out += s
        }
        var info = LineInfo(page: index, idx: lines.count, start: r.location, length: r.length, raw: raw,
                            text: out.trimmingCharacters(in: .whitespacesAndNewlines),
                            size: dom, bold: total > 0 && boldN * 2 > total, hasBounds: false,
                            minX: 0, minY: 0, maxX: 0, maxY: 0, supRemoved: supRemoved)
        if let sel = page.selection(for: r) {
            let b = sel.bounds(for: page)
            if b.width > 0 && b.height > 0 {
                info.hasBounds = true
                info.minX = b.minX; info.minY = b.minY; info.maxX = b.maxX; info.maxY = b.maxY
            }
        }
        lines.append(info)
    }
    return PageData(index: index, width: box.width, height: box.height, string: attr.string, lines: lines)
}

func bodyFontSize(_ pages: [PageData]) -> Double {
    var w: [Double: Int] = [:]
    for p in pages { for l in p.lines { w[(l.size * 2).rounded() / 2, default: 0] += l.text.count } }
    return w.max { $0.value < $1.value }?.key ?? 12
}

// MARK: header/footer

func normalizeForRepeat(_ s: String) -> String {
    let lowered = s.lowercased()
    let kept = lowered.unicodeScalars.filter { CharacterSet.letters.contains($0) || $0 == " " }
    return String(String.UnicodeScalarView(kept)).split(separator: " ").joined(separator: " ")
}

let pageNumberRegex = "^[\\s\\-\u{2013}\u{2014}\u{2022}\u{00B7}]*(page\\s*)?([0-9]{1,4}|[ivxlcdm]{1,7})[\\s\\-\u{2013}\u{2014}\u{2022}\u{00B7}]*$"
func isPageNumberText(_ s: String) -> Bool { s.range(of: pageNumberRegex, options: [.regularExpression, .caseInsensitive]) != nil }

/// zone: top/bottom 9% of the page by line bounds; falls back to first/last line when bounds are missing.
func annotate(_ pages: inout [PageData], hf: HFInfo?, body: Double) {
    for pi in pages.indices {
        let h = pages[pi].height
        let n = pages[pi].lines.count
        for li in 0..<n {
            var l = pages[pi].lines[li]
            l.zone = nil
            if l.hasBounds {
                if l.midY > h * 0.91 { l.zone = "top" } else if l.midY < h * 0.09 { l.zone = "bottom" }
            } else {
                if li == 0 { l.zone = "top" } else if li == n - 1 { l.zone = "bottom" }
            }
            l.isPageNumber = l.zone != nil && isPageNumberText(l.text)
            if let hf, let z = l.zone, !l.isPageNumber, hf.repeated.contains(z + "|" + normalizeForRepeat(l.text)) {
                l.isHeaderFooter = true
            }
            if l.isPageNumber { l.isHeaderFooter = true }
            l.isFootnote = l.size > 0 && l.size < body * 0.85 && l.zone == nil && (l.hasBounds ? l.midY < h * 0.4 : false)
            pages[pi].lines[li] = l
        }
    }
}

func detectHeaderFooters(_ pages: [PageData]) -> HFInfo {
    var info = HFInfo()
    guard pages.count >= 4 else { return info }
    struct Acc { var pages = Set<Int>(); var sample = "" }
    var acc: [String: Acc] = [:]
    for p in pages {
        for l in p.lines {
            guard let z = l.zone, !isPageNumberText(l.text) else { continue }
            let n = normalizeForRepeat(l.text)
            if n.isEmpty { continue }
            let key = z + "|" + n
            acc[key, default: Acc()].pages.insert(p.index)
            acc[key]!.sample = l.text
        }
    }
    for (key, a) in acc {
        let pct = Double(a.pages.count) / Double(pages.count)
        var rule: String? = nil
        if pct >= 0.5 { rule = ">=50% of pages" } else if a.pages.count >= 3 && pct >= 0.25 { rule = ">=3 pages & >=25% (alternating recto/verso)" }
        if let rule {
            info.repeated.insert(key)
            info.details.append(RepeatedLine(text: a.sample, zone: String(key.split(separator: "|").first ?? ""), pages: a.pages.count, percent: (pct * 100).rounded(), rule: rule))
        }
    }
    info.details.sort { $0.percent > $1.percent }
    return info
}
