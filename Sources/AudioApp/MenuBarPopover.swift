import SwiftUI
import AudiobookCore

/// The menu bar popover: a compact player.
struct MenuBarPopover: View {
    @Environment(PlayerModel.self) private var player
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if player.hasBook {
                nowPlaying
            } else if let title = player.lastBookTitle, player.lastBookID != nil {
                Button("Resume “\(title)”", systemImage: "play.fill") { player.togglePlayPause() }
                    .buttonStyle(.pillPrimary)
                    .lineLimit(1)
            } else {
                Text("Nothing playing").font(.headline).foregroundStyle(Theme.inkSecondary)
            }
            Divider()
            HStack {
                Button("Open Player") { open(WindowID.player) }
                Button("Open Library") { open(WindowID.library) }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .buttonStyle(.pillSubtle)
        }
        .padding(14)
        .frame(width: 300)
        .background(Theme.background)
        .preferredColorScheme(.light)
    }

    private func open(_ id: String) {
        openWindow(id: id)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private var nowPlaying: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CoverView(image: player.cover).frame(width: 40, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.bookTitle).font(.system(size: 13, weight: .semibold, design: .serif)).lineLimit(1)
                    Text(player.chapterTitle).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    if player.isWaitingForRender {
                        Text("Preparing chapter…").font(.caption).foregroundStyle(Theme.inkSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            if player.isWaitingForRender, let progress = player.waitingProgress {
                ProgressView(value: progress).tint(Theme.accent)
            } else {
                ProgressView(value: min(player.elapsed, max(player.duration, 0.0001)),
                             total: max(player.duration, 0.0001))
                    .tint(Theme.accent)
            }
            HStack(spacing: 14) {
                Button { player.skipBack() } label: { Image(systemName: "gobackward.15") }
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 34)).foregroundStyle(Theme.accent)
                }
                Button { player.skipForward() } label: { Image(systemName: "goforward.30") }
                Spacer()
                Menu(PlaybackSpeed.label(player.speed)) {
                    PlayerSpeedMenuItems(player: player)
                }
                .menuStyle(.button).buttonStyle(.pill).fixedSize()
            }
            .buttonStyle(.plain)
            .font(.system(size: 18))
            .foregroundStyle(Theme.ink)
            if let message = player.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
