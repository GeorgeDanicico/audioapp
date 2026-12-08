import SwiftUI
import AudiobookCore

@main
struct AudioAppMain: App {
    @State private var outputFolder = OutputFolderStore()
    @State private var library = LibraryModel()
    @State private var render = RenderModel()
    @State private var player = PlayerModel()
    /// Created once the library window first appears; kept here so it outlives the window.
    @State private var nowPlaying: NowPlayingController?

    var body: some Scene {
        // A single window: navigation and alerts live in the shared library model.
        Window("Audiobooks", id: WindowID.library) {
            RootView()
                .environment(outputFolder)
                .environment(library)
                .environment(render)
                .environment(player)
                .frame(minWidth: 900, minHeight: 560)
                .containerBackground(Theme.sidebar, for: .window)
                .task {
                    // Media keys, AirPods and Control Center.
                    if nowPlaying == nil {
                        let controller = NowPlayingController(player: player)
                        controller.start()
                        nowPlaying = controller
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                ImportCommand(library: library)
            }
            CommandGroup(replacing: .appSettings) {
                SettingsCommand(library: library)
            }
        }

        Window("Player", id: WindowID.player) {
            PlayerView()
                .environment(outputFolder)
                .environment(library)
                .environment(render)
                .environment(player)
                .preferredColorScheme(.light)
        }
        .defaultSize(width: 420, height: 640)

        MenuBarExtra {
            MenuBarPopover()
                .environment(library)
                .environment(render)
                .environment(player)
        } label: {
            Image(nsImage: LogoArt.menuBarImage())
        }
        .menuBarExtraStyle(.window)
    }
}

/// File → Import…; reopens the library window first if it was closed.
private struct ImportCommand: View {
    @Environment(\.openWindow) private var openWindow
    let library: LibraryModel

    var body: some View {
        Button("Import…") {
            openWindow(id: WindowID.library)
            library.showImportPanel()
        }
        .keyboardShortcut("o")
    }
}

/// AudioApp → Settings… opens the Storage & Settings page in the main window.
private struct SettingsCommand: View {
    @Environment(\.openWindow) private var openWindow
    let library: LibraryModel

    var body: some View {
        Button("Settings…") {
            openWindow(id: WindowID.library)
            library.section = .settings
        }
        .keyboardShortcut(",")
    }
}
