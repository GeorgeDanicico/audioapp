import Testing
import Foundation
@testable import AudiobookCore

@Suite struct CodeFilterTests {
    private let layout = BookLayout(bodyFontSize: 11)

    /// Lines of one size on one page. Body text is 11 pt.
    private func lines(_ texts: [String], size: Double = 9, font: String? = nil, page: Int = 0) -> [LineRecord] {
        texts.enumerated().map { i, text in
            LineRecord(pageIndex: page, lineIndex: i, rangeLocation: 0, rangeLength: text.utf16.count,
                       rawText: text, text: text, fontSize: size, isBold: false, fontName: font)
        }
    }

    private func run(_ lines: [LineRecord]) -> LineFilterResult { CodeFilter().filter(lines: lines, layout: layout) }

    /// The texts removed as code, from small lines.
    private func code(_ texts: [String]) -> [String] {
        run(lines(texts)).removed.filter { $0.reason == .code }.map(\.text)
    }

    private let listing = ["#include <stdio.h>", "int main(void)", "{", "int c;", "while ((c = getchar()) != EOF)",
                           "putchar(c);", "return 0;", "}"]

    @Test func listingAcrossAPageBreakIsRemoved() {
        let before = lines(["The program copies its input:"], size: 11)
        let after = lines(["It stops at the end of the file."], size: 11, page: 1)
        let r = run(before + lines(Array(listing[..<5])) + lines(Array(listing[5...]), page: 1) + after)
        #expect(r.lines == before + after)
        #expect(r.removed.map(\.text) == listing)
        #expect(r.removed.allSatisfy { $0.reason == .code })
        #expect(r.removed[5].position == TextPosition(pageIndex: 1, lineIndex: 0))
    }

    @Test func monospaceFontAtBodySizeIsACandidate() {
        for font in ["Courier-Bold", "DejaVuSansMono", "Consolas", "ABCDEF+Menlo-Regular"] {
            #expect(run(lines(listing, size: 11, font: font)).lines.isEmpty, "\(font)")
        }
        // Body size in a text font: not a listing, but the lone brackets are symbols.
        let r = run(lines(listing, size: 11, font: "Helvetica"))
        #expect(r.removed.map(\.text) == ["{", "}"] && r.removed.allSatisfy { $0.reason == .symbols })
    }

    @Test func commentsGoWithTheirListing() {
        let texts = ["/* Copies the input to the output and", "returns the number of characters that it read. */",
                     "// Not thread safe.", "long copy(void) {", "}"]
        #expect(code(texts) == texts)
    }

    @Test func proseIsKept() {
        let quote = ["It was the best of times, it was the worst", "of times; it was the age of wisdom;",
                     "it was the epoch of belief."]
        let poem = ["The rose is red;", "The sky is grey;", "So fair;", "The night (they say) is long;", "The end"]
        let table = ["Name Size Color", "Apple 12 red", "Pear 9 green", "{ } 2 none"]
        let names = ["We call calculatePay() and then save() to", "store the result; reportHours() is separate."]
        let citations = ["28 U.S.C. § 1331;", "42 U.S.C. § 1983(b);", "and Rule 12"]
        let people = ["J.P. Morgan;", "E.M. Forster;", "Jane Austen"]
        let times = ["6 a.m. coffee;", "9 a.m. lecture;", "noon lunch"]
        let sites = ["www.example.com;", "www.example.org;"]
        let source = ["12. Smith, Annual Report (2019), https://example.org/report;", "Jones, https://example.org/b."]
        let sources = ["Figures for the period are taken from", "World Bank, https://data.example.org/a;",
                       "OECD, https://stats.example.org/b?x_1=2;", "and the office of each country."]
        let mail = ["Editor, jane_doe@example.org;", "Sales, http://example.org/;"]
        let legal = ["the author(s) named above and their heirs;", "the publisher(s) of the work;", "THE BRANCH(ES);"]
        for texts in [quote, poem, table, names, citations, people, times, sites, source, sources, mail, legal] {
            #expect(run(lines(texts)).removed.isEmpty, "\(texts)")
            #expect(run(lines(texts, font: "Courier")).removed.isEmpty, "\(texts)")
            #expect(run(lines(texts, size: 11)).removed.isEmpty, "\(texts)")
        }
    }

    @Test func proseBesideAListingIsKept() {
        // An appendix set in small type throughout.
        let above = ["The function below calls save() once and", "then stops, as here:"]
        let below = ["The caller must check the result of the", "call."]
        let r = run(lines(above + listing + below))
        #expect(r.lines.map(\.text) == above + below)
        // Sentences that quote code, cut at a line end.
        for line in ["If n = 0 the loop stops at once and", "The call getline(s) returns the length of the",
                     "The call getline(s, lim) returns the length of the", "The braces { and } enclose the body of the",
                     "it was the age of wisdom;", "the author(s) named above and their heirs;",
                     "12. Smith, Annual Report (2019), https://example.org/report;", "first we call open() and then save();"] {
            #expect(run(lines([line] + listing + [line])).lines.map(\.text) == [line, line], "\(line)")
        }
    }

    @Test func shortLinesBesideAListingAreKept() {
        for texts in [["Copying Files"], ["1. Open the file", "2. Read a line", "3. Close it"],
                      ["Name Size", "int 4"], ["He never", "came home"]] {
            #expect(run(lines(texts + listing + texts)).lines.map(\.text) == texts + texts, "\(texts)")
        }
    }

    @Test func signaturesAndStringsAreNotProse() {
        for line in ["public static void main(String[] args) throws Exception", "int max(int a, int b, int c, int d)",
                     "String s = \"the quick brown fox jumps\";", "open(\"https://example.org/a\");", "int c; /* the current character of the input */"] {
            #expect(code([line] + listing + [line]) == [line] + listing + [line], "\(line)")
        }
    }

    @Test func captionBesideAListingIsKept() {
        let r = run(lines(["Listing 1.2 Copying input", "to output"] + listing + ["Figure 3", "TABLE A-1: Sizes"] + listing))
        #expect(r.lines.map(\.text) == ["Listing 1.2 Copying input", "to output", "Figure 3", "TABLE A-1: Sizes"])
        // A caption ends a run: the single code lines around it are not listings.
        #expect(run(lines(["x = 1;", "Listing 2 Setting y", "y = 2;"])).removed.isEmpty)
    }

    @Test func halfOfTheLinesMustLookLikeCode() {
        #expect(code(["f(x) {", "g(x)"]) == ["f(x) {", "g(x)"])
        #expect(code(["f(x) {", "g(x)", "h(x)"]).isEmpty)
        #expect(code(["f(x);"]).isEmpty)
    }

    @Test func codeImageLinkIsAlwaysRemoved() {
        let link = "Click here to view code image"
        let r = run(lines([link], size: 11) + lines(["Click here to view code images"], size: 11))
        #expect(r.removed.map(\.text) == [link] && r.removed.first?.reason == .code)
        #expect(code([link] + listing) == [link] + listing)
    }

    @Test func symbolOnlyLines() {
        let r = run(lines(["}", "***", "* * *", "”", "…", "—", "a }", "7", ");"], size: 11))
        #expect(r.removed.map(\.text) == ["}", "***", "* * *"])
        #expect(r.removed.allSatisfy { $0.reason == .symbols })
        #expect(r.lines.map(\.text) == ["”", "…", "—", "a }", "7", ");"])
    }

    @Test func noLines() {
        #expect(run([]).lines.isEmpty && run([]).removed.isEmpty)
    }
}
