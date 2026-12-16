import Foundation

/// Recognizes a folder that is being changed continuously and on a large scale (a build, an export, an
/// installation, an app rewriting many files) so the scheduler stops chasing it.
///
/// While a folder is *churning*, its event-driven syncs, retries and audits wait. Nothing is discarded: the
/// changed places stay queued. The folder is synced:
/// - as soon as the changes stop for `calm` (the burst is over), which also ends the churning state;
/// - otherwise, once every `checkInterval` (a periodic check of what accumulated);
/// - or immediately when the user asks (“Sincronizar”).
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
        /// Quiet time after which the folder is considered settled again.
        public var calm: TimeInterval
        /// Longest a churning folder waits between two syncs.
        public var checkInterval: TimeInterval

        public init(slot: TimeInterval = 60, window: TimeInterval = 600, minActiveSlots: Int = 6, minEvents: Int = 300,
                    calm: TimeInterval = 120, checkInterval: TimeInterval = 3600) {
            self.slot = slot
            self.window = window
            self.minActiveSlots = minActiveSlots
            self.minEvents = minEvents
            self.calm = calm
            self.checkInterval = checkInterval
        }

        public static let standard = Limits()
    }

    public enum Transition: Sendable, Equatable { case started, ended }

    public let limits: Limits
    /// Events per slot index (time / slot), only for the current window.
    private var slots: [Int: Int] = [:]
    public private(set) var lastEventAt: Date?
    /// When the folder started churning (nil: normal scheduling).
    public private(set) var since: Date?
    /// Last sync that ran while churning (the periodic check counts from here).
    public private(set) var lastCheckAt: Date?

    public init(limits: Limits = .standard) { self.limits = limits }

    public var isChurning: Bool { since != nil }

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

    /// Ends the churning state when the changes have stopped for `calm`. Returns `.ended` when it does.
    public mutating func refresh(now: Date) -> Transition? {
        guard since != nil, let last = lastEventAt, now.timeIntervalSince(last) >= limits.calm || last > now else { return nil }
        reset()
        return .ended
    }

    /// When the scheduler may sync this folder again; nil when it is not held back.
    public func heldUntil(now: Date) -> Date? {
        guard since != nil, let last = lastEventAt else { return nil }
        let due = min(last.addingTimeInterval(limits.calm), (lastCheckAt ?? since!).addingTimeInterval(limits.checkInterval))
        return due > now ? due : nil
    }

    /// A sync of the folder started while churning: the next periodic check counts from now.
    public mutating func checked(at now: Date) {
        if since != nil { lastCheckAt = now }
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
