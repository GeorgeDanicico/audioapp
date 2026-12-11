import os

/// Timing intervals for Instruments (subsystem `dev.audioapp.AudioApp`, category `performance`).
/// Signposts carry no titles, text or file names: only the interval name.
enum Signposts {
    static let signposter = OSSignposter(subsystem: "dev.audioapp.AudioApp", category: "performance")
}
