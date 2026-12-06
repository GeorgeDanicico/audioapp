import Testing
@testable import AudiobookCore

struct ISBNFinderTests {
    let finder = ISBNFinder()

    private func page(_ i: Int, _ text: String) -> PageText {
        PageText(pageIndex: i, width: 600, height: 800, text: text, lines: [])
    }

    @Test func validISBN13() {
        #expect(ISBNFinder.isValidISBN13("9780857197689"))
        #expect(!ISBNFinder.isValidISBN13("9780857197688"))
        #expect(!ISBNFinder.isValidISBN13("1234567890123"))
    }

    @Test func validISBN10WithX() {
        #expect(ISBNFinder.isValidISBN10("0857197681"))
        #expect(ISBNFinder.isValidISBN10("080442957X"))
        #expect(!ISBNFinder.isValidISBN10("0857197682"))
    }

    @Test func tenToThirteenConversion() {
        #expect(ISBNFinder.isbn10To13("0857197681") == "9780857197689")
        #expect(ISBNFinder.isbn10To13("080442957X") == "9780804429573")
    }

    @Test func hyphenatedLabelled() {
        #expect(finder.findISBNs(inText: "ISBN 978-0-85719-768-9") == ["9780857197689"])
        #expect(finder.findISBNs(inText: "ISBN-13: 978 0 85719 768 9") == ["9780857197689"])
        #expect(finder.findISBNs(inText: "ISBN-10: 0-85719-768-1") == ["9780857197689"])
        #expect(finder.findISBNs(inText: "eISBN 978-0-85719-768-9.") == ["9780857197689"])
    }

    @Test func invalidChecksumRejected() {
        #expect(finder.findISBNs(inText: "ISBN 978-0-85719-768-8").isEmpty)
        #expect(finder.findISBNs(inText: "Call us on 555-123-4567 or 0800 123 456").isEmpty)
    }

    @Test func isbn10WithXFound() {
        #expect(finder.findISBNs(inText: "ISBN 0-8044-2957-X") == ["9780804429573"])
    }

    @Test func severalWithNoiseAndDedupe() {
        let text = """
        First published 2015 by Harriman House. 2015 978-0-85719-768-9
        Hardcover ISBN: 978-0-85719-768-9
        ISBN 978-1-4028-9462-6 (ebook)
        Printed in 1234567890123 copies.
        """
        #expect(finder.findISBNs(inText: text) == ["9780857197689", "9781402894626"])
    }

    @Test func labelledFirst() {
        let text = "Barcode 9781402894626\nISBN 978-0-85719-768-9"
        #expect(finder.findISBNs(inText: text) == ["9780857197689", "9781402894626"])
    }

    @Test func onlyFirst15AndLast5Pages() {
        var pages = (0..<40).map { page($0, "text") }
        pages[2] = page(2, "ISBN 978-0-85719-768-9")
        pages[20] = page(20, "ISBN 978-1-4028-9462-6")
        pages[37] = page(37, "ISBN 9780804429573")
        #expect(finder.findISBNs(in: pages) == ["9780857197689", "9780804429573"])
    }

    @Test func shortBookScansAllPagesOnce() {
        let pages = [page(0, "ISBN 978-0-85719-768-9"), page(1, "x")]
        #expect(finder.findISBNs(in: pages) == ["9780857197689"])
    }

    @Test func unlabelledISBN10IsIgnored() {
        // Passes the ISBN-10 checksum, but without an "ISBN" label it could be any 10-digit number.
        #expect(finder.findISBNs(inText: "Call 0-85719-768-1 for orders") == [])
        #expect(finder.findISBNs(inText: "ISBN 0-85719-768-1") == ["9780857197689"])
        // Unlabelled ISBN-13s are still accepted (the 978/979 prefix plus checksum is specific enough).
        #expect(finder.findISBNs(inText: "978-0-85719-768-9") == ["9780857197689"])
    }
}
