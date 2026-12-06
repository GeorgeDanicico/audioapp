import AppKit
import MediaPlayer
import Observation
import AudiobookCore

/// Publishes the player to the system (Control Center, media keys, AirPods) through `MPNowPlayingInfoCenter`
/// and handles `MPRemoteCommandCenter` commands. Created with the shared `PlayerModel`; call `start()` once.
@MainActor
final class NowPlayingController {
    private let player: PlayerModel
    private var started = false
    private var updatePending = false
    private var targets: [(MPRemoteCommand, Any)] = []

    // What was last published, to decide when the system's extrapolation needs correcting.
    private struct Published: Equatable {
        var bookID: UUID?
        var chapterID: UUID?
        var chapterTitle: String
        var bookTitle: String
        var author: String
        var duration: Double
        var speed: Double
        var isPlaying: Bool
        var chapterCount: Int
        var chapterIndex: Int?
        var canResume: Bool
    }
    private var published: Published?
    private var publishedElapsed: Double = 0
    private var publishedAt: Date = .distantPast

    // Artwork is rebuilt only when the cover object changes.
    private var artworkSource: NSImage?
    private var artwork: MPMediaItemArtwork?

    /// Elapsed jumping further than this from the extrapolation counts as a seek.
    private static let seekThreshold: Double = 1.5

    init(player: PlayerModel) {
        self.player = player
    }

    /// Registers the remote commands and starts observing the player. Calling it again does nothing.
    func start() {
        guard !started else { return }
        started = true
        registerCommands()
        refresh()
        observe()
    }

    /// Removes the handlers and clears the Now Playing entry.
    func stop() {
        guard started else { return }
        started = false
        for (command, token) in targets { command.removeTarget(token) }
        targets.removeAll()
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        published = nil
    }

    // MARK: - Observation

    private func observe() {
        guard started else { return }
        withObservationTracking {
            _ = player.currentBookID
            _ = player.currentChapterID
            _ = player.bookTitle
            _ = player.author
            _ = player.chapterTitle
            _ = player.cover
            _ = player.chapters.count
            _ = player.isPlaying
            _ = player.elapsed
            _ = player.duration
            _ = player.speed
            _ = player.lastBookID
        } onChange: { [weak self] in
            // Fires before the change lands and from any thread: hop, then read the new values and re-arm.
            Task { @MainActor [weak self] in self?.changed() }
        }
    }

    private func changed() {
        guard started else { return }
        // Coalesce: a burst of changes in one run-loop pass produces one update.
        if !updatePending {
            updatePending = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updatePending = false
                self.refresh()
            }
        }
        observe()
    }

    // MARK: - Publishing

    private func refresh() {
        guard started else { return }
        let hasBook = player.hasBook
        let state = Published(
            bookID: player.currentBookID,
            chapterID: player.currentChapterID,
            chapterTitle: player.chapterTitle,
            bookTitle: player.bookTitle,
            author: player.author,
            duration: player.duration,
            speed: player.speed,
            isPlaying: player.isPlaying,
            chapterCount: player.chapters.count,
            chapterIndex: player.chapters.firstIndex { $0.id == player.currentChapterID },
            canResume: hasBook || player.lastBookID != nil)

        let now = Date()
        let rate = (published?.isPlaying ?? false) ? (published?.speed ?? 1) : 0
        let expected = publishedElapsed + now.timeIntervalSince(publishedAt) * rate
        let sought = abs(player.elapsed - expected) > Self.seekThreshold
        let artworkChanged = artworkSource !== player.cover

        guard state != published || sought || artworkChanged else { return }

        if state != published { updateCommands(state, hasBook: hasBook) }
        publish(state, hasBook: hasBook, now: now)
    }

    private func publish(_ state: Published, hasBook: Bool, now: Date) {
        let center = MPNowPlayingInfoCenter.default()
        published = state
        publishedElapsed = player.elapsed
        publishedAt = now

        guard hasBook else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }

        if artworkSource !== player.cover {
            artworkSource = player.cover
            artwork = player.cover.flatMap(Self.makeArtwork)
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: state.chapterTitle,
            MPMediaItemPropertyAlbumTitle: state.bookTitle,
            MPMediaItemPropertyArtist: state.author,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: state.isPlaying ? state.speed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if state.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = state.duration }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        if let index = state.chapterIndex {
            info[MPNowPlayingInfoPropertyChapterNumber] = index
            info[MPNowPlayingInfoPropertyChapterCount] = state.chapterCount
        }
        center.nowPlayingInfo = info
        center.playbackState = state.isPlaying ? .playing : .paused
    }

    /// The request handler runs off the main thread, so it captures only `Data` and decodes its own image.
    private nonisolated static func artworkProvider(data: Data) -> MPMediaItemArtwork? {
        guard let probe = NSImage(data: data) else { return nil }
        let size = probe.size
        return MPMediaItemArtwork(boundsSize: size) { @Sendable _ in
            NSImage(data: data) ?? NSImage()
        }
    }

    private static func makeArtwork(from image: NSImage) -> MPMediaItemArtwork? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return artworkProvider(data: png)
    }

    // MARK: - Remote commands

    private func updateCommands(_ state: Published, hasBook: Bool) {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.isEnabled = state.canResume
        c.pauseCommand.isEnabled = hasBook
        c.togglePlayPauseCommand.isEnabled = state.canResume
        c.skipBackwardCommand.isEnabled = hasBook
        c.skipForwardCommand.isEnabled = hasBook
        c.changePlaybackPositionCommand.isEnabled = hasBook && state.duration > 0
        c.changePlaybackRateCommand.isEnabled = hasBook
        let index = state.chapterIndex
        // Previous restarts the chapter when it is not the first, so it is always usable with a book loaded.
        c.previousTrackCommand.isEnabled = hasBook
        c.nextTrackCommand.isEnabled = hasBook && index != nil && (index ?? 0) < state.chapterCount - 1
    }

    private func registerCommands() {
        let c = MPRemoteCommandCenter.shared()
        let player = self.player

        c.skipBackwardCommand.preferredIntervals = [NSNumber(value: PlayerModel.skipBackSeconds)]
        c.skipForwardCommand.preferredIntervals = [NSNumber(value: PlayerModel.skipForwardSeconds)]
        c.changePlaybackRateCommand.supportedPlaybackRates = PlaybackSpeed.steps.map { NSNumber(value: $0) }

        func add(_ command: MPRemoteCommand,
                 _ handler: @escaping @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            targets.append((command, command.addTarget(handler: handler)))
        }

        add(c.playCommand) { _ in
            Task { @MainActor in if !player.isPlaying { player.togglePlayPause() } }
            return .success
        }
        add(c.pauseCommand) { _ in
            Task { @MainActor in player.pause() }
            return .success
        }
        add(c.togglePlayPauseCommand) { _ in
            Task { @MainActor in player.togglePlayPause() }
            return .success
        }
        add(c.skipBackwardCommand) { _ in
            Task { @MainActor in player.skipBack() }
            return .success
        }
        add(c.skipForwardCommand) { _ in
            Task { @MainActor in player.skipForward() }
            return .success
        }
        add(c.previousTrackCommand) { _ in
            Task { @MainActor in player.previousChapter() }
            return .success
        }
        add(c.nextTrackCommand) { _ in
            Task { @MainActor in player.nextChapter() }
            return .success
        }
        add(c.changePlaybackPositionCommand) { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = event.positionTime
            Task { @MainActor in player.scrub(to: seconds) }
            return .success
        }
        add(c.changePlaybackRateCommand) { event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            let rate = Double(event.playbackRate)
            Task { @MainActor in player.setSpeed(rate) }
            return .success
        }

        // Not offered: the system should not show these.
        c.seekForwardCommand.isEnabled = false
        c.seekBackwardCommand.isEnabled = false
        c.likeCommand.isEnabled = false
        c.dislikeCommand.isEnabled = false
        c.bookmarkCommand.isEnabled = false
        c.ratingCommand.isEnabled = false
        c.changeRepeatModeCommand.isEnabled = false
        c.changeShuffleModeCommand.isEnabled = false
        updateCommands(Published(bookID: nil, chapterID: nil, chapterTitle: "", bookTitle: "", author: "",
                                 duration: 0, speed: 1, isPlaying: false, chapterCount: 0, chapterIndex: nil,
                                 canResume: false), hasBook: false)
    }
}
