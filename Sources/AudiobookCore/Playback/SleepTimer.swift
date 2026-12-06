import Foundation

/// Sleep timer state. It keeps no clock of its own: the caller passes `now` and checks it while playing.
public struct SleepTimer: Sendable, Hashable {
    public private(set) var setting: SleepTimerSetting = .off

    private var startedAt: Date?

    public init() {}

    /// Sets the timer; `.minutes` counts from `now`. Setting it again restarts it.
    public mutating func start(_ setting: SleepTimerSetting, now: Date = Date()) {
        self.setting = setting
        startedAt = now
    }

    /// Turns the timer off.
    public mutating func cancel() {
        setting = .off
        startedAt = nil
    }

    /// Seconds left for `.minutes` (never negative); nil for `.off` and `.endOfChapter`.
    public func remaining(now: Date = Date()) -> TimeInterval? {
        guard case .minutes(let minutes) = setting, let startedAt else { return nil }
        let left = startedAt.addingTimeInterval(Double(minutes) * 60).timeIntervalSince(now)
        return max(0, left)
    }

    /// True when a `.minutes` timer has run out. Never true for `.off` or `.endOfChapter`.
    public func shouldStop(now: Date = Date()) -> Bool {
        guard let left = remaining(now: now) else { return false }
        return left <= 0
    }

    /// True for `.endOfChapter`: the player stops at the chapter end instead of moving on.
    public var shouldStopAtChapterEnd: Bool {
        setting == .endOfChapter
    }
}
