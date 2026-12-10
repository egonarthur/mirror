import Foundation

/// Backoff schedule per failure class. Bounded: never tighter than a few seconds,
/// never looser than an hour, never infinite tight loops.
public enum RetryPolicy {
    /// A file being written is retried quickly at first, then less often (it never blocks other files).
    static let busySchedule: [TimeInterval] = [3, 5, 10, 30, 60, 300, 600, 1800]
    /// A file that could not be copied in a stable state for this long is shown as needing attention.
    public static let busyAttentionAfter: TimeInterval = 6 * 3600
    static let transientSchedule: [TimeInterval] = [5, 30, 120, 600, 1800, 3600]
    static let ioSchedule: [TimeInterval] = [30, 300, 1800, 3600]

    /// Delay before the next attempt, given how many attempts already failed (≥ 1).
    /// Returns nil when the class is not retried automatically (it is re-evaluated by reconciliation).
    public static func delay(for kind: FailureClass, attempts: Int) -> TimeInterval? {
        let schedule: [TimeInterval]
        switch kind {
        case .busy: schedule = busySchedule
        case .transient, .unknown: schedule = transientSchedule
        case .ioError: schedule = ioSchedule
        default: return nil
        }
        let index = min(max(attempts, 1) - 1, schedule.count - 1)
        return schedule[index]
    }

    /// When a per-item issue is serious enough to ask for the user's attention.
    public static func needsAttention(kind: FailureClass, attempts: Int, since firstSeen: Date, now: Date = Date()) -> Bool {
        switch kind {
        case .incompatible, .sourcePermission: return true
        case .notMaterialized: return false // informational: existing copy preserved
        case .busy: return now.timeIntervalSince(firstSeen) > busyAttentionAfter
        case .transient, .unknown: return attempts >= 8
        case .ioError: return attempts >= 3
        case .sourceVanished, .destinationFull, .destinationLost, .destinationReadOnly: return false
        }
    }
}
