import Foundation
import os

/// Runs device I/O requested by the service's control queue on one dedicated serial queue, with a
/// bounded wait. A call stuck inside the kernel (failing disk, bad cable, unresponsive driver) cannot be
/// interrupted; the gate makes sure it never holds the control queue for longer than `timeout`, and that
/// while it stays stuck every new call fails immediately instead of piling up threads.
///
/// At most one gate thread is ever blocked. When the stuck call finally returns, `onRecovered` runs.
public final class DeviceGate: @unchecked Sendable {
    private let queue: DispatchQueue
    public let timeout: TimeInterval
    /// When the call currently running on the gate's queue started (nil = idle).
    private let busySince = OSAllocatedUnfairLock<Date?>(initialState: nil)
    /// Set when a caller gave up waiting; cleared when that call returns.
    private let stuck = OSAllocatedUnfairLock(initialState: false)
    /// Called on the gate's queue when a call that had timed out finally returns.
    public var onRecovered: (@Sendable () -> Void)?

    public init(label: String = "mirror.device", timeout: TimeInterval) {
        queue = DispatchQueue(label: label, qos: .utility)
        self.timeout = timeout
    }

    /// True while a call that exceeded the timeout has not returned yet.
    public var isStuck: Bool { stuck.withLock { $0 } }

    /// Start of the call that is stuck, if any.
    public var stuckSince: Date? { isStuck ? busySince.withLock { $0 } : nil }

    /// Runs `body` on the gate's queue and waits at most `timeout`. Returns nil if the gate is stuck or the
    /// call did not finish in time (its result, if it ever comes, is discarded).
    public func run<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T? {
        if isStuck { return nil }
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            busySince.withLock { $0 = Date() }
            let value = body()
            busySince.withLock { $0 = nil }
            box.set(value)
            done.signal()
            let wasStuck = stuck.withLock { s -> Bool in let w = s; s = false; return w }
            if wasStuck { onRecovered?() }
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            // The call may complete between the timeout and this line: only mark stuck if it is still running.
            let stillRunning = stuck.withLock { s -> Bool in
                if box.isSet { return false }
                s = true
                return true
            }
            if stillRunning { return nil }
        }
        return box.get()
    }
}

private final class ResultBox<T: Sendable>: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    private var value: T?
    func set(_ v: T) { lock.withLock { value = v; $0 = true } }
    var isSet: Bool { lock.withLock { $0 } }
    func get() -> T? { lock.withLock { _ in value } }
}
