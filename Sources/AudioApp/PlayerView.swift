import SwiftUI
import AudiobookCore

/// "1:05" or "1:02:03".
func playerTimeString(_ seconds: Double) -> String {
    let total = Int(max(0, seconds.isFinite ? seconds : 0).rounded(.down))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

/// Menu items for the speed choices; the current one is checked.
struct PlayerSpeedMenuItems: View {
    let player: PlayerModel
    var body: some View {
        ForEach(PlaybackSpeed.steps, id: \.self) { step in
            Button {
                player.setSpeed(step)
            } label: {
                if abs(step - player.speed) < 0.001 {
                    Label(PlaybackSpeed.label(step), systemImage: "checkmark")
                } else {
                    Text(PlaybackSpeed.label(step))
                }
            }
        }
    }
}

/// The player window: cover, transport, speed and sleep menus, and the chapter list or the chapter's text.
struct PlayerView: View {
    @Environment(PlayerModel.self) private var player
    @AppStorage("playerShowsText") private var showsText = false

    var body: some View {
        Group {
            if player.hasBook {
                loaded
            } else {
                empty
            }
        }
        .frame(minWidth: 360, minHeight: 520)
        .background(Theme.background)
        .preferredColorScheme(.light)
        .background(shortcuts)
    }

    // MARK: - Empty

    private var empty: some View {
        VStack(spacing: 16) {
            Image(systemName: "headphones")
                .font(.system(size: 40)).foregroundStyle(Theme.accent)
                .frame(width: 96, height: 96)
                .background(Circle().fill(Theme.accentSoft))
            if let title = player.lastBookTitle, player.lastBookID != nil {
                Text("Pick up where you left off").font(Theme.title(20))
                Button("Resume “\(title)”", systemImage: "play.fill") { player.togglePlayPause() }
                    .buttonStyle(.pillPrimary)
            } else {
                Text("Nothing playing").font(Theme.title(20))
                Text("Play a chapter from a book in the library.")
                    .foregroundStyle(Theme.inkSecondary)
            }
            if let message = player.errorMessage { errorView(message) }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Loaded

    private var loaded: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                header
                nowPlaying
                PlayerScrubber()
                transport
                if let message = player.errorMessage { errorView(message) }
                options
                Picker("Show", selection: $showsText) {
                    Text("Chapters").tag(false)
                    Text("Text").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().tint(Theme.accent)
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 16)
            Divider()
            if showsText { ReaderView() } else { chapterList }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            CoverView(image: player.cover).frame(width: 78, height: 104)
            VStack(alignment: .leading, spacing: 4) {
                Text(player.bookTitle).font(Theme.title(20)).lineLimit(2)
                Text(player.author).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var nowPlaying: some View {
        VStack(spacing: 4) {
            Text(player.chapterTitle)
                .font(.system(size: 15, weight: .semibold, design: .serif))
                .lineLimit(2).multilineTextAlignment(.center)
            if player.isWaitingForRender {
                HStack(spacing: 8) {
                    if let progress = player.waitingProgress {
                        ProgressView(value: progress).frame(width: 90)
                        Text("Preparing chapter… \(Int(progress * 100))%").monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Preparing chapter…")
                    }
                }
                .font(.caption).foregroundStyle(Theme.inkSecondary)
            } else if let number = player.currentChapterNumber {
                Text("Chapter \(number) of \(player.chapters.count)")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var transport: some View {
        HStack(spacing: 18) {
            transportButton("backward.end.fill", help: "Previous chapter (⌘←)") { player.previousChapter() }
            transportButton("gobackward.15", size: 22, help: "Back 15 seconds (←)") { player.skipBack() }
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(Theme.accent))
                    .shadow(color: Theme.accent.opacity(0.35), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? "Pause (space)" : "Play (space)")
            transportButton("goforward.30", size: 22, help: "Forward 30 seconds (→)") { player.skipForward() }
            transportButton("forward.end.fill", help: "Next chapter (⌘→)") { player.nextChapter() }
        }
    }

    private func transportButton(_ symbol: String, size: CGFloat = 17, help: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .foregroundStyle(Theme.ink).frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var options: some View {
        HStack(spacing: 10) {
            Menu {
                PlayerSpeedMenuItems(player: player)
            } label: {
                Label(PlaybackSpeed.label(player.speed), systemImage: "speedometer")
            }
            .menuStyle(.button).buttonStyle(.pill).fixedSize()
            Spacer()
            Menu {
                sleepItem("Off", .off)
                sleepItem("End of chapter", .endOfChapter)
                ForEach(SleepTimerSetting.offeredMinutes, id: \.self) { minutes in
                    sleepItem("\(minutes) minutes", .minutes(minutes))
                }
            } label: {
                Label(sleepLabel, systemImage: "moon.zzz")
            }
            .menuStyle(.button).buttonStyle(.pill).fixedSize()
        }
    }

    private func sleepItem(_ title: String, _ setting: SleepTimerSetting) -> some View {
        Button {
            player.setSleep(setting)
        } label: {
            if player.sleep == setting { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private var sleepLabel: String {
        switch player.sleep {
        case .off: "Sleep"
        case .endOfChapter: "End of chapter"
        case .minutes(let m):
            player.sleepRemaining.map { "\(playerTimeString($0)) left" } ?? "\(m) min"
        }
    }

    private func errorView(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption).foregroundStyle(.orange)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Chapters

    private var chapterList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(player.chapters) { chapter in
                        PlayerChapterRow(chapter: chapter, isCurrent: chapter.id == player.currentChapterID) {
                            if let bookID = player.currentBookID { player.play(bookID: bookID, chapterID: chapter.id) }
                        }
                        .id(chapter.id)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .onChange(of: player.currentChapterID) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
            .onAppear {
                if let id = player.currentChapterID { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    // MARK: - Keyboard

    private var shortcuts: some View {
        ZStack {
            Button("") { player.togglePlayPause() }.keyboardShortcut(.space, modifiers: [])
            Button("") { player.skipBack() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { player.skipForward() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { player.previousChapter() }.keyboardShortcut(.leftArrow, modifiers: .command)
            Button("") { player.nextChapter() }.keyboardShortcut(.rightArrow, modifiers: .command)
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Slider that shows the live drag position and only seeks on release.
private struct PlayerScrubber: View {
    @Environment(PlayerModel.self) private var player
    @State private var dragValue: Double?

    var body: some View {
        let duration = max(player.duration, 0)
        let shown = min(dragValue ?? player.elapsed, max(duration, 0.0001))
        VStack(spacing: 2) {
            Slider(value: Binding(get: { shown }, set: { dragValue = $0 }),
                   in: 0...max(duration, 0.0001)) { editing in
                if !editing, let value = dragValue {
                    player.scrub(to: value)
                    dragValue = nil
                }
            }
            .tint(Theme.accent)
            .disabled(duration <= 0)
            HStack {
                Text(playerTimeString(shown))
                Spacer()
                Text("-" + playerTimeString(duration - shown))
            }
            .font(.caption).monospacedDigit().foregroundStyle(Theme.inkSecondary)
        }
    }
}

private struct PlayerChapterRow: View {
    let chapter: PlayerChapter
    let isCurrent: Bool
    let play: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: play) {
            HStack(spacing: 10) {
                Group {
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.accent)
                    } else {
                        Text("\(chapter.number)").foregroundStyle(Theme.inkSecondary).monospacedDigit()
                    }
                }
                .font(.system(size: 12, weight: .medium)).frame(width: 24)
                Text(chapter.title)
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(chapter.isFinished && !isCurrent ? Theme.inkSecondary : Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                status
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCurrent ? Theme.accentSoft : (isHovering ? Theme.inset : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 6) {
            if chapter.isFinished {
                Image(systemName: "checkmark").font(.caption2).foregroundStyle(Theme.inkSecondary)
            }
            switch chapter.status {
            case nil:
                Text("–").foregroundStyle(Theme.inkSecondary)
            case .queued:
                Label("Queued", systemImage: "clock").foregroundStyle(Theme.inkSecondary)
            case .rendering(let progress):
                ProgressView(value: progress).frame(width: 40)
                Text("\(Int(progress * 100))%").monospacedDigit()
            case .ready(_, let duration):
                Text(playerTimeString(chapter.duration ?? duration)).monospacedDigit()
                    .foregroundStyle(Theme.inkSecondary)
            case .failed(let message):
                Label("Failed", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).help(message)
            }
        }
        .font(.caption)
        .labelStyle(.titleAndIcon)
    }
}
