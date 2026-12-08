import OSLog

/// Ids of the app's windows, for `Window(id:)` and `openWindow(id:)`.
enum WindowID {
    static let library = "library"
    static let player = "player"
}

extension Logger {
    /// A logger in the app's subsystem.
    init(category: String) {
        self.init(subsystem: "dev.audioapp.AudioApp", category: category)
    }
}
