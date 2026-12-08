import Testing
import Foundation
@testable import AudiobookCore

@Test func fixturesAreBundled() {
    for f in [Fixture.withOutline, .noOutline, .metadata] {
        #expect(FileManager.default.fileExists(atPath: f.url.path))
    }
}
