import Testing
import Foundation
import CoreGraphics
@testable import AudiobookCore

/// Cases found in real books (Courage Is Calling): small-caps headings split into pieces,
/// and drop caps at chapter starts.
@Suite struct LineFragmentTests {
    func line(_ text: String, raw: String? = nil, size: Double, bold: Bool = false,
              x: Double, y: Double, w: Double, h: Double, loc: Int) -> LineRecord {
        let r = raw ?? text
        return LineRecord(pageIndex: 0, lineIndex: 0, rangeLocation: loc, rangeLength: r.utf16.count,
                          rawText: r, text: text, fontSize: size, isBold: bold,
                          bounds: CGRect(x: x, y: y, width: w, height: h))
    }

    @Test func smallCapsHeadingPiecesAreJoined() {
        let lines = [line("P", size: 15, bold: true, x: 268, y: 313, w: 7, h: 15, loc: 0),
                     line("art I: FEAR", size: 15, bold: true, x: 275, y: 313, w: 70, h: 15, loc: 2),
                     line("The Call We Fear . . .", size: 11.2, x: 76, y: 343, w: 120, h: 12, loc: 14)]
        let out = LineExtractor.mergeRowFragments(lines)
        #expect(out.map(\.text) == ["Part I: FEAR", "The Call We Fear . . ."])
        #expect(out[0].bounds == CGRect(x: 268, y: 313, width: 77, height: 15))
        #expect(out[0].rangeLocation == 0 && out[0].rangeLength == 13)
    }

    @Test func spacedPiecesGetASpace() {
        let lines = [line("Chapter", size: 20, x: 100, y: 100, w: 70, h: 20, loc: 0),
                     line("One", size: 20, x: 176, y: 100, w: 35, h: 20, loc: 8)]
        #expect(LineExtractor.mergeRowFragments(lines).map(\.text) == ["Chapter One"])
    }

    @Test func distantOrDifferentSizePiecesStayApart() {
        let far = [line("Left", size: 12, x: 72, y: 100, w: 30, h: 12, loc: 0),
                   line("Right", size: 12, x: 400, y: 100, w: 30, h: 12, loc: 5)]
        #expect(LineExtractor.mergeRowFragments(far).count == 2)
        let sizes = [line("BIG", size: 30, x: 72, y: 100, w: 60, h: 30, loc: 0),
                     line("small", size: 12, x: 134, y: 110, w: 30, h: 12, loc: 4)]
        #expect(LineExtractor.mergeRowFragments(sizes).count == 2)
    }

    @Test func dropCapJoinsItsLine() {
        let lines = [line("W", size: 48, bold: true, x: 98, y: 391, w: 45, h: 40, loc: 0),
                     line("hat forces prevent courage?", size: 15, x: 148, y: 402, w: 300, h: 15, loc: 2),
                     line("prized so rare?", size: 15, x: 148, y: 422, w: 300, h: 15, loc: 30)]
        let out = LineExtractor.mergeDropCaps(lines)
        #expect(out.map(\.text) == ["What forces prevent courage?", "prized so rare?"])
        #expect(out[0].fontSize == 15 && !out[0].isBold)
        #expect(out[0].bounds == lines[1].bounds)
    }

    @Test func dropCapWordKeepsItsSpace() {
        let lines = [line("I", size: 48, x: 76, y: 226, w: 20, h: 40, loc: 0),
                     line("went to the sea.", raw: " went to the sea.", size: 15, x: 100, y: 237, w: 200, h: 15, loc: 2)]
        #expect(LineExtractor.mergeDropCaps(lines).map(\.text) == ["I went to the sea."])
    }

    @Test func bigSingleLetterHeadingIsNotADropCap() {
        // A section letter "A" above a capitalised line: not joined.
        let lines = [line("A", size: 40, x: 280, y: 100, w: 30, h: 40, loc: 0),
                     line("Aardvark, the", size: 12, x: 72, y: 160, w: 100, h: 12, loc: 2)]
        #expect(LineExtractor.mergeDropCaps(lines).count == 2)
    }
}
