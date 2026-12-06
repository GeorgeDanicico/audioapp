import Foundation
import Testing
@testable import AudiobookCore

@Suite("SleepTimer")
struct SleepTimerTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test("Off never stops")
    func off() {
        let timer = SleepTimer()
        #expect(timer.setting == .off)
        #expect(!timer.shouldStop(now: t0.addingTimeInterval(1_000_000)))
        #expect(timer.remaining(now: t0) == nil)
        #expect(!timer.shouldStopAtChapterEnd)
    }

    @Test("Minutes stop at the deadline")
    func minutes() {
        var timer = SleepTimer()
        timer.start(.minutes(15), now: t0)
        #expect(timer.remaining(now: t0) == 900)
        #expect(timer.remaining(now: t0.addingTimeInterval(600)) == 300)
        #expect(!timer.shouldStop(now: t0.addingTimeInterval(899.9)))
        #expect(timer.shouldStop(now: t0.addingTimeInterval(900)))
        #expect(timer.shouldStop(now: t0.addingTimeInterval(5000)))
        #expect(timer.remaining(now: t0.addingTimeInterval(5000)) == 0)
        #expect(!timer.shouldStopAtChapterEnd)
    }

    @Test("End of chapter sets the flag and never stops by time")
    func endOfChapter() {
        var timer = SleepTimer()
        timer.start(.endOfChapter, now: t0)
        #expect(timer.shouldStopAtChapterEnd)
        #expect(!timer.shouldStop(now: t0.addingTimeInterval(1_000_000)))
        #expect(timer.remaining(now: t0) == nil)
    }

    @Test("Changing the setting restarts it")
    func restart() {
        var timer = SleepTimer()
        timer.start(.minutes(15), now: t0)
        timer.start(.minutes(15), now: t0.addingTimeInterval(600))
        #expect(timer.remaining(now: t0.addingTimeInterval(600)) == 900)
        #expect(!timer.shouldStop(now: t0.addingTimeInterval(900)))
        timer.start(.minutes(30), now: t0.addingTimeInterval(700))
        #expect(timer.remaining(now: t0.addingTimeInterval(700)) == 1800)
        timer.start(.endOfChapter, now: t0.addingTimeInterval(800))
        #expect(timer.remaining(now: t0.addingTimeInterval(800)) == nil)
        #expect(timer.shouldStopAtChapterEnd)
    }

    @Test("Cancel turns it off")
    func cancel() {
        var timer = SleepTimer()
        timer.start(.minutes(15), now: t0)
        timer.cancel()
        #expect(timer.setting == .off)
        #expect(!timer.shouldStop(now: t0.addingTimeInterval(5000)))
        timer.start(.endOfChapter)
        timer.cancel()
        #expect(!timer.shouldStopAtChapterEnd)
    }
}
