import Foundation

/// Recognizes a folder that is being changed continuously and on a large scale (a build, an export, an
/// installation, an app rewriting many files) so the scheduler stops chasing it.
///
/// While a folder is *churning*, nothing of it runs: event-driven syncs, full passes, retries and audits wait.
/// Nothing is discarded: the changed places stay queued. Every `checkInterval` the folder is checked (1.6.2):
/// - quiet for at least `calm` → the state ends and the queued work runs;
/// - still changing → nothing is done; the next check is `checkInterval` later.
/// “Sincronizar” from the user still goes ahead once.
///
/// 1.5.0 also ended the state after any `calm` and forced a sync every hour while churning. On a folder with
/// builds (`node_modules`, `.next`, `.git`) that meant 30–40 min syncs back to back that never caught up.
///
/// Only timing changes. Deferring never deletes anything and never turns into an absence of files; deletions
/// found later still pass through the mass-deletion barrier.
public struct ChurnMonitor: Sendable, Equatable {
    public struct Limits: Sendable, Equatable {
        /// Length of one counting slot.
        public var slot: TimeInterval
        /// How far back events are considered.
        public var window: TimeInterval
        /// Slots inside the window that must have events (sustained, not a single burst).
        public var minActiveSlots: Int
        /// Events (changed directories reported by FSEvents) inside the window (large scale, not an autosave).
        public var minEvents: Int
        /// Quiet time, at a check, for the folder to count as stopped.
        public var calm: TimeInterval
        /// Time between two checks of a churning folder.
        public var checkInterval: TimeInterval

        public init(slot: TimeInterval = 60, window: TimeInterval = 600, minActiveSlots: Int = 6, minEvents: Int = 300,
                    calm: TimeInterval = 300, checkInterval: TimeInterval = 1800) {
            self.slot = slot
            self.window = window
            self.minActiveSlots = minActiveSlots
            self.minEvents = minEvents
            self.calm = calm
            self.checkInterval = checkInterval
        }

        public static let standard = Limits()
    }

    public enum Transition: Sendable, Equatable {
        case started
        /// Quiet at a check: the queued work runs.
        case ended
        /// Still changing at a check: nothing runs until the next one.
        case postponed
    }

    public let limits: Limits
    /// Events per slot index (time / slot), only for the current window.
    private var slots: [Int: Int] = [:]
    public private(set) var lastEventAt: Date?
    /// When the folder started churning (nil: normal scheduling).
    public private(set) var since: Date?
    /// Last check (or the start of the state): the next check counts from here.
    public private(set) var lastCheckAt: Date?

    public init(limits: Limits = .standard) { self.limits = limits }

    public var isChurning: Bool { since != nil }

    /// When the folder is checked next; nil when it is not churning.
    public var nextCheck: Date? { lastCheckAt.map { $0.addingTimeInterval(limits.checkInterval) } }

    /// Records `count` events received at `now`. Returns `.started` when this makes the folder churning.
    public mutating func record(_ count: Int, at now: Date) -> Transition? {
        guard count > 0 else { return nil }
        let index = Int((now.timeIntervalSince1970 / limits.slot).rounded(.down))
        slots[index, default: 0] += count
        lastEventAt = now
        prune(now)
        guard since == nil else { return nil }
        let total = slots.values.reduce(0, +)
        guard slots.count >= limits.minActiveSlots, total >= limits.minEvents else { return nil }
        since = now
        lastCheckAt = now
        return .started
    }

    /// Runs the check when it is due: `.ended` if the folder has been quiet for `calm`, `.postponed` if it is
    /// still changing, nil when no check is due. A clock moved back ends the state instead of holding the folder.
    public mutating func refresh(now: Date) -> Transition? {
        guard since != nil, let last = lastEventAt, let check = lastCheckAt else { return nil }
        if last > now || check > now { reset(); return .ended }
        guard now >= check.addingTimeInterval(limits.checkInterval) else { return nil }
        if now.timeIntervalSince(last) >= limits.calm { reset(); return .ended }
        lastCheckAt = now
        return .postponed
    }

    /// When the scheduler should look at this folder again; nil when it is not held back (or a check is due,
    /// which `refresh` settles).
    public func heldUntil(now: Date) -> Date? {
        guard since != nil, let next = nextCheck else { return nil }
        return next > now ? next : nil
    }

    /// Forgets everything (folder removed, paused, settled, or the user asked to sync).
    public mutating func reset() {
        slots = [:]
        since = nil
        lastCheckAt = nil
        lastEventAt = nil
    }

    private mutating func prune(_ now: Date) {
        let oldest = Int(((now.timeIntervalSince1970 - limits.window) / limits.slot).rounded(.down)) + 1
        slots = slots.filter { $0.key >= oldest }
    }
}
