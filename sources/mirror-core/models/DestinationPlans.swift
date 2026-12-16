import Foundation

/// Where a folder's copy goes, as the user chose it (1.0.5).
public struct DestinationChoice: Sendable, Hashable {
    /// Folder of the device, relative to its root: "" = the device root, nil = the device's default folder.
    public var base: String?
    /// Mirror directly into `base` (one source only; `base` itself becomes the managed folder). Otherwise the
    /// copy goes to a subfolder of `base` named after the source.
    public var direct: Bool
    public var contentsAtVolumeRoot: Bool
    public var createFolder: Bool

    public init(base: String? = nil, direct: Bool = false, contentsAtVolumeRoot: Bool = false, createFolder: Bool = false) {
        self.base = base
        self.direct = direct
        self.contentsAtVolumeRoot = contentsAtVolumeRoot
        self.createFolder = createFolder
    }

    public static let deviceDefault = DestinationChoice()
}

/// What adding (or moving) a folder to a destination would do, computed before anything is written.
public struct DestinationPlan: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable {
        /// The folder does not exist yet and will be created.
        case willCreate
        /// The folder exists and is empty.
        case empty
        /// The folder holds a copy of this same source made by Mirror on this device (can be reused).
        case previousCopy(items: Int)
        /// The folder holds files Mirror did not put there.
        case occupied(items: Int)
        /// Not allowed; the text says why.
        case invalid(String)
    }

    public var contentsAtVolumeRoot = false
    public var id: String { sourcePath }
    /// Canonical source path (as typed when the source itself is invalid).
    public var sourcePath: String
    /// Destination relative to the device root.
    public var relativePath: String
    /// Full path shown to the user, e.g. "/Volumes/Disco/Projetos".
    public var displayPath: String
    public var state: State
    /// When the chosen folder already has files: a free subfolder of it that would keep them untouched.
    public var suggestion: DestinationChoice?

    public init(sourcePath: String, relativePath: String, displayPath: String, state: State, suggestion: DestinationChoice? = nil) {
        self.sourcePath = sourcePath
        self.relativePath = relativePath
        self.displayPath = displayPath
        self.state = state
        self.suggestion = suggestion
    }

    /// Can be used only with the user's explicit consent.
    public var needsConsent: Bool {
        switch state { case .previousCopy, .occupied: return true; default: return false }
    }
    public var problem: String? { if case .invalid(let m) = state { return m }; return nil }
}

/// Request to add one folder.
public struct FolderRequest: Sendable, Hashable {
    public var path: String
    public var choice: DestinationChoice
    /// The user saw what is in the destination folder and accepted to use it (`previousCopy` / `occupied`).
    public var acceptExisting: Bool

    public init(path: String, choice: DestinationChoice = .deviceDefault, acceptExisting: Bool = false) {
        self.path = path
        self.choice = choice
        self.acceptExisting = acceptExisting
    }
}

/// Estimated size of sources (logical bytes, as in Finder), computed without blocking anything.
public struct SourceEstimate: Sendable, Hashable {
    public var files: Int
    public var bytes: Int64
    /// The whole tree was read within the time budget; otherwise the numbers are a lower bound.
    public var complete: Bool
    public init(files: Int, bytes: Int64, complete: Bool) { self.files = files; self.bytes = bytes; self.complete = complete }
}

/// Space on the destination device. "Estimated" values come from the last complete passes, not from scans.
public struct StorageSummary: Sendable, Hashable {
    public var capacity: Int64
    public var free: Int64
    /// Space taken by the copies managed by Mirror (estimate, rounded to the device's allocation unit).
    public var managedEstimate: Int64
    /// Everything else on the device (capacity − free − managed, never negative).
    public var otherEstimate: Int64
    /// Size of the monitored sources on the Mac (logical, last complete pass or estimate).
    public var sourcesBytes: Int64
    /// Extra space still needed by copies not yet complete (estimate).
    public var pendingEstimate: Int64
    /// First copies not yet complete, by folder: bytes already written and size of the source (estimates).
    public var firstCopies: [UUID: FirstCopyProgress] = [:]

    public struct FirstCopyProgress: Sendable, Hashable {
        public var copied: Int64
        public var total: Int64
        public init(copied: Int64, total: Int64) {
            self.copied = copied
            self.total = total
        }
    }

    public init(capacity: Int64, free: Int64, managedEstimate: Int64, otherEstimate: Int64, sourcesBytes: Int64, pendingEstimate: Int64) {
        self.capacity = capacity
        self.free = free
        self.managedEstimate = managedEstimate
        self.otherEstimate = otherEstimate
        self.sourcesBytes = sourcesBytes
        self.pendingEstimate = pendingEstimate
    }

    /// Free space expected once the pending copies finish (estimate; negative = not enough space).
    public var freeAfterEstimate: Int64 { free - pendingEstimate }
}

/// What changing a folder's destination would do.
public struct DestinationChangePlan: Sendable, Hashable {
    public var plan: DestinationPlan
    /// Where the current copy is; it stays there, untouched.
    public var oldDisplayPath: String
    /// The current copy can be reused for the new place without copying again (same APFS device).
    public var canReuseCopy: Bool
    /// Size of the source (last complete pass), for the space check.
    public var sourceBytes: Int64
    public var freeBytes: Int64?

    public init(plan: DestinationPlan, oldDisplayPath: String, canReuseCopy: Bool, sourceBytes: Int64, freeBytes: Int64?) {
        self.plan = plan
        self.oldDisplayPath = oldDisplayPath
        self.canReuseCopy = canReuseCopy
        self.sourceBytes = sourceBytes
        self.freeBytes = freeBytes
    }
}
