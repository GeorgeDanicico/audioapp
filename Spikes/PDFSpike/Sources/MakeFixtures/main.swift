import Foundation
import CoreGraphics
import CoreText
import AppKit
import PDFKit

// Generates synthetic book-like PDFs (public-domain text: Marcus Aurelius, Meditations, George Long translation).

let W: CGFloat = 612, H: CGFloat = 792
let ML: CGFloat = 86
let textW: CGFloat = W - 2 * ML
let bodyTop: CGFloat = H - 100
let bodyBottom: CGFloat = 108

func font(_ n: String, _ s: CGFloat) -> NSFont { NSFont(name: n, size: s) ?? NSFont.systemFont(ofSize: s) }

func paraStyle(firstIndent: CGFloat) -> CTParagraphStyle {
    var fi = firstIndent
    return withUnsafeMutablePointer(to: &fi) { p in
        let settings = [CTParagraphStyleSetting(spec: .firstLineHeadIndent, valueSize: MemoryLayout<CGFloat>.size, value: p)]
        return CTParagraphStyleCreate(settings, 1)
    }
}

let psKey = NSAttributedString.Key(rawValue: kCTParagraphStyleAttributeName as String)
let supKey = NSAttributedString.Key(rawValue: kCTSuperscriptAttributeName as String)

func attr(_ s: String, _ f: NSFont, indent: CGFloat = 0) -> NSMutableAttributedString {
    NSMutableAttributedString(string: s, attributes: [.font: f, psKey: paraStyle(firstIndent: indent)])
}

final class Builder {
    let ctx: CGContext
    var page = -1
    var y: CGFloat = 0
    var header: (Int) -> String? = { _ in nil }
    var footerText: ((Int) -> String?)? = nil
    var curHeader = true, curFooter = true
    var dests: [(String, Int, CGPoint)] = []

    init(url: URL, title: String?, author: String?) {
        var box = CGRect(x: 0, y: 0, width: W, height: H)
        var aux: [CFString: Any] = [:]
        if let title { aux[kCGPDFContextTitle] = title }
        if let author { aux[kCGPDFContextAuthor] = author }
        ctx = CGContext(url as CFURL, mediaBox: &box, aux as CFDictionary)!
    }

    func width(_ s: NSAttributedString) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil))
    }
    func line(_ s: NSAttributedString, x: CGFloat, baseline: CGFloat) {
        ctx.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(CTLineCreateWithAttributedString(s), ctx)
    }
    func centered(_ s: NSAttributedString, baseline: CGFloat) {
        line(s, x: (W - width(s)) / 2, baseline: baseline)
    }

    func newPage(header h: Bool = true, footer f: Bool = true) {
        if page >= 0 { ctx.endPDFPage() }
        ctx.beginPDFPage(nil)
        page += 1
        curHeader = h; curFooter = f
        if h, let t = header(page) {
            centered(attr(t, font("Times-Italic", 9)), baseline: H - 46)
        }
        if f { centered(attr(footerText?(page) ?? "\(page + 1)", font("Helvetica", 10)), baseline: 38) }
        y = bodyTop
    }
    func continuePage() { newPage(header: curHeader, footer: curFooter) }

    func mark(_ label: String, extra: CGFloat = 3) {
        let pt = CGPoint(x: ML, y: y + extra)
        dests.append((label, page, pt))
        ctx.addDestination(label as CFString, at: pt)   // named destination used by the outline
    }

    func heading(_ text: String, _ f: NSFont, label: String? = nil, center: Bool = false, after: CGFloat = 18) {
        if let label { mark(label) }
        let a = attr(text, f)
        let base = y - f.pointSize * 0.95
        if center { centered(a, baseline: base) } else { line(a, x: ML, baseline: base) }
        y = base - f.pointSize * 0.3 - after
    }

    func para(_ s: NSAttributedString, gap: CGFloat = 10) {
        let fs = CTFramesetterCreateWithAttributedString(s)
        var loc = 0
        while loc < s.length {
            let avail = y - bodyBottom
            if avail < 30 { continuePage(); continue }
            let rect = CGRect(x: ML, y: bodyBottom, width: textW, height: y - bodyBottom)
            let frame = CTFramesetterCreateFrame(fs, CFRange(location: loc, length: 0), CGPath(rect: rect, transform: nil), nil)
            let vr = CTFrameGetVisibleStringRange(frame)
            if vr.length == 0 { continuePage(); continue }
            CTFrameDraw(frame, ctx)
            let lines = CTFrameGetLines(frame) as! [CTLine]
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            var descent: CGFloat = 0
            CTLineGetTypographicBounds(lines.last!, nil, &descent, nil)
            y = rect.origin.y + origins.last!.y - descent - gap
            loc += vr.length
            if loc < s.length { continuePage() }
        }
    }
    func body(_ text: String, size: CGFloat = 12, indent: CGFloat = 14) {
        para(attr(text, font("Times-Roman", size), indent: indent))
    }

    func footnote(_ lines: [String]) {
        var by: CGFloat = 92
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: ML, y: by + 11)); ctx.addLine(to: CGPoint(x: ML + 80, y: by + 11)); ctx.strokePath()
        for l in lines { line(attr(l, font("Times-Roman", 8)), x: ML, baseline: by); by -= 10 }
    }

    func finish() { ctx.endPDFPage(); ctx.closePDF() }
}

// MARK: text bank

let intro = [
    "The Emperor Marcus Aurelius Antoninus wrote these thoughts for himself, in the intervals of public business and on the march, and he gave them no title. They are the private notes of a man who held the highest o\u{FB03}ce in the world and who yet tried each morning to remember that he was only a small part of a larger whole.",
    "Nothing in the book is meant for a reader. It is a record of exercises: a reminder to be patient with the idle and the ungrateful, to be content with what the day brings, and to hold the passions in check. The style is plain and sometimes abrupt, and the order of the thoughts is loose.",
    "The translation that follows is the one made by George Long in the nineteenth century. It is in the public domain, and the text has been divided into a small number of books for the purpose of this test edition.",
]
let book1: [String] = [
    "From my grandfather Verus I learned good morals and the government of my temper. From the reputation and remembrance of my father, modesty and a manly character. From my mother, piety and beneficence, and abstinence, not only from evil deeds, but even from evil thoughts; and further, simplicity in my way of living, far removed from the habits of the rich.",
    "From my governor, to be neither of the green nor of the blue party at the games in the Circus, nor a partisan either of the Parmularius or the Scutarius at the gladiators' fights; from him too I learned endurance of labour, and to want little, and to work with my own hands, and not to meddle with other people's affairs, and not to be ready to listen to slander.",
    "From Rusticus I received the impression that my character required improvement and discipline; and from him I learned not to be led astray to sophistic emulation, nor to writing on speculative matters, nor to delivering little hortatory orations. I learned also to read carefully, and not to be satis\u{FB01}ed with a super\u{FB01}cial understanding of a book; and to supply myself with infor-\u{2028}mation from the discourses of Epictetus",  // marker appended by caller
    "From Apollonius I learned freedom of will and undeviating steadiness of purpose; and to look to nothing else, not even for a moment, except to reason; and to be always the same, in sharp pains, on the occasion of the loss of a child, and in long illness; and to see clearly in a living example that the same man can be both most resolute and yielding. I owe to the gods that the \u{FB01}rst of my teachers were good, and that I was not hurried into o\u{FB00}ence.",
]
let book1Tail = ", which he lent me out of his own collection."
let book2 = [
    "Begin the morning by saying to thyself, I shall meet with the busy-body, the ungrateful, arrogant, deceitful, envious, unsocial.\u{00B2} All these things happen to them by reason of their ignorance of what is good and evil.",
    "But I who have seen the nature of the good that it is beautiful, and of the bad that it is ugly, and the nature of him who does wrong, that it is akin to me, not only of the same blood or seed, but that it participates in the same intelligence and the same portion of the divinity, I can neither be injured by any of them, for no one can fix on me what is ugly, nor can I be angry with my kinsman, nor hate him.",
    "For we are made for co-operation, like feet, like hands, like eyelids, like the rows of the upper and lower teeth. To act against one another then is contrary to nature; and it is acting against one another to be vexed and to turn away.",
]
let book3 = [
    "We ought to consider not only that our life is daily wasting away and a smaller part of it is left, but another thing also must be taken into the account, that if a man should live longer, it is quite uncertain whether the understanding will still continue sufficient for the comprehension of things, and retain the power of contemplation which strives to acquire the knowledge of the divine and the human.",
    "For if he shall begin to fall into dotage, perspiration and nutrition and imagination and appetite, and whatever else there is of the kind, will not fail; but the power of making use of ourselves, and filling up the measure of our duty, and clearly separating all appearances, and considering whether a man should now depart from life, and whatever else of the kind absolutely requires a disciplined reason, all this is already extinguished.",
    "We must make haste then, not only because we are every moment nearer to death, but also because the conception of things and the understanding of them cease first.",
]
let book4 = [
    "That which rules within, when it is according to nature, is so affected with respect to the events which happen, that it always easily changes on account of that which is possible and is presented to it. For it requires no definite material, but it moves toward its purpose under certain conditions; and it makes a material for itself out of that which opposes it, as fire lays hold of what falls into it.",
    "Men seek retreats for themselves, houses in the country, sea-shores, and mountains; and thou too art wont to desire such things very much. But this is altogether a mark of the most common sort of men, for it is in thy power whenever thou shalt choose to retire into thyself.",
    "For nowhere either with more quiet or more freedom from trouble does a man retire than into his own soul.",
]

func supString(_ base: String, sup: String, tail: String, size: CGFloat = 12) -> NSAttributedString {
    let m = attr(base, font("Times-Roman", size), indent: 14)
    let s = NSMutableAttributedString(string: sup, attributes: [.font: font("Times-Roman", size * 0.6), supKey: 1])
    let t = NSAttributedString(string: tail, attributes: [.font: font("Times-Roman", size)])
    m.append(s); m.append(t)
    return m
}

// MARK: with-outline.pdf

func makeWithOutline(url: URL, pageOf: [String: Int]) -> [(String, Int, CGPoint)] {
    let b = Builder(url: url, title: "Meditations", author: "Marcus Aurelius")
    b.header = { p in p % 2 == 0 ? "MEDITATIONS" : "Marcus Aurelius \u{00B7} George Long, translator" }
    let serifB = font("Times-Bold", 26)

    // 0 title page
    b.newPage(header: false, footer: false)
    b.y = 520
    b.mark("Title Page", extra: 20)
    b.centered(attr("MEDITATIONS", font("Times-Bold", 40)), baseline: 520)
    b.centered(attr("Marcus Aurelius", font("Times-Roman", 20)), baseline: 470)
    b.centered(attr("Translated by George Long", font("Times-Italic", 14)), baseline: 440)

    // 1 copyright
    b.newPage(header: false, footer: false)
    b.y = 300
    let cp = attr("Meditations\nTranslated by George Long\n\nThis edition copyright \u{00A9} 2026. Test fixture generated for software testing. The underlying text is in the public domain.\n\nISBN 000-0-00000-000-0\n\nAll rights reserved. No part of this fixture may be mistaken for a real book.", font("Times-Roman", 9), indent: 0)
    b.para(cp)

    // 2 contents
    b.newPage(header: false, footer: true)
    b.heading("Contents", font("Times-Bold", 22), label: "Contents", after: 24)
    for (t, k) in [("Introduction", "Introduction"), ("Book One", "Book One"), ("Book Two", "Book Two"), ("Book Three", "Book Three"), ("Book Four", "Book Four"), ("Notes", "Notes"), ("Index", "Index")] {
        let pg = (pageOf[k] ?? 0) + 1
        b.para(attr("\(t) .............................................. \(pg)", font("Times-Roman", 12)), gap: 6)
    }

    // 3 introduction
    b.newPage()
    b.heading("Introduction", serifB, label: "Introduction", after: 22)
    intro.forEach { b.body($0) }

    // 4-5 Book One
    b.newPage()
    b.mark("The Meditations")
    b.heading("Book One", serifB, label: "Book One", after: 22)
    for (i, p) in book1.enumerated() {
        if i == 2 {
            b.para(supString(p, sup: "1", tail: book1Tail))
            b.footnote(["1 Epictetus, the Stoic philosopher, was a freedman; his discourses", "were recorded by Arrian."])
        } else { b.body(p) }
    }
    b.body("From Alexander the Grammarian, to refrain from fault-finding, and not in a reproachful way to chide those who uttered any barbarous or solecistic or strange-sounding expression; but dexterously to introduce the very expression which ought to have been used, in the way of answer or giving confirmation, or joining in an inquiry about the thing itself, not about the word, or by some other fit suggestion.")
    b.body("From Fronto I learned to observe what envy and duplicity and hypocrisy are in a tyrant, and that generally those among us who are called Patricians are rather deficient in paternal affection.")

    // Book Two
    b.newPage()
    b.heading("Book Two", serifB, label: "Book Two", after: 22)
    for (i, p) in book2.enumerated() {
        if i == 0 {
            let parts = p.components(separatedBy: "\u{00B2}")
            b.para(attr(parts[0] + "\u{00B2}" + parts[1], font("Times-Roman", 12), indent: 14))
            b.footnote(["\u{00B2} The Greek text lists six faults; the translator has kept all of them."])
        } else { b.body(p) }
    }

    // Book Three
    b.newPage()
    b.heading("Book Three", serifB, label: "Book Three", after: 22)
    book3.forEach { b.body($0) }
    b.body("Remember how long thou hast been putting off these things, and how often thou hast received an opportunity from the gods, and yet dost not use it. Thou must now at last perceive of what universe thou art a part, and of what administrator of the universe thy existence is an efflux, and that a limit of time is fixed for thee, which if thou dost not use for clearing away the clouds from thy mind, it will go and thou wilt go, and it will never return.")
    b.body("Every moment think steadily as a Roman and a man to do what thou hast in hand with perfect and simple dignity, and feeling of affection, and freedom, and justice; and to give thyself relief from all other thoughts.")

    // Book Four
    b.newPage()
    b.heading("Book Four", serifB, label: "Book Four", after: 22)
    book4.forEach { b.body($0) }

    // Notes
    b.newPage()
    b.heading("Notes", serifB, label: "Notes", after: 22)
    for n in ["1  Epictetus, the lame Stoic, lived first as a slave and then as a freedman; Arrian wrote down his lectures.",
              "2  Long's note on the faults of the busy-body and the unsocial man refers to the opening of the second book.",
              "3  The comparison of men to the parts of one body is a favourite figure with the Stoics."] {
        b.body(n, indent: 0)
    }

    // Index
    b.newPage()
    b.heading("Index", serifB, label: "Index", after: 22)
    for n in ["Alexander the Grammarian, 6", "Antoninus, 4", "Apollonius, 6", "Epictetus, 5, 11", "Fronto, 6", "Rusticus, 5", "Verus, 5"] {
        b.body(n, indent: 0)
    }

    // PDFKit's PDFDocument.write(to:) silently drops outlineRoot, so the outline is written through CoreGraphics.
    func node(_ title: String, _ children: [[String: Any]] = []) -> [String: Any] {
        let dst = b.dests.first { $0.0 == title }!
        let rect = CGRect(x: dst.2.x, y: dst.2.y, width: 1, height: 1)
        var d: [String: Any] = [kCGPDFOutlineTitle as String: title,
                                kCGPDFOutlineDestination as String: dst.1 + 1,   // one-based page number
                                kCGPDFOutlineDestinationRect as String: CGRectCreateDictionaryRepresentation(rect)]
        if !children.isEmpty { d[kCGPDFOutlineChildren as String] = children }
        return d
    }
    let tree: [String: Any] = [kCGPDFOutlineChildren as String: [
        node("Title Page"), node("Contents"), node("Introduction"),
        node("The Meditations", [node("Book One"), node("Book Two"), node("Book Three"), node("Book Four")]),
        node("Notes"), node("Index"),
    ]]
    CGPDFContextSetOutline(b.ctx, tree as CFDictionary)
    b.finish()
    return b.dests
}

// MARK: no-outline.pdf

func makeNoOutline(url: URL) {
    let b = Builder(url: url, title: nil, author: nil)
    b.header = { _ in "MEDITATIONS" }
    let h1 = font("Helvetica-Bold", 24), h2 = font("Helvetica-Bold", 16)

    b.newPage(header: false, footer: false)
    b.centered(attr("MEDITATIONS", font("Helvetica-Bold", 38)), baseline: 480)
    b.centered(attr("Marcus Aurelius", font("Helvetica", 18)), baseline: 440)

    b.newPage()
    b.heading("Introduction", h1, after: 20)
    intro.forEach { b.body($0) }

    func chapter(_ n: Int, _ title: String, newPage: Bool, _ paras: [String]) {
        if newPage { b.newPage() } else { b.y -= 34 }
        b.heading("CHAPTER \(n)", h1, after: 4)
        b.heading(title, h2, after: 18)
        paras.forEach { b.body($0) }
    }
    chapter(1, "What I Owe to Others", newPage: true, [book1[0], book1[1], "He held that nothing is more self-\u{2028}evident than the duty of a man to his neighbour, and that a certain ﬁrmness of character, which the ﬁrst teachers of the young should cultivate, is the ﬂower of a good education.", book1[3]])
    chapter(2, "The Morning Resolve", newPage: false, [book2[0].replacingOccurrences(of: "\u{00B2}", with: ""), book2[1], book2[2]])
    chapter(3, "On the Shortness of Life", newPage: false, book3)
    chapter(4, "The Ruling Faculty", newPage: true, book4 + [book3[1]])
    chapter(5, "Of the Common Nature", newPage: false, [book2[1], book3[2], book4[2]])
    b.y -= 34
    b.heading("Epilogue", h1, after: 20)
    b.body("Thus the thoughts of the Emperor end without ceremony, as they began. He asks only that a man do the work in front of him, remember that he is a part of the whole, and be ready to depart when the time comes, as an olive falls when it is ripe, blessing the earth that bore it.")
    b.finish()
}

// MARK: metadata.pdf

func makeMetadata(url: URL) {
    let b = Builder(url: url, title: "The Meditations (Test Edition)", author: "Marcus Aurelius")
    b.newPage(header: false, footer: false)
    b.heading("A tiny document", font("Times-Bold", 20), after: 14)
    b.body("This one-page PDF exists only to carry Title and Author document attributes.")
    b.finish()
}

/// CoreGraphics always writes outline destinations as /FitR, which PDFKit reports as an "unspecified" point.
/// Real-world books (Word, LaTeX/hyperref, InDesign) normally use /XYZ left top zoom. To exercise that path we patch
/// the bytes in place (same length, space padded, so xref offsets stay valid). The "Index" entry is left as /FitR.
func patchXYZ(url: URL) throws {
    let data = try Data(contentsOf: url)
    guard let text = String(data: data, encoding: .isoLatin1) else { return }
    let re = try NSRegularExpression(pattern: "/FitR (\\S+) (\\S+) (\\S+) (\\S+)")
    var out: [String] = []
    for line in text.components(separatedBy: "\n") {
        if line.contains("/FitR") && line.contains("/Dest") && !line.contains("(Index)") {
            var l = line
            let ns = l as NSString
            if let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) {
                let orig = ns.substring(with: m.range)
                var rep = "/XYZ \(ns.substring(with: m.range(at: 1))) \(ns.substring(with: m.range(at: 2))) 0"
                rep += String(repeating: " ", count: orig.count - rep.count)
                l = ns.replacingCharacters(in: m.range, with: rep)
            }
            out.append(l)
        } else { out.append(line) }
    }
    try out.joined(separator: "\n").data(using: .isoLatin1)!.write(to: url)
}

// MARK: toc-offset.pdf (Milestone 1.2 task 4)
//
// Page layout, 0-based PDF page index (printed page = pageIndex - 5, so printed 1 = pageIndex 6, the 7th page):
//   0 cover | 1 title | 2 copyright | 3-4 contents (2 pages, roman footers iv, v) | 5 dedication
//   6.. body: Introduction, Chapters 1-6, Notes, Index. Running header (chapter title, 9 pt italic, top zone) and
//   printed page number (bottom zone) on every body page. Chapters 2 and 5 start mid-page; Chapter 3's heading is
//   split over two lines ("CHAPTER 3" / title); Chapter 6's contents entry wraps onto a second line. No outline.

let tocOffset = 5   // pageIndex - printedPage; printed page 1 is PDF page index 6

struct TocSection {
    var title: String          // as printed in the contents (wrapped lines joined with a space)
    var kind: String           // front / body / back
    var page: Int              // 0-based PDF page index of the heading
    var headingText: [String]  // heading lines as they appear in the body
    var printedPage: Int?
}

func tocPool() -> [String] {
    (intro + book1 + book2 + book3 + book4 + [book1Tail.dropFirst(2).description])
        .filter { !$0.contains("\u{2028}") && !$0.contains("\u{00B2}") && $0.count > 80 }
}

func romanFooter(_ i: Int) -> String { ["i", "ii", "iii", "iv", "v", "vi"][i] }

func makeTocOffset(url: URL, startPages: [String: Int]) -> [TocSection] {
    let b = Builder(url: url, title: nil, author: nil)
    var running = ""
    b.header = { _ in running }
    let pool = tocPool()
    let h1 = font("Helvetica-Bold", 24), h2 = font("Helvetica-Bold", 16), hs = font("Helvetica-Bold", 16)
    var sections: [TocSection] = []

    // 0 cover
    b.newPage(header: false, footer: false)
    b.centered(attr("A SMALL BOOK OF DUTY", font("Helvetica-Bold", 34)), baseline: 480)
    b.centered(attr("Marcus Aurelius", font("Helvetica", 18)), baseline: 430)
    // 1 title page
    b.newPage(header: false, footer: false)
    b.centered(attr("A Small Book of Duty", font("Times-Bold", 30)), baseline: 500)
    b.centered(attr("Selected Thoughts", font("Times-Italic", 16)), baseline: 468)
    b.centered(attr("Marcus Aurelius", font("Times-Roman", 20)), baseline: 400)
    b.centered(attr("Test Edition Press", font("Times-Roman", 12)), baseline: 120)
    // 2 copyright
    b.newPage(header: false, footer: false)
    b.y = 300
    b.para(attr("A Small Book of Duty\nCopyright \u{00A9} 2026 Test Edition Press.\n\nThis fixture was generated for software testing. The underlying text is in the public domain.\n\nISBN 000-0-00000-001-6\n\nAll rights reserved.", font("Times-Roman", 9), indent: 0))

    // Contents (2 pages). Entries: (label, key, wrapAfter) ; wrapped entries break before the given words.
    let entries: [(String, String, String?)] = [
        ("Introduction", "Introduction", nil),
        ("Chapter 1: What I Owe to Others", "Chapter 1", nil),
        ("Chapter 2: The Morning Resolve", "Chapter 2", nil),
        ("Chapter 3: On the Shortness of Life", "Chapter 3", nil),
        ("Chapter 4: The Ruling Faculty", "Chapter 4", nil),
        ("Chapter 5: Of the Common Nature", "Chapter 5", nil),
        ("Chapter 6: The Inner Citadel of the Mind", "Chapter 6", "of the Mind"),
        ("Notes", "Notes", nil),
        ("Index", "Index", nil),
    ]
    let tf = font("Times-Roman", 12)
    func tocLine(_ text: String, page: Int?, indent: CGFloat) {
        // One drawn string: text, dot leaders, page number right-aligned (approximately) at the right margin.
        var s = text
        if let page {
            let num = "\(page)"
            let target = textW - indent
            let fixed = b.width(attr(text + "  " + num, tf))
            let dotW = b.width(attr(". ", tf)) / 2
            let n = max(3, Int((target - fixed) / dotW))
            s = text + " " + String(repeating: ".", count: n) + " " + num
        }
        b.ctx.textPosition = .zero
        b.line(attr(s, tf), x: ML + indent, baseline: b.y - 12)
        b.y -= 12 + 14
    }
    for pageNo in 0..<2 {
        b.newPage(header: false, footer: false)
        b.centered(attr(romanFooter(3 + pageNo), font("Helvetica", 10)), baseline: 38)
        if pageNo == 0 { b.heading("Contents", font("Times-Bold", 22), after: 30) }
        else { b.heading("Contents (continued)", font("Times-Bold", 22), after: 30) }
        let chunk = pageNo == 0 ? Array(entries[0..<5]) : Array(entries[5...])
        for (label, key, wrap) in chunk {
            let pg = startPages[key].map { $0 - tocOffset }
            if let wrap, let r = label.range(of: " " + wrap) {
                tocLine(String(label[..<r.lowerBound]), page: nil, indent: 0)
                b.y += 4
                tocLine(wrap, page: pg, indent: 18)
            } else { tocLine(label, page: pg, indent: 0) }
        }
    }
    // 5 dedication
    b.newPage(header: false, footer: false)
    b.centered(attr("To the reader who begins again each morning.", font("Times-Italic", 13)), baseline: 430)

    // Body.
    var starts: [String: Int] = [:]
    func para(_ c: Int, _ i: Int) { b.body(pool[(c * 3 + i) % pool.count]) }
    func footer() { }
    func section(_ key: String, title: String, heading: [String], kind: String, newPage: Bool, running r: String,
                 paras: Int, c: Int, split: Bool = false) {
        if newPage { running = r; b.newPage() } else { b.y -= 30; running = r }
        starts[key] = b.page
        if split {
            b.heading(heading[0], h1, after: 4)
            b.heading(heading[1], h2, after: 18)
        } else {
            b.heading(heading[0], key.hasPrefix("Chapter") ? hs : h1, after: 18)
        }
        sections.append(TocSection(title: title, kind: kind, page: b.page, headingText: heading,
                                   printedPage: b.page - tocOffset))
        for i in 0..<paras { para(c, i) }
    }
    func printed() { }
    // Footers: body pages carry the printed page number. Builder prints pageIndex+1, so override below.
    b.footerText = { p in p >= 6 ? "\(p - tocOffset)" : nil }

    section("Introduction", title: "Introduction", heading: ["Introduction"], kind: "body", newPage: true, running: "Introduction", paras: 3, c: 0)
    section("Chapter 1", title: "Chapter 1: What I Owe to Others", heading: ["Chapter 1: What I Owe to Others"], kind: "body", newPage: true, running: "What I Owe to Others", paras: 5, c: 1)
    section("Chapter 2", title: "Chapter 2: The Morning Resolve", heading: ["Chapter 2: The Morning Resolve"], kind: "body", newPage: false, running: "The Morning Resolve", paras: 6, c: 2)
    section("Chapter 3", title: "Chapter 3: On the Shortness of Life", heading: ["CHAPTER 3", "On the Shortness of Life"], kind: "body", newPage: true, running: "On the Shortness of Life", paras: 7, c: 3, split: true)
    section("Chapter 4", title: "Chapter 4: The Ruling Faculty", heading: ["Chapter 4: The Ruling Faculty"], kind: "body", newPage: true, running: "The Ruling Faculty", paras: 5, c: 4)
    section("Chapter 5", title: "Chapter 5: Of the Common Nature", heading: ["Chapter 5: Of the Common Nature"], kind: "body", newPage: false, running: "Of the Common Nature", paras: 6, c: 5)
    section("Chapter 6", title: "Chapter 6: The Inner Citadel of the Mind", heading: ["Chapter 6: The Inner Citadel of the Mind"], kind: "body", newPage: true, running: "The Inner Citadel of the Mind", paras: 6, c: 6)

    running = "Notes"; b.newPage()
    starts["Notes"] = b.page
    b.heading("Notes", h1, after: 18)
    sections.append(TocSection(title: "Notes", kind: "back", page: b.page, headingText: ["Notes"], printedPage: b.page - tocOffset))
    for n in ["1  Epictetus, the lame Stoic, lived first as a slave and then as a freedman; Arrian wrote down his lectures.",
              "2  Long's note on the faults of the busy-body and the unsocial man refers to the opening of the second chapter.",
              "3  The comparison of men to the parts of one body is a favourite figure with the Stoics.",
              "4  The passage on retiring into oneself is often quoted apart from its context.",
              "5  The translator has kept the original order of the thoughts throughout."] { b.body(n, indent: 0) }

    running = "Index"; b.newPage()
    starts["Index"] = b.page
    b.heading("Index", h1, after: 18)
    sections.append(TocSection(title: "Index", kind: "back", page: b.page, headingText: ["Index"], printedPage: b.page - tocOffset))
    for n in ["Alexander the Grammarian, 8", "Antoninus, 21", "Apollonius, 9", "Epictetus, 8, 31", "Fronto, 8", "Rusticus, 8", "Verus, 7"] { b.body(n, indent: 0) }
    b.finish()
    tocStartPages = starts
    return sections
}
var tocStartPages: [String: Int] = [:]

/// Line index of `text` on a page, in reading order (top to bottom), as the app's LineExtractor orders lines.
func lineIndex(of text: String, on page: PDFPage) -> Int? {
    let ns = (page.string ?? "") as NSString
    var found: [(top: CGFloat, left: CGFloat, text: String)] = []
    ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, r, _, _ in
        let raw = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let sel = page.selection(for: r) else { return }
        let bb = sel.bounds(for: page)
        found.append((-bb.maxY, bb.minX, raw))
    }
    let sorted = found.enumerated().sorted { ($0.element.top, $0.offset) < ($1.element.top, $1.offset) }.map(\.element)
    // Skip the running header (top zone) so a heading equal to the header text resolves to the heading itself.
    let headerLimit = -(page.bounds(for: .cropBox).height - 70)   // lines above this are in the header zone
    return sorted.firstIndex { $0.text == text && $0.top >= headerLimit }
}

func writeTocOffset(dir: URL) throws {
    let url = dir.appendingPathComponent("toc-offset.pdf")
    _ = makeTocOffset(url: url, startPages: [:])
    let first = tocStartPages
    let sections = makeTocOffset(url: url, startPages: first)
    guard tocStartPages == first else { fatalError("toc-offset pagination changed between passes") }
    let doc = PDFDocument(url: url)!
    var out: [[String: Any]] = [[
        "title": "Front matter", "kind": "front",
        "start": ["pageIndex": 0, "lineIndex": 0], "headingLines": 0, "headingText": [String](),
    ]]
    for s in sections {
        guard let li = lineIndex(of: s.headingText[0], on: doc.page(at: s.page)!) else { fatalError("heading not found: \(s.title)") }
        out.append(["title": s.title, "kind": s.kind,
                    "start": ["pageIndex": s.page, "lineIndex": li],
                    "headingLines": s.headingText.count, "headingText": s.headingText,
                    "printedPage": s.printedPage as Any])
    }
    let root: [String: Any] = [
        "_comment": "Expected chapter list for toc-offset.pdf (Milestone 1.2). Positions are 0-based: pageIndex is the PDF page index, lineIndex is the index in the page's lines as produced by LineExtractor (reading order, headers and page numbers included). Printed page number = pageIndex - pageOffset, so printed page 1 is pageIndex 6 (the 7th page) and pageOffset is 5. title is the contents entry as printed (leaders and page number removed, wrapped lines joined by one space); headingText lists the heading lines as they appear in the body (headingLines = its count). The first entry is the front-matter section (cover, title, copyright, contents, dedication): everything before the first chapter, kind front, no heading. Each section runs to the next entry's start; the last runs to the end of the book. tocPages are the 0-based PDF page indexes of the printed contents. No outline in the PDF.",
        "tocPages": [3, 4], "pageOffset": tocOffset, "pageCount": doc.pageCount,
        "sections": out,
    ]
    let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: dir.appendingPathComponent("toc-offset.expected.json"))
    print("Wrote toc-offset.pdf (+ .expected.json) with \(doc.pageCount) pages; sections:")
    for s in out { print("  \(s["title"]!) -> \(s["start"]!)") }
}

// Usage: swift run MakeFixtures [outDir]            writes every fixture (default outDir: fixtures)
//        swift run MakeFixtures --toc-only <dir>     writes only toc-offset.pdf + toc-offset.expected.json into <dir>
//        swift run MakeFixtures --cleanup-only <dir> writes only cleanup.pdf + cleanup.expected.{txt,json} into <dir>
//        (used for Tests/AudiobookCoreTests/Fixtures so the older fixtures are not rewritten)
if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "--toc-only" {
    let d = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try writeTocOffset(dir: d)
    exit(0)
}
if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "--cleanup-only" {
    let d = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try writeCleanup(dir: d)
    exit(0)
}
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "fixtures"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
let outURL = URL(fileURLWithPath: outDir, isDirectory: true)

let wo = outURL.appendingPathComponent("with-outline.pdf")
let pass1 = makeWithOutline(url: wo, pageOf: [:])
var pageOf: [String: Int] = [:]
for d in pass1 { pageOf[d.0] = d.1 }
let pass2 = makeWithOutline(url: wo, pageOf: pageOf)
try patchXYZ(url: wo)
makeNoOutline(url: outURL.appendingPathComponent("no-outline.pdf"))
makeMetadata(url: outURL.appendingPathComponent("metadata.pdf"))
try writeTocOffset(dir: outURL)
try writeCleanup(dir: outURL)
print("Wrote fixtures to \(outURL.path)")
for d in pass2 { print("  dest \(d.0): page \(d.1) at (\(d.2.x), \(d.2.y))") }
