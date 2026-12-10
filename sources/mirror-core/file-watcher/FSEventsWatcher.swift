import Foundation
import CoreServices

/// Directory-level FSEvents stream over all source folders. Events only say *where* to look;
/// the engine always re-reads the disk, so coalesced, duplicated or reordered events are harmless.
public final class FSEventsWatcher: @unchecked Sendable {
    public struct Event: Sendable {
        public var path: String
        public var flags: FSEventStreamEventFlags

        public var mustRescanSubtree: Bool { flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 }
        public var eventsWereDropped: Bool {
            flags & UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0
        }
        public var rootChanged: Bool { flags & UInt32(kFSEventStreamEventFlagRootChanged) != 0 }
        public var idsWrapped: Bool { flags & UInt32(kFSEventStreamEventFlagEventIdsWrapped) != 0 }
    }

    private let queue: DispatchQueue
    private let latency: CFTimeInterval
    private let handler: ([Event]) -> Void
    private var stream: FSEventStreamRef?
    public private(set) var paths: [String] = []

    /// `handler` is called on `queue`.
    public init(queue: DispatchQueue, latency: CFTimeInterval = 1.0, handler: @escaping ([Event]) -> Void) {
        self.queue = queue
        self.latency = latency
        self.handler = handler
    }

    deinit { stop() }

    public var isRunning: Bool { stream != nil }

    /// (Re)starts the stream for the given paths. Must be called on `queue`. Returns false on failure.
    @discardableResult
    public func start(paths newPaths: [String]) -> Bool {
        stop()
        paths = newPaths
        guard !newPaths.isEmpty else { return true }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, pathsPtr, flagsPtr, _ in
            guard let info else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(pathsPtr).takeUnretainedValue() as NSArray
            var events: [Event] = []
            events.reserveCapacity(count)
            for i in 0..<count {
                guard let p = array[i] as? String else { continue }
                events.append(Event(path: p, flags: flagsPtr[i]))
            }
            watcher.handler(events)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, newPaths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else {
            return false
        }
        FSEventStreamSetDispatchQueue(s, queue)
        guard FSEventStreamStart(s) else {
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            return false
        }
        stream = s
        return true
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }
}
