import Foundation
import CoreGraphics

// Shared types for Milestone 1.1 (PDF ingest). Every ingest component reads or
// produces these; change them only in coordination with all of them.

/// One visual line of text on a PDF page, with the facts later steps need.
/// Nothing is filtered at this stage: headers, footers and page numbers are
/// kept and only removed by text cleanup (Milestone 1.3).
public struct LineRecord: Codable, Sendable, Hashable {
    /// Zero-based page index in the document.
    public var pageIndex: Int
    /// Zero-based index of this line within its page, in reading order (top to bottom).
    public var lineIndex: Int
    /// UTF-16 offset of the line in the page's text (`PDFPage.attributedString.string`).
    public var rangeLocation: Int
    /// UTF-16 length of the line in the page's text. For a line joined from several pieces
    /// (a drop cap, a heading split in fragments) the range covers all of them.
    public var rangeLength: Int
    /// The line exactly as PDFKit gave it.
    public var rawText: String
    /// The line with footnote markers removed and surrounding whitespace trimmed.
    /// Ligatures, odd spaces and hyphens are left as they are.
    public var text: String
    /// Font size (points) covering most of the line's non-space characters.
    public var fontSize: Double
    /// True when most of the line's non-space characters are bold.
    public var isBold: Bool
    /// Name of the dominant font, if known.
    public var fontName: String?
    /// Line rectangle in points, origin at the TOP-LEFT of the page (y grows downward).
    /// Nil when PDFKit could not give a position.
    public var bounds: CGRect?
    /// Footnote markers removed from `rawText` (for example ["1"] for "Epictetus1").
    public var removedFootnoteMarkers: [String]

    public init(pageIndex: Int, lineIndex: Int, rangeLocation: Int, rangeLength: Int,
                rawText: String, text: String, fontSize: Double, isBold: Bool,
                fontName: String? = nil, bounds: CGRect? = nil,
                removedFootnoteMarkers: [String] = []) {
        self.pageIndex = pageIndex; self.lineIndex = lineIndex
        self.rangeLocation = rangeLocation; self.rangeLength = rangeLength
        self.rawText = rawText; self.text = text
        self.fontSize = fontSize; self.isBold = isBold; self.fontName = fontName
        self.bounds = bounds; self.removedFootnoteMarkers = removedFootnoteMarkers
    }
}

/// The text of one page and its lines.
public struct PageText: Codable, Sendable, Hashable {
    public var pageIndex: Int
    /// Page size in points (crop box).
    public var width: Double
    public var height: Double
    /// The page's full text as PDFKit gave it; `LineRecord` ranges point into it.
    public var text: String
    public var lines: [LineRecord]

    public init(pageIndex: Int, width: Double, height: Double, text: String, lines: [LineRecord]) {
        self.pageIndex = pageIndex; self.width = width; self.height = height
        self.text = text; self.lines = lines
    }
}

/// Result of line extraction for a whole book.
public struct ExtractedDocument: Codable, Sendable, Hashable {
    public var pages: [PageText]
    /// The book's body text size: the most common font size, weighted by character count.
    /// Later rules are relative to it ("larger than body x 1.2").
    public var bodyFontSize: Double
    /// The PDF's bookmarks, flattened in document order. Nil when the PDF has none (or the document was
    /// saved before outlines were kept: old `document.json` files decode with nil).
    public var outline: [OutlineEntry]?
    /// `LineExtractor.version` that made this document. Nil in files saved before it existed.
    public var extractorVersion: Int?

    public init(pages: [PageText], bodyFontSize: Double, outline: [OutlineEntry]? = nil, extractorVersion: Int? = nil) {
        self.pages = pages; self.bodyFontSize = bodyFontSize; self.outline = outline
        self.extractorVersion = extractorVersion
    }
}

/// One bookmark of the PDF outline.
public struct OutlineEntry: Codable, Sendable, Hashable {
    /// The bookmark label as stored in the PDF.
    public var title: String
    /// Nesting depth: 0 for top-level bookmarks.
    public var level: Int
    /// Zero-based destination page; nil when the bookmark has no page destination (a web link, say).
    public var pageIndex: Int?
    /// Destination y in points from the TOP of the page (as `LineRecord.bounds`); nil when unspecified.
    public var top: Double?

    public init(title: String, level: Int, pageIndex: Int?, top: Double? = nil) {
        self.title = title; self.level = level; self.pageIndex = pageIndex; self.top = top
    }
}

/// Where a metadata value came from.
public enum MetadataSource: String, Codable, Sendable {
    /// The PDF's Info dictionary (Title / Author fields).
    case pdfInfo
    /// Text on the first pages (largest-font line, "by ..." line).
    case titlePage
    /// The tidied file name.
    case fileName
    /// Open Library lookup.
    case onlineLookup
    /// Nothing usable was found.
    case none
}

/// Title and author of a book, with where each came from.
public struct BookMetadata: Codable, Sendable, Hashable {
    public var title: String
    public var titleSource: MetadataSource
    /// Nil when unknown; the UI shows "Unknown author".
    public var author: String?
    public var authorSource: MetadataSource
    /// ISBN-13 (digits only) found in the book's text, if any.
    public var isbn: String?

    public init(title: String, titleSource: MetadataSource,
                author: String? = nil, authorSource: MetadataSource = .none,
                isbn: String? = nil) {
        self.title = title; self.titleSource = titleSource
        self.author = author; self.authorSource = authorSource; self.isbn = isbn
    }
}

/// Why a PDF cannot be imported.
public enum IngestError: Error, Sendable, Equatable {
    /// The file is missing, not a PDF, or PDFKit cannot open it.
    case unreadable
    /// The PDF needs a password to open (a user password, not just a permissions password).
    case needsPassword
    /// The PDF has (almost) no text: most likely a scanned book, which needs OCR (not supported yet).
    case scanned
    /// The same file (same SHA-256) is already in the library.
    case duplicate(existingBookID: UUID)
}
