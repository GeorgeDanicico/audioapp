import Foundation
import PDFKit
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)

var files: [String] = []
var wantJSON = false
var outDir = "output"
var chapterChoice: Int? = nil
var linePages: Int? = nil
var args = Array(CommandLine.arguments.dropFirst())
var ai = 0
while ai < args.count {
    let a = args[ai]
    switch a {
    case "--json": wantJSON = true
    case "--out": ai += 1; outDir = args[ai]
    case "--chapter": ai += 1; chapterChoice = Int(args[ai])
    case "--lines": ai += 1; linePages = Int(args[ai])
    case "-h", "--help":
        print("usage: PDFSpike <file.pdf> [...] [--json] [--out DIR] [--chapter N] [--lines PAGES]")
        exit(0)
    default: files.append((a as NSString).expandingTildeInPath)
    }
    ai += 1
}
if files.isEmpty { print("usage: swift run PDFSpike <file.pdf> [...] [--json] [--out DIR] [--chapter N] [--lines PAGES]"); exit(1) }
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func hr(_ t: String) { print("\n=== \(t) ===") }
func f1(_ d: Double) -> String { String(format: "%.1f", d) }

@MainActor
func run(_ path: String) {
    let url = URL(fileURLWithPath: path)
    let name = url.deletingPathExtension().lastPathComponent
    print("\n##################################################\n# \(path)\n##################################################")
    guard let doc = PDFDocument(url: url) else { print("Cannot open PDF"); return }
    if doc.isLocked { _ = doc.unlock(withPassword: "") }

    hr("Document")
    let attrs = doc.documentAttributes ?? [:]
    let title = attrs[PDFDocumentAttribute.titleAttribute] as? String
    let author = attrs[PDFDocumentAttribute.authorAttribute] as? String
    print("title:      \(title.map { "\"\($0)\"" } ?? "(none)")")
    print("author:     \(author.map { "\"\($0)\"" } ?? "(none)")")
    print("pages:      \(doc.pageCount)")
    print("isLocked:   \(doc.isLocked)   isEncrypted: \(doc.isEncrypted)   allowsCopying: \(doc.allowsCopying)")
    print("other attrs: " + attrs.filter { $0.key as? PDFDocumentAttribute != PDFDocumentAttribute.titleAttribute && $0.key as? PDFDocumentAttribute != PDFDocumentAttribute.authorAttribute }
        .map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "; "))
    if doc.isLocked { print("Document is locked; cannot extract text."); return }

    var pages: [PageData] = []
    for i in 0..<doc.pageCount { if let p = doc.page(at: i) { pages.append(extractPage(p, index: i)) } }
    let totalChars = pages.reduce(0) { $0 + $1.string.count }
    let body = bodyFontSize(pages)
    // two-pass: zones first, then header/footer detection, then full annotation
    annotate(&pages, hf: nil, body: body)
    let hf = detectHeaderFooters(pages)
    annotate(&pages, hf: hf, body: body)
    print("text chars: \(totalChars)   dominant body font size: \(f1(body))")
    if totalChars < 50 * max(1, pages.count) / 5 { print("WARNING: very little text -> likely a scanned/image PDF (needs OCR).") }
    let strMismatch = pages.enumerated().filter { (i, p) in doc.page(at: i)?.string.map { $0.count != p.string.count } ?? false }.count
    print("pages where page.string.count != attributedString.string.count: \(strMismatch)")

    // ---- cover
    if let p0 = doc.page(at: 0) {
        let box = p0.bounds(for: .mediaBox)
        let h: CGFloat = 600, w = h * box.width / box.height
        let img = p0.thumbnail(of: CGSize(width: w, height: h), for: .mediaBox)
        let cover = "\(outDir)/\(name)-cover.png"
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: cover))
            print("cover: wrote \(cover) (\(Int(img.size.width))x\(Int(img.size.height)))")
        }
    }

    // ---- header/footer
    hr("Repeated header/footer lines (top/bottom 9% of page, normalized, digits stripped)")
    if hf.details.isEmpty { print("(none; need >=4 pages)") }
    for d in hf.details { print("  [\(d.zone)] \"\(d.text)\"  on \(d.pages)/\(pages.count) pages (\(Int(d.percent))%)  rule: \(d.rule)") }
    let pn = pages.flatMap(\.lines).filter(\.isPageNumber).count
    print("  page-number lines detected (removed): \(pn)")

    // ---- lines
    hr("Lines per page (size, B=bold; flags: HDR/FTR=header/footer, PN=page number, FN=footnote, <== heading candidate)")
    let candidates = headingCandidates(pages, body: body)
    let candSet = Set(candidates.map { "\($0.page)-\($0.lineIdx)" })
    let showPages = linePages ?? (pages.count <= 15 ? pages.count : 5)
    for p in pages.prefix(showPages) {
        print("-- page \(p.index) (\(Int(p.width))x\(Int(p.height)), \(p.lines.count) lines)")
        for l in p.lines {
            var flags: [String] = []
            if l.isPageNumber { flags.append("PN") } else if l.isHeaderFooter { flags.append(l.zone == "top" ? "HDR" : "FTR") }
            if l.isFootnote { flags.append("FN") }
            if l.supRemoved > 0 { flags.append("sup×\(l.supRemoved)") }
            let y = l.hasBounds ? String(format: "y=%3.0f", l.midY) : "y=  ?"
            let mark = candSet.contains("\(l.page)-\(l.idx)") ? " <== heading" : ""
            let t = l.text.count > 70 ? String(l.text.prefix(70)) + "…" : l.text
            print(String(format: "  L%02d %5@ %@ %@ ", l.idx, f1(l.size) as NSString, l.bold ? "B" : " ", y) + "\(flags.isEmpty ? "" : "[" + flags.joined(separator: ",") + "] ")\"\(t)\"\(mark)")
        }
    }
    if showPages < pages.count { print("  … (\(pages.count - showPages) more pages; use --lines N)") }

    // ---- outline
    hr("Outline")
    let outline = readOutline(doc: doc, pages: pages)
    if outline.isEmpty { print("(no outline)") }
    for e in outline {
        let ind = String(repeating: "  ", count: e.depth)
        let dest = e.pageIndex.map { "page \($0)" + (e.destUnspecified ? " (y unspecified)" : String(format: " @ (%.0f, %.0f)", e.destX ?? 0, e.destY ?? 0)) } ?? "NO DEST"
        print("\(ind)- \"\(e.label)\" -> \(dest)")
        if e.pageIndex != nil {
            print("\(ind)    offset(lines)=\(e.offsetByLines.map(String.init) ?? "-") offset(charIndex)=\(e.offsetByCharIndex.map(String.init) ?? "-") agree=\(e.methodsAgree.map(String.init) ?? "-") labelMatch=\(e.labelMatchesText.map(String.init) ?? "-")")
            print("\(ind)    text: \"\(e.preview ?? "")\"")
        }
    }

    // ---- heuristics
    hr("Heuristic chapter detection (heading candidates + regex)")
    let (cc, rejected) = chapterCandidates(candidates, pages: pages)
    for c in cc { print(String(format: "  p%d off=%d score=%.1f kind=%@ \"%@\"  [%@]", c.page, c.offset, c.score, c.kind, c.title, c.reasons.joined(separator: ","))) }
    if cc.isEmpty { print("  (none)") }
    for r in rejected { print("  rejected: \(r)") }

    // ---- chosen strategy
    struct Start { var title: String; var page: Int; var offset: Int; var depth: Int; var source: String; var kind: String }
    var starts: [Start] = []
    var strategy = ""
    let usable = outline.filter { $0.pageIndex != nil && $0.offsetByLines != nil }
    let distinctPages = Set(usable.map { $0.pageIndex! }).count
    if usable.count >= 3 && distinctPages >= 2 {
        strategy = "outline"
        starts = usable.map { Start(title: $0.label, page: $0.pageIndex!, offset: $0.offsetByLines!, depth: $0.depth, source: "outline", kind: classifyKind($0.label)) }
        // dedupe identical start positions: keep deepest
        var best: [String: Start] = [:]
        for s in starts { let k = "\(s.page)-\(s.offset)"; if let o = best[k], o.depth >= s.depth { continue }; best[k] = s }
        starts = Array(best.values)
    } else {
        strategy = "heuristic"
        starts = cc.map { Start(title: $0.title, page: $0.page, offset: $0.offset, depth: 0, source: "heuristic", kind: $0.kind) }
    }
    starts.sort { ($0.page, $0.offset) < ($1.page, $1.offset) }
    hr("Chosen strategy: \(strategy) -> \(starts.count) chapters")

    var chapters: [Chapter] = []
    var cleaned: [String: (String, String, CleanStats)] = [:]
    for (i, s) in starts.enumerated() {
        let end = i + 1 < starts.count ? (starts[i + 1].page, starts[i + 1].offset) : (pages.count, 0)
        let lines = pages.flatMap(\.lines).filter { ($0.page, $0.start) >= (s.page, s.offset) && ($0.page, $0.start) < end }
        var st = CleanStats()
        let (t, text) = cleanLines(lines, pages: pages, body: body, stats: &st)
        let sentences = splitSentences(text)
        cleaned["\(i)"] = (t, text, st)
        chapters.append(Chapter(title: s.title, kind: s.kind, source: s.source, startPage: s.page, startOffset: s.offset, endPage: end.0, endOffset: end.1, cleanChars: text.count, sentences: sentences.count))
        print(String(format: "  %2d. [%@] %@ p%d:%d -> p%d:%d  clean=%d chars, %d sentences", i, s.kind, "\"\(s.title)\"" as NSString, s.page, s.offset, end.0, end.1, text.count, sentences.count))
    }

    // ---- cleaned preview
    var pick = chapterChoice
    if pick == nil { pick = chapters.firstIndex { matches($0.title, chapterPattern) && $0.cleanChars > 200 } ?? chapters.firstIndex { $0.kind == "chapter" && $0.cleanChars > 200 } }
    if let k = pick, let (t, text, st) = cleaned["\(k)"] {
        hr("Cleaned preview: chapter \(k) \"\(chapters[k].title)\"")
        print("title lines (heading stripped from body): \"\(t)\"")
        print("stats: headers/footers/page-numbers dropped=\(st.headerFooterDropped) footnote lines dropped=\(st.footnoteLinesDropped) superscript runs removed=\(st.supRunsRemoved) unicode-superscripts removed=\(st.unicodeSupRemoved) ligatures fixed=\(st.ligaturesFixed) hyphens joined=\(st.hyphensJoined) kept=\(st.hyphensKept) paragraphs=\(st.paragraphs)")
        let s = splitSentences(text)
        print("sentences (NLTokenizer): \(s.count)")
        print("----- text -----")
        print(text.count > 2500 ? String(text.prefix(2500)) + "\n[… truncated]" : text)
        print("----- first 3 sentences -----")
        for (i, x) in s.prefix(3).enumerated() { print("  [\(i)] \(x)") }
    }

    if wantJSON {
        let rep = Report(file: path, title: title, author: author, pageCount: doc.pageCount, isLocked: doc.isLocked, isEncrypted: doc.isEncrypted,
                         bodyFontSize: body, outline: outline, headerFooterLines: hf.details, heuristicChapters: cc, strategy: strategy, chapters: chapters)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(rep) {
            let jp = "\(outDir)/\(name).json"
            try? data.write(to: URL(fileURLWithPath: jp))
            print("\njson: wrote \(jp)")
        }
    }
}

MainActor.assumeIsolated { for f in files { run(f) } }
