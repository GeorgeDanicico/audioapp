import Foundation

let numWords = "[0-9]+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth"
let chapterPattern = "^(chapter|book|part|section|lecture|letter)\\s+(\(numWords))\\b"
let keywordPattern = "^(introduction|prologue|epilogue|preface|postscript|conclusion|foreword|afterword|acknowledg(e)?ments|appendix)\\b"

func matches(_ s: String, _ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }

func headingCandidates(_ pages: [PageData], body: Double) -> [Candidate] {
    var out: [Candidate] = []
    for p in pages {
        let bodyLines = p.lines.filter { !$0.isHeaderFooter && !$0.isFootnote && !$0.text.isEmpty }
        var pageCands: [Candidate] = []
        for (rank, l) in bodyLines.enumerated() {
            var reasons: [String] = []
            var score = 0.0
            let t = l.text
            let hasLeader = t.range(of: "\\.{3,}|(\\. ){3,}", options: .regularExpression) != nil
            if l.size > body * 1.2 { reasons.append("large(\(String(format: "%.1f", l.size)))"); score += 2 }
            if l.bold && t.count <= 80 && l.size >= body * 0.95 { reasons.append("bold"); score += 1.5 }
            if t.count <= 60 && !hasLeader && matches(t, chapterPattern) { reasons.append("chapter-regex"); score += 3 }
            if t.count <= 40 && !hasLeader && matches(t, keywordPattern) { reasons.append("keyword-regex"); score += 2.5 }
            let letters = t.filter { $0.isLetter }
            if letters.count >= 3 && t.count <= 60 && t == t.uppercased() && rank < 2 { reasons.append("caps-top"); score += 1 }
            if rank == 0 { reasons.append("first-on-page"); score += 0.5 }
            let styled = reasons.contains { $0.hasPrefix("large") || $0 == "bold" }
            let regexed = reasons.contains { $0.hasSuffix("regex") }
            if score >= 2 && (styled || regexed) {
                pageCands.append(Candidate(page: p.index, lineIdx: l.idx, offset: l.start, text: t, size: l.size, bold: l.bold, reasons: reasons, score: score))
            }
        }
        // Table-of-contents guard: many regex-only (unstyled) candidates on one page.
        let regexOnly = pageCands.filter { !$0.reasons.contains { $0.hasPrefix("large") || $0 == "bold" } }
        if regexOnly.count >= 4 { pageCands.removeAll { c in regexOnly.contains { $0.lineIdx == c.lineIdx } } }
        out += pageCands
    }
    return out
}

func chapterCandidates(_ cands: [Candidate], pages: [PageData]) -> (accepted: [ChapterCand], rejected: [String]) {
    var groups: [[Candidate]] = []
    for c in cands.sorted(by: { ($0.page, $0.lineIdx) < ($1.page, $1.lineIdx) }) {
        if var last = groups.last, let prev = last.last, prev.page == c.page, c.lineIdx == prev.lineIdx + 1,
           c.reasons.contains(where: { $0.hasPrefix("large") || $0 == "bold" }), c.size <= prev.size + 0.1 {
            last.append(c); groups[groups.count - 1] = last
        } else { groups.append([c]) }
    }
    var accepted: [ChapterCand] = [], rejected: [String] = []
    for g in groups {
        let score = g.map(\.score).max() ?? 0
        let title = g.map(\.text).joined(separator: " \u{2014} ")
        let page = pages[g[0].page]
        if score < 3 { rejected.append("p\(g[0].page): \"\(title)\" score \(score) < 3"); continue }
        if page.lines.filter({ !$0.isHeaderFooter }).count <= 8 && g[0].page == 0 { rejected.append("p0: \"\(title)\" looks like a title page"); continue }
        accepted.append(ChapterCand(title: title, page: g[0].page, offset: g[0].offset, score: score, reasons: Array(Set(g.flatMap(\.reasons))).sorted(), kind: classifyKind(title)))
    }
    return (accepted, rejected)
}
