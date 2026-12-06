import Foundation
import AppKit
import NaturalLanguage

struct CleanStats {
    var headerFooterDropped = 0
    var footnoteLinesDropped = 0
    var supRunsRemoved = 0
    var unicodeSupRemoved = 0
    var ligaturesFixed = 0
    var hyphensJoined = 0
    var hyphensKept = 0
    var paragraphs = 0
}

let ligatureMap: [(String, String)] = [("\u{FB00}", "ff"), ("\u{FB01}", "fi"), ("\u{FB02}", "fl"), ("\u{FB03}", "ffi"), ("\u{FB04}", "ffl"), ("\u{FB05}", "st"), ("\u{FB06}", "st")]

func normalizeText(_ s: String, stats: inout CleanStats) -> String {
    var t = s
    for (lig, rep) in ligatureMap {
        let c = t.components(separatedBy: lig).count - 1
        if c > 0 { stats.ligaturesFixed += c; t = t.replacingOccurrences(of: lig, with: rep) }
    }
    for z in ["\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}"] { t = t.replacingOccurrences(of: z, with: "") }
    for sp in ["\u{00A0}", "\u{2009}", "\u{202F}", "\u{2002}", "\u{2003}"] { t = t.replacingOccurrences(of: sp, with: " ") }
    // Unicode superscript digits directly after a word / punctuation = footnote markers.
    let supPattern = "(?<=[\\p{L}\\p{P}])[\u{00B9}\u{00B2}\u{00B3}\u{2070}-\u{2079}]+"
    if let re = try? NSRegularExpression(pattern: supPattern) {
        let n = re.numberOfMatches(in: t, range: NSRange(t.startIndex..., in: t))
        stats.unicodeSupRemoved += n
        t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
    }
    while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
    return t.trimmingCharacters(in: .whitespacesAndNewlines)
}

@MainActor let spell = NSSpellChecker.shared
@MainActor func isRealWord(_ w: String) -> Bool {
    spell.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
}

func isHeadingLine(_ l: LineInfo, body: Double) -> Bool {
    l.size > body * 1.2 || (l.bold && l.text.count <= 80 && l.size >= body * 0.95)
}

/// Joins `lines` into paragraphs and cleans them. `lines` must already be in reading order across pages.
@MainActor
func cleanLines(_ all: [LineInfo], pages: [PageData], body: Double, stats: inout CleanStats) -> (title: String, text: String) {
    var kept: [LineInfo] = []
    for l in all {
        if l.isHeaderFooter { stats.headerFooterDropped += 1; continue }
        if l.isFootnote { stats.footnoteLinesDropped += 1; continue }
        if l.text.isEmpty { continue }
        stats.supRunsRemoved += l.supRemoved
        kept.append(l)
    }
    // leading heading lines -> title
    var titleLines: [String] = []
    while let f = kept.first, isHeadingLine(f, body: body) { titleLines.append(f.text); kept.removeFirst() }

    // per-page geometry
    var leftOf: [Int: Double] = [:], rightOf: [Int: Double] = [:], pitchOf: [Int: Double] = [:]
    let byPage = Dictionary(grouping: kept.filter { $0.hasBounds && !isHeadingLine($0, body: body) }, by: \.page)
    for (p, ls) in byPage {
        leftOf[p] = ls.map(\.minX).min(); rightOf[p] = ls.map(\.maxX).max()
        let ys = ls.sorted { $0.midY > $1.midY }
        var deltas: [Double] = []
        for i in 1..<max(ys.count, 1) { let d = ys[i - 1].midY - ys[i].midY; if d > 0 { deltas.append(d) } }
        deltas.sort()
        pitchOf[p] = deltas.isEmpty ? 14 : deltas[deltas.count / 2]
    }

    var paras: [[LineInfo]] = []
    for l in kept {
        guard let prev = paras.last?.last else { paras.append([l]); continue }
        var brk = false
        let prevHead = isHeadingLine(prev, body: body), curHead = isHeadingLine(l, body: body)
        if prevHead || curHead { brk = true }
        else if l.hasBounds && prev.hasBounds, let L = leftOf[l.page], let R = rightOf[l.page] {
            if prev.page == l.page {
                let pitch = pitchOf[l.page] ?? 14
                if prev.midY - l.midY > pitch * 1.35 { brk = true }
            }
            if l.minX > L + max(6, l.size * 0.6) { brk = true }                    // first-line indent
            let width = R - L
            let prevShort = prev.maxX < L + width * 0.85
            if prevShort && prev.text.range(of: "[.!?\u{201D}\"\u{2019})]$", options: .regularExpression) != nil { brk = true }
        } else {
            if prev.text.range(of: "[.!?\u{201D}\"]$", options: .regularExpression) != nil, l.text.first?.isUppercase == true, prev.text.count < 50 { brk = true }
        }
        if brk { paras.append([l]) } else { paras[paras.count - 1].append(l) }
    }

    var outParas: [String] = []
    for p in paras {
        var s = ""
        for l in p {
            let t = l.text
            if s.isEmpty { s = t; continue }
            if let last = s.last, "-\u{2010}\u{2011}\u{00AD}".contains(last), s.dropLast().last?.isLetter == true, t.first?.isLowercase == true {
                let prefix = s.dropLast().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
                let suffix = t.prefix { $0.isLetter }
                let joined = prefix + suffix
                if isRealWord(String(joined)) { s.removeLast(); s += t; stats.hyphensJoined += 1 }
                else { s += t; stats.hyphensKept += 1 }          // genuine compound: keep hyphen, no space
            } else { s += " " + t }
        }
        let n = normalizeText(s, stats: &stats)
        if !n.isEmpty { outParas.append(n) }
    }
    stats.paragraphs = outParas.count
    var stats2 = CleanStats()
    let title = normalizeText(titleLines.joined(separator: " \u{2014} "), stats: &stats2)
    return (title, outParas.joined(separator: "\n\n"))
}

func splitSentences(_ text: String) -> [String] {
    let tok = NLTokenizer(unit: .sentence)
    tok.string = text
    var out: [String] = []
    tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
        out.append(String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)); return true
    }
    return out.filter { !$0.isEmpty }
}
