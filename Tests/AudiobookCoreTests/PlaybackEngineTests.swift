import AVFoundation
import Foundation
import Testing
@testable import AudiobookCore

/// Real `AVPlayer` playback from the test process. Set `AUDIOAPP_SKIP_PLAYBACK_TESTS=1` to skip the tests that
/// need audio to actually advance (for a machine without an audio output device).
private let playbackAvailable = ProcessInfo.processInfo.environment["AUDIOAPP_SKIP_PLAYBACK_TESTS"] == nil

@Suite("PlaybackEngine", .serialized)
@MainActor
struct PlaybackEngineTests {
    // MARK: Helpers

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("play-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Sine-wave CAF, 16-bit integer PCM mono.
    private func sineCAF(in folder: URL, seconds: Double, rate: Double = 22050) throws -> URL {
        let url = folder.appendingPathComponent("sine.caf")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
                                   interleaved: false)
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        let p = try #require(buffer.floatChannelData?[0])
        // Quiet, so running the tests is not loud.
        for i in 0..<Int(frames) { p[i] = Float(0.02 * sin(2 * .pi * 440 * Double(i) / rate)) }
        try file.write(from: buffer)
        file.close()
        return url
    }

    /// A chapter-like AAC `.m4a` of about `seconds` long, assembled with `AudioEncoder`.
    private func chapterFile(in folder: URL, seconds: Double) async throws -> URL {
        let caf = try sineCAF(in: folder, seconds: seconds)
        let out = folder.appendingPathComponent("chapter.m4a")
        let meta = ChapterAudioMetadata(title: "One", bookTitle: "Book", author: nil, trackNumber: 1, trackCount: 1,
                                        coverImage: nil)
        _ = try await AudioEncoder().assemble(parts: [AssemblyPart(fileURL: caf, silenceBefore: 0)],
                                              metadata: meta, settings: RenderSettings(), to: out)
        return out
    }

    /// Polls `condition` on the main actor until it holds or `timeout` passes.
    private func wait(timeout: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Seconds of audio played per second, once playback has started. Both clocks are read together, so a busy
    /// machine that is slow to start or to run the test does not change the result.
    private func measuredSpeed(_ engine: PlaybackEngine) async -> Double {
        let start = engine.liveTime
        guard await wait(timeout: 10, { engine.liveTime > start + 0.1 }) else { return 0 }
        let first = (audio: engine.liveTime, clock: Date())
        guard await wait(timeout: 10, { engine.liveTime >= first.audio + 2 }) else { return 0 }
        return (engine.liveTime - first.audio) / Date().timeIntervalSince(first.clock)
    }

    // MARK: Loading

    @Test func loadSeeksExactlyToStartWithoutPlaying() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 6)
        let engine = PlaybackEngine()
        var times: [Double] = []
        engine.onTime = { times.append($0) }

        try await engine.load(fileURL: url, startAt: 3.7)
        #expect(engine.fileURL == url)
        #expect(abs(engine.duration - 6) < 0.1)
        #expect(abs(engine.currentTime - 3.7) < 0.05)
        #expect(engine.isPlaying == false)
        #expect(times.last.map { abs($0 - 3.7) < 0.05 } == true)

        // Start positions are clamped.
        try await engine.load(fileURL: url, startAt: -5)
        #expect(engine.currentTime == 0)
        try await engine.load(fileURL: url, startAt: 100)
        #expect(engine.currentTime == engine.duration)
    }

    @Test func missingFileThrowsFileUnavailable() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let engine = PlaybackEngine()
        var failures = 0
        engine.onFailed = { _ in failures += 1 }
        let missing = dir.appendingPathComponent("missing.m4a")
        await #expect(throws: PlaybackError.fileUnavailable(missing.path)) {
            try await engine.load(fileURL: missing)
        }
        #expect(engine.fileURL == nil)
        #expect(engine.duration == 0)
        #expect(failures == 0)  // load reports by throwing; onFailed is for failures during playback
    }

    @Test func unplayableFileThrowsPlaybackFailed() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let bad = dir.appendingPathComponent("bad.m4a")
        try Data("this is not audio".utf8).write(to: bad)
        let engine = PlaybackEngine()
        await #expect {
            try await engine.load(fileURL: bad)
        } throws: { error in
            if case PlaybackError.playbackFailed = error { return true }
            return false
        }
        #expect(engine.fileURL == nil)
        engine.play()
        #expect(engine.isPlaying == false)
    }

    @Test func failedLoadUnloadsThePreviousFile() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 2)
        let engine = PlaybackEngine()
        try await engine.load(fileURL: url)
        await #expect(throws: PlaybackError.self) {
            try await engine.load(fileURL: dir.appendingPathComponent("gone.m4a"))
        }
        #expect(engine.fileURL == nil)
        #expect(engine.duration == 0)
    }

    @Test func supersededLoadThrowsCancellation() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 2)
        let engine = PlaybackEngine()
        let first = Task { try await engine.load(fileURL: url, startAt: 1) }
        await Task.yield()
        try await engine.load(fileURL: url, startAt: 0.5)
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(abs(engine.currentTime - 0.5) < 0.05)
    }

    @Test func unloadClearsState() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 2)
        let engine = PlaybackEngine()
        try await engine.load(fileURL: url, startAt: 1)
        engine.unload()
        #expect(engine.fileURL == nil)
        #expect(engine.duration == 0)
        #expect(engine.currentTime == 0)
        engine.play()
        #expect(engine.isPlaying == false)
    }

    // MARK: Seek and skip

    @Test func seekIsExactAndClamped() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 6)
        let engine = PlaybackEngine()
        try await engine.load(fileURL: url)
        var times: [Double] = []
        engine.onTime = { times.append($0) }

        await engine.seek(to: 2.25)
        #expect(abs(engine.currentTime - 2.25) < 0.05)
        #expect(times.last.map { abs($0 - 2.25) < 0.05 } == true)
        await engine.seek(to: -1)
        #expect(engine.currentTime == 0)
        await engine.seek(to: 99)
        #expect(engine.currentTime == engine.duration)
    }

    @Test func skipClampsAtZeroAndEndsOncePastTheEnd() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 6)
        let engine = PlaybackEngine()
        var ended = 0
        engine.onEnded = { ended += 1 }
        try await engine.load(fileURL: url, startAt: 2)

        await engine.skip(by: 1.5)
        #expect(abs(engine.currentTime - 3.5) < 0.05)
        await engine.skip(by: -15)
        #expect(engine.currentTime == 0)
        #expect(ended == 0)

        await engine.skip(by: 30)
        #expect(engine.currentTime == engine.duration)
        #expect(ended == 1)
        #expect(engine.isPlaying == false)
        await engine.skip(by: 30)
        #expect(ended == 1)  // already at the end: no second callback

        // Seeking back re-arms the end; play() after the end does nothing until then.
        engine.play()
        #expect(engine.isPlaying == false)
        await engine.seek(to: 1)
        await engine.skip(by: 30)
        #expect(ended == 2)
        try? await Task.sleep(for: .milliseconds(300))  // a late end notification must not fire again
        #expect(ended == 2)
    }

    // MARK: Rate and volume

    @Test func rateAndVolumeAreClamped() async throws {
        let engine = PlaybackEngine()
        engine.rate = 3
        #expect(engine.rate == 2.5)
        engine.rate = 0.5
        #expect(engine.rate == 1)
        engine.rate = .nan
        #expect(engine.rate == 1)
        engine.volume = 2
        #expect(engine.volume == 1)
        engine.volume = -1
        #expect(engine.volume == 0)
    }

    // MARK: Real playback

    @Test(.enabled(if: playbackAvailable, "needs AVPlayer to play audio from the test process"))
    func rateStaysAcrossPauseAndPlay() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 20)
        let engine = PlaybackEngine()
        try await engine.load(fileURL: url)
        engine.rate = 2.5
        engine.play()
        #expect(engine.isPlaying)
        #expect(abs(await measuredSpeed(engine) - 2.5) < 0.4)

        engine.pause()
        #expect(engine.isPlaying == false)
        let paused = engine.currentTime
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(engine.currentTime - paused) < 0.05)

        engine.play()
        #expect(engine.rate == 2.5)
        #expect(abs(await measuredSpeed(engine) - 2.5) < 0.4)

        // A new load keeps the speed.
        try await engine.load(fileURL: url)
        #expect(engine.rate == 2.5)
        engine.play()
        #expect(abs(await measuredSpeed(engine) - 2.5) < 0.4)
        engine.unload()
    }

    @Test(.enabled(if: playbackAvailable, "needs AVPlayer to play audio from the test process"))
    func onTimeFiresAboutFourTimesASecondWhilePlaying() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 10)
        let engine = PlaybackEngine()
        try await engine.load(fileURL: url)
        var times: [Double] = []
        engine.onTime = { times.append($0) }
        engine.play()
        try await Task.sleep(for: .milliseconds(1100))
        engine.pause()
        #expect(times.count >= 3 && times.count <= 8)
        #expect(times == times.sorted())
        engine.unload()
    }

    @Test(.enabled(if: playbackAvailable, "needs AVPlayer to play audio from the test process"))
    func liveTimeMovesBetweenTimeUpdates() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 10)
        let engine = PlaybackEngine()
        #expect(engine.liveTime == 0)
        try await engine.load(fileURL: url, startAt: 2.0001)
        // Exact while paused, so a seek to a word's start shows that word.
        #expect(engine.liveTime == 2.0001)
        engine.play()
        try await Task.sleep(for: .milliseconds(500))
        var values: Set<Double> = []
        for _ in 0..<8 {
            values.insert(engine.liveTime)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(values.count >= 6)
        engine.pause()
        #expect(engine.liveTime == engine.currentTime)
        engine.unload()
    }

    @Test(.enabled(if: playbackAvailable, "needs AVPlayer to play audio from the test process"))
    func liveTimeIsNeverBeforeASeekOrStartPosition() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 10)
        let engine = PlaybackEngine()
        // Word starts between two 1/600 s steps; the last is one bit above a whole microsecond.
        try await engine.load(fileURL: url, startAt: 5.6656)
        engine.play()
        #expect(engine.liveTime >= 5.6656)
        for target in [2.3456789, 5.6656, 7.0000001, 4.000001.nextUp] {
            await engine.seek(to: target)
            #expect(engine.liveTime >= target)
        }
        await engine.seek(to: 0)
        #expect(engine.liveTime < 0.1)
        await engine.seek(to: 99)
        #expect(engine.currentTime == engine.duration)
        #expect(engine.liveTime <= engine.duration)
        engine.unload()
    }

    @Test(.enabled(if: playbackAvailable, "needs AVPlayer to play audio from the test process"))
    func playingToTheEndFiresOnEndedExactlyOnce() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 3)
        let engine = PlaybackEngine()
        var ended = 0
        engine.onEnded = { ended += 1 }
        try await engine.load(fileURL: url, startAt: 2)
        engine.rate = 2
        engine.play()
        #expect(await wait(timeout: 4) { ended > 0 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(ended == 1)
        #expect(engine.isPlaying == false)
        #expect(abs(engine.currentTime - engine.duration) < 0.05)

        // A replaced item's late end is ignored: reload and end again counts once more.
        try await engine.load(fileURL: url, startAt: 2.5)
        engine.play()
        #expect(await wait(timeout: 4) { ended > 1 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(ended == 2)
    }

    @Test(.enabled(if: playbackAvailable, "needs AVPlayer to play audio from the test process"))
    func fileReplacedOnDiskKeepsPlayingTheOldAudio() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await chapterFile(in: dir, seconds: 6)
        let engine = PlaybackEngine()
        var failures = 0
        engine.onFailed = { _ in failures += 1 }
        try await engine.load(fileURL: url)
        engine.rate = 2
        engine.play()
        #expect(await wait(timeout: 2) { engine.currentTime > 0.5 })

        // Re-render: a shorter file replaces the destination atomically, as AudioEncoder does.
        let other = try makeFolder(); defer { try? FileManager.default.removeItem(at: other) }
        let replacement = try await chapterFile(in: other, seconds: 1)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: replacement)

        #expect(await wait(timeout: 3) { engine.currentTime > 2 })  // past the new file's length
        #expect(failures == 0)
        #expect(abs(engine.duration - 6) < 0.1)
        engine.unload()
    }
}
