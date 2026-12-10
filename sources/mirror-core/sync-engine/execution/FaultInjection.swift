import Foundation
import os

/// Test-only failure injection for destination operations, keyed by managed root so that tests
/// running in parallel never affect each other. Inactive (a single atomic read) unless a test
/// registers a handler; the app never does.
enum FaultInjection {
    enum Point: String, Sendable, CaseIterable { case copyData, durability, install, remove, move, makeDirectory }

    typealias Handler = @Sendable (Point, String) -> SyncFailure?

    private static let handlers = OSAllocatedUnfairLock<[String: Handler]>(initialState: [:])
    private static let active = OSAllocatedUnfairLock(initialState: false)

    static func register(root: String, _ handler: @escaping Handler) {
        handlers.withLock { $0[root] = handler }
        active.withLock { $0 = true }
    }

    static func unregister(root: String) {
        let empty = handlers.withLock { $0[root] = nil; return $0.isEmpty }
        if empty { active.withLock { $0 = false } }
    }

    static func check(_ ctx: DestinationContext, _ point: Point, _ path: String) throws(SyncFailure) {
        guard active.withLock({ $0 }) else { return }
        guard let h = handlers.withLock({ $0[ctx.rootPath] }) else { return }
        if let f = h(point, path) { throw f }
    }
}
