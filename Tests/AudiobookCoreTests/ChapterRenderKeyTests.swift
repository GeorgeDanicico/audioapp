import Testing
import Foundation
@testable import AudiobookCore

@Suite("ChapterRenderKey")
struct ChapterRenderKeyTests {
    private func key(engineVersion: Int) -> ChapterRenderKey {
        let start = TextPosition(pageIndex: 0, lineIndex: 0), end = TextPosition(pageIndex: 3, lineIndex: 9)
        return ChapterRenderKey(settings: RenderSettings(voiceIdentifier: "kokoro.af_heart"),
                                range: ChapterRange(chapterID: UUID(), start: start, end: end, headingLines: 1),
                                title: "One", trackNumber: 1, trackCount: 2, cleanerVersion: 3,
                                voice: "kokoro.af_heart", shaperVersion: 2, engineVersion: engineVersion)
    }

    @Test func keySavedBeforeEngineVersionDecodesToZero() throws {
        let saved = key(engineVersion: 0)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
        json.removeValue(forKey: "engineVersion")
        let old = try JSONDecoder().decode(ChapterRenderKey.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old == saved)
        #expect(old != key(engineVersion: KokoroEngine.version))
    }
}
