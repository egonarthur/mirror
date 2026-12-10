import Foundation
import os

/// A directory to reconcile, relative to the folder root ("" = root).
public struct SyncScope: Hashable, Sendable, CustomStringConvertible {
    public var path: String
    public var recursive: Bool

    public init(path: String, recursive: Bool) {
        self.path = path
        self.recursive = recursive
    }

    public static let full = SyncScope(path: "", recursive: true)

    public var description: String { "\(path.isEmpty ? "/" : path)\(recursive ? "/**" : "")" }

    /// Whether processing this scope re-evaluates the item at `issuePath`.
    public func covers(issuePath: String) -> Bool {
        if recursive {
            return path.isEmpty || issuePath == path || issuePath.hasPrefix(path + "/")
        }
        return issuePath == path || RelPath.parent(issuePath) == path
    }

    /// Whether `other` is already contained in this scope.
    public func contains(_ other: SyncScope) -> Bool {
        if self == other { return true }
        guard recursive else { return false }
        return path.isEmpty || other.path == path || other.path.hasPrefix(path + "/")
    }

    /// Reduces a set of scopes: drops those contained in a recursive ancestor; sorted for determinism.
    public static func coalesce(_ scopes: some Collection<SyncScope>) -> [SyncScope] {
        var set = Set(scopes)
        // A non-recursive scope is absorbed by the recursive one for the same path.
        for s in set where !s.recursive && set.contains(SyncScope(path: s.path, recursive: true)) { set.remove(s) }
        let sorted = set.sorted { ($0.path.count, $0.path) < ($1.path.count, $1.path) }
        var result: [SyncScope] = []
        for s in sorted where !result.contains(where: { $0.contains(s) }) { result.append(s) }
        return result
    }
}

/// Helpers for '/'-separated relative paths.
public enum RelPath {
    public static func join(_ base: String, _ name: String) -> String { base.isEmpty ? name : base + "/" + name }
    public static func parent(_ path: String) -> String {
        guard let idx = path.lastIndex(of: "/") else { return "" }
        return String(path[..<idx])
    }
    public static func name(_ path: String) -> String {
        guard let idx = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: idx)...])
    }
}

/// Thread-safe cancellation flag checked between operations and inside copy callbacks.
public final class CancellationToken: @unchecked Sendable {
    public enum Reason: String, Sendable { case userPaused, deviceRemoving, sleeping, superseded, stalled, shutdown, configurationChanged }
    private let state = OSAllocatedUnfairLock<Reason?>(initialState: nil)
    public init() {}
    public func cancel(_ reason: Reason) { state.withLock { if $0 == nil { $0 = reason } } }
    public var reason: Reason? { state.withLock { $0 } }
    public var isCancelled: Bool { reason != nil }
}

/// Live progress of the running job. Written by the worker, read by the service.
public final class JobProgress: @unchecked Sendable {
    public struct Snapshot: Sendable, Hashable {
        public var folderID: UUID?
        public var phase: Phase = .idle
        public var currentItem: String?
        public var currentItemBytes: Int64 = 0
        public var currentItemCopied: Int64 = 0
        public var itemsDone: Int = 0
        public var bytesDone: Int64 = 0
        public var lastProgressAt: Date = Date()
    }
    public enum Phase: String, Sendable { case idle, scanning, copying, deleting, finishing, auditing }

    private let state = OSAllocatedUnfairLock(initialState: Snapshot())
    public init() {}

    public var snapshot: Snapshot { state.withLock { $0 } }

    public func begin(folderID: UUID, phase: Phase) {
        state.withLock { $0 = Snapshot(folderID: folderID, phase: phase, lastProgressAt: Date()) }
    }
    public func phase(_ p: Phase) { state.withLock { $0.phase = p; $0.lastProgressAt = Date() } }
    public func beginItem(_ name: String, bytes: Int64) {
        state.withLock { $0.currentItem = name; $0.currentItemBytes = bytes; $0.currentItemCopied = 0; $0.lastProgressAt = Date() }
    }
    public func itemProgress(copied: Int64) {
        state.withLock { $0.currentItemCopied = copied; $0.lastProgressAt = Date() }
    }
    public func endItem(bytes: Int64) {
        state.withLock {
            $0.itemsDone += 1; $0.bytesDone += bytes; $0.currentItem = nil; $0.currentItemCopied = 0
            $0.currentItemBytes = 0; $0.lastProgressAt = Date()
        }
    }
    /// Any sign of life (directory listed, item compared).
    public func tick() { state.withLock { $0.lastProgressAt = Date() } }
    public func reset() { state.withLock { $0 = Snapshot(phase: .idle) } }
}
