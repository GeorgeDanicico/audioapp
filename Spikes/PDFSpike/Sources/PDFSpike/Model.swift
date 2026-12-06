import Foundation
import CoreGraphics

struct LineInfo: Codable {
    var page: Int
    var idx: Int            // line index within page
    var start: Int          // character offset of line in page text (attributedString.string)
    var length: Int
    var raw: String
    var text: String        // trimmed, superscript digit runs removed
    var size: Double
    var bold: Bool
    var hasBounds: Bool
    var minX: Double, minY: Double, maxX: Double, maxY: Double
    var supRemoved: Int
    // annotations
    var zone: String? = nil           // "top" / "bottom"
    var isHeaderFooter = false
    var isPageNumber = false
    var isFootnote = false
    var midY: Double { (minY + maxY) / 2 }
}

struct PageData {
    var index: Int
    var width: Double
    var height: Double
    var string: String
    var lines: [LineInfo]
}

struct RepeatedLine: Codable {
    var text: String
    var zone: String
    var pages: Int
    var percent: Double
    var rule: String
}

struct HFInfo {
    var repeated: Set<String> = []
    var details: [RepeatedLine] = []
}

struct OutlineEntry: Codable {
    var label: String
    var depth: Int
    var hasChildren: Bool
    var pageIndex: Int?
    var destX: Double?
    var destY: Double?
    var destUnspecified: Bool
    var offsetByLines: Int?      // method A: nearest line at/below the destination (using line bounds)
    var offsetByCharIndex: Int?  // method B: page.characterIndex(at:) probe, snapped to line start
    var methodsAgree: Bool?
    var preview: String?
    var labelMatchesText: Bool?
}

struct Candidate: Codable {
    var page: Int
    var lineIdx: Int
    var offset: Int
    var text: String
    var size: Double
    var bold: Bool
    var reasons: [String]
    var score: Double
}

struct ChapterCand: Codable {
    var title: String
    var page: Int
    var offset: Int
    var score: Double
    var reasons: [String]
    var kind: String
}

struct Chapter: Codable {
    var title: String
    var kind: String
    var source: String
    var startPage: Int
    var startOffset: Int
    var endPage: Int
    var endOffset: Int
    var cleanChars: Int
    var sentences: Int
}

struct Report: Codable {
    var file: String
    var title: String?
    var author: String?
    var pageCount: Int
    var isLocked: Bool
    var isEncrypted: Bool
    var bodyFontSize: Double
    var outline: [OutlineEntry]
    var headerFooterLines: [RepeatedLine]
    var heuristicChapters: [ChapterCand]
    var strategy: String
    var chapters: [Chapter]
}
