import Foundation
import CoreGraphics
import CoreText
import AppKit
import PDFKit

// cleanup.pdf: 11-page fixture for the Milestone 1.3 text-cleanup tests (see docs/MILESTONE-1.3-PLAN.md, task 3).
// Page size 396 x 612. Lines are laid out by hand (greedy wrap with explicit hyphenation markers) so every
// line break, hyphenation and page break is deterministic. Markers in the source text:
//   `x¦y`   hyphenation point: drawn as `x-` / `y` when the word is split at a line end, as `xy` otherwise.
//           A trailing `¦` is a literal line-end hyphen (used just before a forced page break).
//   `x-|y`  compound hyphen: the line may break after the hyphen; the hyphen is always kept.
//   U+000C  forced page break inside a paragraph (the paragraph continues on the next page).
// The expected (spoken) text is derived from the same source by `cleanRaw`.

private let cW: CGFloat = 396, cH: CGFloat = 612, cML: CGFloat = 50
private let cTextW = cW - 2 * cML
private let cPitch: CGFloat = 15
private let cTop: CGFloat = 540          // top of the first body line box
private let cBodyFont = font("Times-Roman", 12)

private struct CPage { var header: String?; var number: String; var bottom: CGFloat = 90 }

private final class CleanupBook {
    let ctx: CGContext
    var pages: [CPage]
    var page = -1
    var y: CGFloat = cTop
    var bottom: CGFloat = 90
    var atTop = true
    var blocks: [String] = []          // expected paragraphs of the capture range
    var capturing = false
    var log: [String] = []

    init(url: URL, pages: [CPage]) {
        var box = CGRect(x: 0, y: 0, width: cW, height: cH)
        let aux: [CFString: Any] = [kCGPDFContextTitle: "A Small Book of Duty", kCGPDFContextAuthor: "Test Author"]
        ctx = CGContext(url as CFURL, mediaBox: &box, aux as CFDictionary)!
        self.pages = pages
    }

    func w(_ s: String, _ f: NSFont = cBodyFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attr(s, f)), nil, nil, nil))
    }
    func draw(_ s: String, _ f: NSFont, x: CGFloat, baseline: CGFloat, justifyTo: CGFloat? = nil) {
        var line = CTLineCreateWithAttributedString(attr(s, f))
        if let j = justifyTo, let jl = CTLineCreateJustifiedLine(line, 1.0, Double(j)) { line = jl }
        ctx.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, ctx)
    }
    func centered(_ s: String, _ f: NSFont, baseline: CGFloat) {
        draw(s, f, x: (cW - w(s, f)) / 2, baseline: baseline)
    }

    func nextPage() {
        if page >= 0 { ctx.endPDFPage() }
        ctx.beginPDFPage(nil)
        page += 1
        let cfg = pages[page]
        if let h = cfg.header { centered(h, font("Times-Italic", 9), baseline: cH - 34) }
        if !cfg.number.isEmpty { centered(cfg.number, font("Helvetica", 10), baseline: 28) }
        y = cTop; bottom = cfg.bottom; atTop = true
    }

    func finish() { ctx.endPDFPage(); ctx.closePDF() }

    func heading(_ s: String, _ f: NSFont, center: Bool = false, before: CGFloat = 0, after: CGFloat = 8) {
        y -= atTop ? 0 : before
        let base = y - f.pointSize
        if center { centered(s, f, baseline: base) } else { draw(s, f, x: cML, baseline: base) }
        y = base - f.pointSize * 0.35 - after
        atTop = false
    }

    func footnote(_ lines: [String]) {
        var by: CGFloat = 70
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: cML, y: by + 11)); ctx.addLine(to: CGPoint(x: cML + 60, y: by + 11)); ctx.strokePath()
        for l in lines { draw(l, font("Times-Roman", 8), x: cML, baseline: by); by -= 10 }
    }

    // Wrap one piece of source text into lines. Returns the drawn lines.
    func wrap(_ text: String, firstIndent: CGFloat, tag: String) -> [String] {
        var lines: [String] = []
        var cur = ""
        func avail() -> CGFloat { cTextW - (lines.isEmpty ? firstIndent : 0) }
        for tok in text.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            var whole = tok, first: String? = nil, rest = ""
            if tok.hasSuffix("¦") { whole = String(tok.dropLast()) + "-" }
            else if let r = tok.range(of: "¦") {
                let pre = String(tok[..<r.lowerBound]), post = String(tok[r.upperBound...])
                whole = pre + post; first = pre + "-"; rest = post
            } else if let r = tok.range(of: "|") {
                let pre = String(tok[..<r.lowerBound]), post = String(tok[r.upperBound...])
                whole = pre + post; first = pre; rest = post
            }
            let joined = cur.isEmpty ? whole : cur + " " + whole
            if w(joined) <= avail() { cur = joined; continue }
            if let first, !cur.isEmpty, w(cur + " " + first) <= avail() {
                lines.append(cur + " " + first); cur = rest
                log.append("  split '\(tok)' at line end (\(tag))")
                continue
            }
            if first != nil { log.append("  NOT split '\(tok)' (\(tag))") }
            if !cur.isEmpty { lines.append(cur) }
            cur = whole
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines
    }

    func para(_ raw: String, indent: CGFloat = 0, gap: CGFloat = 0, fullLast: Bool = false) {
        if capturing { blocks.append(cleanRaw(raw)) }
        let pieces = raw.components(separatedBy: "\u{0C}")
        if !atTop { y -= gap }
        for (pi, piece) in pieces.enumerated() {
            if pi > 0 { nextPage() }
            let lines = wrap(piece, firstIndent: pi == 0 ? indent : 0, tag: "p\(page)")
            for (li, line) in lines.enumerated() {
                if y - 12 < bottom { nextPage() }
                let isLast = li == lines.count - 1
                let x = cML + ((pi == 0 && li == 0) ? indent : 0)
                let avail = cTextW - ((pi == 0 && li == 0) ? indent : 0)
                let ratio = w(line) / avail
                if isLast && fullLast { log.append("  full-width last line natural width ratio \(String(format: "%.3f", ratio))") }
                draw(line, cBodyFont, x: x, baseline: y - 12, justifyTo: (isLast && fullLast) ? avail : nil)
                log.append("p\(page) y=\(Int(y - 12)) w=\(Int(w(line))) \(line)")
                y -= cPitch
                atTop = false
            }
        }
    }
}

/// Expected spoken form of a source paragraph.
func cleanRaw(_ raw: String) -> String {
    var s = raw
    for (a, b) in [("\u{FB00}", "ff"), ("\u{FB01}", "fi"), ("\u{FB02}", "fl"), ("\u{FB03}", "ffi"), ("\u{FB04}", "ffl"),
                   ("\u{AD}", ""), ("\u{A0}", " "), ("\u{B9}", ""), ("¦", ""), ("|", ""), ("\u{0C}", "")] {
        s = s.replacingOccurrences(of: a, with: b)
    }
    return s
}

// MARK: text

private let preface1 = "These pages gather a small number of thoughts on duty, patience and the common good, arranged in two short chapters for the purpose of testing. The wording is adapted from the public-domain translation of George Long."
private let preface2 = "Nothing in the arrangement is meant to be complete. The reader is asked only to take each chapter as a morning exercise and to read it slowly."

private let ch1: [String] = [
    "The first lesson of the day is patience. A man who rises ready to be hindered is not surprised when he is hindered, and the one who expects the idle and the ungrateful finds that they trouble him less than he feared.",
    "It is no great matter to be kind to those who are kind to us. The harder work is to be gentle with the rude, to answer anger with silence, and to leave the last word to someone who wants it more than we do.",
    "Think how many have gone before thee who were as hurried and as sure of themselves as thou art now. Their names are forgotten and their quarrels are forgotten with them, and the same fate waits for the things that vex thee today.",
    "Therefore take up the work that lies before thee without complaint. If it is small, do it well; if it is great, do it step by step; and if it is not thine to do, let it pass and turn to something that is.",
    "At evening ask thyself what was done well and what was done badly, and make no excuse for either. Tomorrow will give the same work another chance.",
]

// Chapter 2, in reading order. Each paragraph carries its own marking style (indent only, gap only, ...).
private let ch2Title = "The Common Good"

func writeCleanup(dir: URL) throws {
    let url = dir.appendingPathComponent("cleanup.pdf")
    let book = "A Small Book of Duty", t1 = "Of Patience with Others"
    let cfgs: [CPage] = [
        CPage(header: nil, number: ""),                      // 0 title page
        CPage(header: nil, number: "ii"),                    // 1 preface (Roman numerals)
        CPage(header: nil, number: "iii"),                   // 2 preface continued
        CPage(header: nil, number: "1"),                     // 3 chapter 1 opening (printed 1)
        CPage(header: book, number: "2"),                    // 4 left page
        CPage(header: t1, number: "3"),                      // 5 right page: chapter title
        CPage(header: nil, number: "- 4 -"),                 // 6 chapter 2 opening
        CPage(header: ch2Title, number: "- 5 -"),            // 7 right
        CPage(header: book, number: "- 6 -", bottom: 108),   // 8 left, footnote at the bottom
        CPage(header: ch2Title, number: "- 7 -"),            // 9 right
        CPage(header: book, number: "- 8 -"),                // 10 left
    ]
    let b = CleanupBook(url: url, pages: cfgs)

    // 0 title page
    b.nextPage()
    b.y = 330
    b.centered("A SMALL BOOK OF DUTY", font("Times-Bold", 22), baseline: 330)
    b.centered("Selected Thoughts, Newly Arranged", font("Times-Italic", 13), baseline: 300)
    // 1-2 preface
    b.nextPage()
    b.heading("Preface", font("Times-Bold", 20), after: 14)
    b.para(preface1, indent: 14)
    b.nextPage()
    b.para(preface2, indent: 14)

    // 3-5 chapter 1
    b.nextPage()
    b.heading("CHAPTER 1", font("Times-Bold", 20), after: 2)
    b.heading(t1, font("Times-Bold", 14), after: 16)
    b.para(ch1[0], indent: 14); b.para(ch1[1], indent: 14)
    b.nextPage()
    b.para(ch1[2], indent: 14); b.para(ch1[3], indent: 14)
    b.nextPage()
    b.para(ch1[4], indent: 14)

    // 6-10 chapter 2
    b.nextPage()
    b.heading("CHAPTER 2", font("Times-Bold", 20), after: 2)
    b.heading(ch2Title, font("Times-Bold", 14), after: 16)
    b.capturing = true
    // Page 6: paragraphs marked by indent only (no extra gap). Ligature code points and a no-break space.
    b.para("Begin the morning by saying to thyself, I shall meet with the busy-body, the ungrateful, arrogant, deceitful, envious, unsocial. All these things happen to them by reason of their ignorance of what is good and evil, and none of them is a reason to be angry.", indent: 14)
    b.para("A person who holds an o\u{FB03}ce, or who has any charge over others, owes more patience than the rest, and should make no di\u{FB00}erence between the grateful and the ungrateful. The e\u{FB00}ort is small, the reward is a quiet mind, and a mind that is quiet is satis\u{FB01}ed with a su\u{FB03}cient answer.", indent: 14)
    b.para("In the year 170\u{A0}AD he wrote from the camp on the Danube, some 20\u{A0}miles from the river, and the note was brief. It spoke of cold, of bad bread and of the long wait for a messenger who did not come.", indent: 14)
    b.nextPage()
    // Page 7: line-end hyphenation, a paragraph whose last line is full width, then an indent-only paragraph.
    b.para("From Rusticus I received the impression that my character required improvement and discipline; and I learned to read carefully, and not to be content with a general view of a book; and to supply myself freely and as I could with infor¦mation from the discourses of Epictetus, which he lent me out of his own collection.", indent: 14)
    b.para("The day is short and the work is long; but the work that is given to thee is only the work of this day, and the day will end whether thou art ready or not. Do what is before thee as thy duty, and leave the rest to the order of things; be still.", indent: 14, fullLast: true)
    b.para("This paragraph begins with a plain indent and nothing else to mark it, directly after a line that ran to the right margin.", indent: 14)
    b.nextPage()
    // Page 8 (footnote): paragraphs marked by an extra gap only. Compound hyphen at a line end, section heading.
    b.para("Whatever happens to thee has been prepared for thee from eternity; and the implication of causes was from eternity spinning the thread of thy being, and of that which is incident to it.\u{00B9} Accept it as thou wouldst accept the weather.", gap: 9)
    b.para("That which is not good for the swarm is not good for the bee. It is plain to any man who has watched a hive, and self-|evident that a man who is useful to none is useless to himself, and the common good is the only good that is shared by all.", gap: 9)
    b.capturing = false
    b.blocks.append("The Parts of One Body")
    b.heading("The Parts of One Body", font("Times-Bold", 14), before: 14, after: 8)
    b.capturing = true
    b.para("Think of the body: the hand does not envy the foot, nor the eye the ear, for each does its work and the whole is the better. So it is with those who live together in a city, and with those who share a house.", gap: 9)
    b.footnote(["\u{00B9} The thought is Stoic; Long compares it with the saying of Chrysippus on fate."])
    // Page 9: a long semicolon-heavy sentence, a soft hyphen, then a paragraph hyphenated across the page break.
    b.nextPage()
    let long = "Consider the labourer, who rises before the light; consider the soldier on the wall, who keeps his watch through the cold; consider the helmsman, who reads the stars by night; consider the physician, who goes where the sickness is; and consider that none of these asks thanks, for each does what he was made for."
    b.para(long, gap: 9)
    b.para("It is a mark of a settled mind to recog\u{AD}nize at once what lies within its own power and what does not; the rest is noise, and the noise will pass.", gap: 9)
    b.para("Think also of the road that is made by many feet and of the well that is dug by many hands; no one of the walkers made the road, and no one of the diggers drank the whole of the water, yet every traveller who comes that way is the better for what they did.", gap: 9)
    b.para("Remember also that the man who is slow to anger is not slow to act; he has only learned that the first heat of the mind is a poor adviser, and that a day's delay costs less than an hour's haste. The wise do not hurry to be right; they wait until they are sure, and then they are quick.", gap: 9)
    b.para("Do not suppose that the common good is a thing apart from thy own, as though the city were one body and thou another. When the citizen is well, the city is well, and when the city is troubled the quiet of a single house is only a kind of borrowed time; so that what thou doest for others thou doest first for thyself, and no part of the whole can be glad while another part is in pain, and all the daily news and infor¦\u{0C}mation that reaches thee from the street each morning is only a report of how the whole body fares. Learn to read it without alarm and without scorn.", gap: 9)
    // Page 10
    b.para("When thou art tired of the work, remember that the bee does not ask to be thanked for its honey, nor the vine for its grapes. They give what they have and go on to the next thing.", gap: 9)
    b.para("Let this be the end of the morning exercise: to do the work at hand, to bear what comes, and to be of use to those nearby.", gap: 9)
    b.finish()

    for l in b.log { print(l) }
    try (b.blocks.joined(separator: "\n\n") + "\n").write(to: dir.appendingPathComponent("cleanup.expected.txt"), atomically: true, encoding: .utf8)

    let doc = PDFDocument(url: url)!
    let root: [String: Any] = [
        "_comment": "cleanup.pdf (Milestone 1.3): 11 pages, 396x612. Chapter 1 = pages 3-5, chapter 2 = pages 6-10 (0-based). cleanup.expected.txt is the cleaned text of chapter 2 as it should be spoken (chapter heading excluded), one paragraph per block separated by a blank line. Generated by Spikes/PDFSpike MakeFixtures --cleanup-only.",
        "chapter1Title": t1, "chapter1StartPage": 3,
        "chapter2Title": ch2Title, "chapter2StartPage": 6, "chapter2EndPage": 10,
        "pages": doc.pageCount,
    ]
    let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: dir.appendingPathComponent("cleanup.expected.json"))
    print("Wrote cleanup.pdf (+ .expected.txt, .expected.json): \(doc.pageCount) pages, \(b.blocks.count) expected paragraphs")
}
