import Foundation

/// Gentle watchdog. Pure decision logic (testable); the service applies the actions.
/// "Progress" includes bytes copied inside a single large file, so long transfers are never
/// mistaken for a stall.
public enum HealthMonitor {
    public static let stallTimeout: TimeInterval = 10 * 60
    public static let abandonGrace: TimeInterval = 2 * 60
    public static let stagnationTimeout: TimeInterval = 60

    /// Thresholds (the defaults above; tests use shorter ones).
    public struct Limits: Sendable {
        public var stallTimeout: TimeInterval
        public var abandonGrace: TimeInterval
        public var stagnationTimeout: TimeInterval
        public init(stallTimeout: TimeInterval = HealthMonitor.stallTimeout, abandonGrace: TimeInterval = HealthMonitor.abandonGrace,
                    stagnationTimeout: TimeInterval = HealthMonitor.stagnationTimeout) {
            self.stallTimeout = stallTimeout
            self.abandonGrace = abandonGrace
            self.stagnationTimeout = stagnationTimeout
        }
        public static let standard = Limits()
    }

    public struct Input: Sendable {
        public var jobRunning: Bool
        public var lastProgressAt: Date?
        public var stallCancelRequestedAt: Date?
        public var schedulableWork: Bool
        public var workPendingSince: Date?
        public var canRun: Bool
        public var watcherExpected: Bool
        public var watcherRunning: Bool

        public init(jobRunning: Bool, lastProgressAt: Date?, stallCancelRequestedAt: Date?, schedulableWork: Bool,
                    workPendingSince: Date?, canRun: Bool, watcherExpected: Bool, watcherRunning: Bool) {
            self.jobRunning = jobRunning
            self.lastProgressAt = lastProgressAt
            self.stallCancelRequestedAt = stallCancelRequestedAt
            self.schedulableWork = schedulableWork
            self.workPendingSince = workPendingSince
            self.canRun = canRun
            self.watcherExpected = watcherExpected
            self.watcherRunning = watcherRunning
        }
    }

    public enum Action: Sendable, Equatable {
        /// No progress for `stallTimeout`: ask the job to stop.
        case cancelStalledJob
        /// The job ignored cancellation (stuck in a system call): stop waiting for it and start a fresh worker.
        case abandonWorker
        /// Work is pending, nothing is running, and the scheduler did not pick it up.
        case kickScheduler
        /// The file-system watcher is not running.
        case restartWatcher
    }

    public static func evaluate(_ i: Input, limits: Limits = .standard, now: Date = Date()) -> [Action] {
        var actions: [Action] = []
        if i.jobRunning {
            if let requested = i.stallCancelRequestedAt {
                if now.timeIntervalSince(requested) > limits.abandonGrace { actions.append(.abandonWorker) }
            } else if let last = i.lastProgressAt, now.timeIntervalSince(last) > limits.stallTimeout {
                actions.append(.cancelStalledJob)
            }
        } else if i.canRun, i.schedulableWork, let since = i.workPendingSince, now.timeIntervalSince(since) > limits.stagnationTimeout {
            actions.append(.kickScheduler)
        }
        if i.watcherExpected && !i.watcherRunning { actions.append(.restartWatcher) }
        return actions
    }
}
