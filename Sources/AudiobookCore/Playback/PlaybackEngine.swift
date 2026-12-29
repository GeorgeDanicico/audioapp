import AVFoundation
import Foundation
import Synchronization

/// Errors from `PlaybackEngine`.
public enum PlaybackError: Error, LocalizedError, Sendable, Hashable {
    /// The chapter file does not exist or cannot be opened.
    case fileUnavailable(String)
    /// AVFoundation could not play the file.
    case playbackFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileUnavailable(let m): "The chapter file cannot be opened: \(m)"
        case .playbackFailed(let m): "Playback failed: \(m)"
        }
    }
}

/// Plays one chapter file at a time with one `AVPlayer`: load, seek, skip, speed with pitch correction, and
/// callbacks for time, end and failure. Knows nothing about books or chapters; `PlayerModel` decides what to play.
///
/// A chapter file can be replaced on disk by a re-render while it is loaded; the loaded item keeps playing the
/// old audio. Reloading at the right position is the caller's job.
///
/// Speed is applied with `player.rate` and `player.defaultRate` (so it sticks across pause and play), and every
/// item uses the `.timeDomain` pitch algorithm, which keeps speech at its natural pitch up to 2.5×.
///
/// Callbacks only ever describe the currently loaded item: a late end or failure notification from an item that
/// was replaced or unloaded is ignored.
@MainActor
public final class PlaybackEngine {
    /// Playback speed, clamped to `PlaybackSpeed.range`; applied at once when playing and kept across pause,
    /// play and `load`.
    public var rate: Double = PlaybackSpeed.default {
        didSet {
            let clamped = PlaybackSpeed.clamp(rate.isFinite ? rate : PlaybackSpeed.default)
            if clamped != rate { rate = clamped }
            player.defaultRate = Float(clamped)
            if isPlaying { player.rate = Float(clamped) }
        }
    }
    /// Output volume 0...1 (used for the sleep timer fade).
    public var volume: Float = 1 {
        didSet {
            let clamped = min(max(volume.isFinite ? volume : 1, 0), 1)
            if clamped != volume { volume = clamped }
            player.volume = clamped
        }
    }
    /// True between `play()` and `pause()`, `unload()`, the end of the file or a failure.
    public private(set) var isPlaying = false
    /// Seconds into the loaded file.
    public private(set) var currentTime: Double = 0
    /// `currentTime`, but read from the player at this moment while playing.
    public var liveTime: Double {
        isPlaying ? clampToDuration(player.currentTime().seconds) : currentTime
    }
    /// Duration of the loaded file in seconds; 0 when nothing is loaded.
    public private(set) var duration: Double = 0
    /// The loaded file, if any.
    public private(set) var fileURL: URL?

    /// Called on the main actor about four times a second while playing, and after every seek, with `currentTime`.
    public var onTime: ((Double) -> Void)?
    /// Called once when the loaded file plays to its end (also when a skip passes the end).
    public var onEnded: (() -> Void)?
    /// Called when the loaded item fails during playback.
    public var onFailed: ((any Error) -> Void)?

    /// Pitch correction used for every item. `.timeDomain` is Apple's choice for speech and the cheaper one.
    /// Measured offline at 2.5× on a 220 Hz tone, both it and `.spectral` keep the pitch; `.spectral` is a little
    /// cleaner (98.4% vs 99.9% of the energy at the tone) but adds about 0.15 s of latency. Switch here if speech
    /// sounds metallic near 2.5×.
    static let pitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain
    /// How often `onTime` fires while playing.
    static let timeInterval = CMTime(value: 1, timescale: 4)

    private let player: AVPlayer
    /// The loaded (or loading) item; nil when nothing is loaded.
    private var item: AVPlayerItem?
    /// Bumped whenever the item is replaced or unloaded; callbacks carry the generation they were made for.
    private var generation = 0
    /// True once `load` finished for the current item; failures before that are thrown by `load` instead.
    private var isReady = false
    /// True once `onEnded` fired for the current item; reset by a seek back before the end.
    private var hasEnded = false
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var notificationObservers: [any NSObjectProtocol] = []
    /// Resumes a `load` still waiting for `.readyToPlay` when its item is replaced.
    private var readyWaiter: ReadyWaiter?

    /// Creates an engine with nothing loaded.
    public init() {
        player = AVPlayer()
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
        player.defaultRate = Float(PlaybackSpeed.default)
    }

    isolated deinit {
        tearDownItem()
    }

    /// Replaces the loaded file, waits until it is ready, and seeks exactly to `seconds` (clamped) without playing.
    /// Throws `PlaybackError` when the file is missing or cannot be played. Keeps the playing state off: call
    /// `play()` after.
    ///
    /// If another `load` or `unload` replaces the item while this call is still waiting, this call throws
    /// `CancellationError` and changes nothing further.
    public func load(fileURL: URL, startAt seconds: Double = 0) async throws {
        tearDownItem()
        let gen = generation

        guard fileURL.isFileURL, FileManager.default.isReadableFile(atPath: fileURL.path) else {
            throw PlaybackError.fileUnavailable(fileURL.path)
        }

        let asset = AVURLAsset(url: fileURL)
        let playable: Bool
        let assetDuration: CMTime
        do {
            (playable, assetDuration) = try await asset.load(.isPlayable, .duration)
        } catch {
            guard gen == generation else { throw CancellationError() }
            throw PlaybackError.playbackFailed("\(fileURL.lastPathComponent): \(error.localizedDescription)")
        }
        guard gen == generation else { throw CancellationError() }
        guard playable, assetDuration.isNumeric, assetDuration.seconds > 0 else {
            throw PlaybackError.playbackFailed("\(fileURL.lastPathComponent) has no playable audio")
        }

        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = Self.pitchAlgorithm
        self.item = item
        observe(item, generation: gen)
        player.replaceCurrentItem(with: item)

        let status = await waitUntilReady(item)
        guard gen == generation else { throw CancellationError() }
        guard status == .readyToPlay else {
            let message = item.error?.localizedDescription ?? "the item could not be prepared"
            tearDownItem()
            throw PlaybackError.playbackFailed("\(fileURL.lastPathComponent): \(message)")
        }

        let itemDuration = item.duration
        duration = itemDuration.isNumeric && itemDuration.seconds > 0 ? itemDuration.seconds : assetDuration.seconds
        let target = clampToDuration(seconds)
        _ = await seekPlayer(to: target)
        guard gen == generation else { throw CancellationError() }

        self.fileURL = fileURL
        currentTime = target
        isReady = true
        addTimeObserver(generation: gen)
        onTime?(currentTime)
    }

    /// Starts or resumes at `rate`. Does nothing when no file is loaded or the loaded file has ended (seek first).
    public func play() {
        guard isReady, !hasEnded else { return }
        player.defaultRate = Float(rate)
        player.rate = Float(rate)
        isPlaying = true
    }

    /// Pauses, keeping the position.
    public func pause() {
        player.pause()
        isPlaying = false
        if isReady { currentTime = clampToDuration(player.currentTime().seconds) }
    }

    /// Seeks exactly to `seconds`, clamped to `0...duration`.
    public func seek(to seconds: Double) async {
        guard isReady else { return }
        let gen = generation
        let target = clampToDuration(seconds)
        if target < duration { hasEnded = false }
        let finished = await seekPlayer(to: target)
        guard gen == generation, finished else { return }
        currentTime = target
        onTime?(currentTime)
    }

    /// Seeks by `delta` seconds (negative = back), clamped at 0; passing the end calls `onEnded` once.
    public func skip(by delta: Double) async {
        guard isReady, delta.isFinite else { return }
        let now = clampToDuration(player.currentTime().seconds)
        let target = now + delta
        guard target >= duration else {
            await seek(to: target)
            return
        }
        let gen = generation
        player.pause()
        isPlaying = false
        let finished = await seekPlayer(to: duration)
        guard gen == generation else { return }
        if finished {
            currentTime = duration
            onTime?(currentTime)
        }
        finishItem(generation: gen)
    }

    /// Stops and unloads the file.
    public func unload() {
        tearDownItem()
    }

    // MARK: Private

    /// Stops playback and forgets the current item, its observers and its state. Bumps the generation, so late
    /// callbacks for the old item are ignored and a `load` waiting on it ends.
    private func tearDownItem() {
        generation &+= 1
        readyWaiter?.finish(.unknown)
        readyWaiter = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        for token in notificationObservers { NotificationCenter.default.removeObserver(token) }
        notificationObservers = []
        player.pause()
        if player.currentItem != nil { player.replaceCurrentItem(with: nil) }
        item = nil
        isReady = false
        hasEnded = false
        isPlaying = false
        currentTime = 0
        duration = 0
        fileURL = nil
    }

    private func clampToDuration(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        return min(max(seconds, 0), duration)
    }

    /// Exact seek (zero tolerance); returns false when it was interrupted by another seek or a replaced item.
    private func seekPlayer(to seconds: Double) async -> Bool {
        // Rounded up to a microsecond: `liveTime` below a word's start would highlight the word before it.
        var microseconds = (seconds * 1_000_000).rounded(.up)
        if microseconds / 1_000_000 < seconds { microseconds += 1 }  // the product itself can round down
        let time = CMTime(value: CMTimeValue(microseconds), timescale: 1_000_000)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable finished in
                continuation.resume(returning: finished)
            }
        }
    }

    /// Waits until `item` leaves `.unknown`; returns `.unknown` when the item was replaced first.
    private func waitUntilReady(_ item: AVPlayerItem) async -> AVPlayerItem.Status {
        if item.status != .unknown { return item.status }
        let waiter = ReadyWaiter()
        readyWaiter = waiter
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<AVPlayerItem.Status, Never>) in
            waiter.start(continuation)
            // The status may have changed before the waiter was armed.
            if item.status != .unknown { waiter.finish(item.status) }
        }
        if readyWaiter === waiter { readyWaiter = nil }
        return status
    }

    /// Watches the item's status (ready or failed) and its end and failure notifications.
    private func observe(_ item: AVPlayerItem, generation gen: Int) {
        statusObservation = item.observe(\.status, options: [.new]) { @Sendable [weak self] item, _ in
            // KVO runs on whatever thread AVFoundation chose: never touch the engine here.
            let status = item.status
            guard status != .unknown else { return }
            let message = item.error?.localizedDescription ?? "unknown error"
            Task { @MainActor [weak self] in
                guard let self, gen == self.generation else { return }
                self.readyWaiter?.finish(status)
                if status == .failed { self.fail(message, generation: gen) }
            }
        }

        let center = NotificationCenter.default
        let ended = center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item,
                                       queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, gen == self.generation, self.isReady else { return }
                self.isPlaying = false
                self.currentTime = self.duration
                self.finishItem(generation: gen)
            }
        }
        let failed = center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item,
                                        queue: .main) { @Sendable [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error
            let message = error?.localizedDescription ?? "the file stopped playing"
            MainActor.assumeIsolated {
                self?.fail(message, generation: gen)
            }
        }
        notificationObservers = [ended, failed]
    }

    /// Calls `onTime` about four times a second while the current item plays.
    private func addTimeObserver(generation gen: Int) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: Self.timeInterval,
                                                      queue: .main) { @Sendable [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated {
                guard let self, gen == self.generation, self.isReady, seconds.isFinite else { return }
                self.currentTime = self.clampToDuration(seconds)
                self.onTime?(self.currentTime)
            }
        }
    }

    /// Fires `onEnded` once for the current item.
    private func finishItem(generation gen: Int) {
        guard gen == generation, !hasEnded else { return }
        hasEnded = true
        onEnded?()
    }

    /// Reports a failure of the current, loaded item (failures while loading are thrown by `load`).
    private func fail(_ message: String, generation gen: Int) {
        guard gen == generation, isReady else { return }
        player.pause()
        isPlaying = false
        onFailed?(PlaybackError.playbackFailed(message))
    }
}

/// Bridges an item's first non-`.unknown` status to one async waiter; resumes exactly once from any thread.
private final class ReadyWaiter: Sendable {
    private struct State {
        var continuation: CheckedContinuation<AVPlayerItem.Status, Never>?
        var result: AVPlayerItem.Status?
    }
    private let state = Mutex(State())

    func start(_ continuation: CheckedContinuation<AVPlayerItem.Status, Never>) {
        let early = state.withLock { s -> AVPlayerItem.Status? in
            if let result = s.result { return result }
            s.continuation = continuation
            return nil
        }
        if let early { continuation.resume(returning: early) }
    }

    func finish(_ status: AVPlayerItem.Status) {
        let continuation = state.withLock { s -> CheckedContinuation<AVPlayerItem.Status, Never>? in
            guard s.result == nil else { return nil }
            s.result = status
            defer { s.continuation = nil }
            return s.continuation
        }
        continuation?.resume(returning: status)
    }
}
