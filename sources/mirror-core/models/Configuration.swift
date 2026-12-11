import Foundation

/// A source folder that is mirrored to the destination device.
public struct FolderMapping: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    /// Canonical absolute path (symlinks resolved) of the source folder.
    public var sourcePath: String
    /// Inode of the source root when it was added. Used to detect a folder that was
    /// deleted and replaced by a different one with the same path.
    public var sourceInode: UInt64
    /// Name of the folder on the device (last component of its destination).
    public var destinationName: String
    /// Destination relative to the volume root, e.g. "Backup Mac/Projetos" (1.0.5). Absent in configurations
    /// written by 1.0.4 and earlier: those folders live at `<rootName>/<destinationName>`, exactly as before.
    public var destinationPath: String?
    /// Identity of the managed folder on the device when the app created or adopted it ("inode:birthtime-ns").
    /// A folder found with another identity was replaced outside the app: nothing is changed in it (1.0.5).
    public var destinationStamp: String?
    /// Explicit opt-in: ownership is per top-level item, never the whole volume.
    public var mirrorsVolumeRoot: Bool?
    /// User-defined exclusion patterns (glob). See `ExclusionMatcher`.
    public var exclusions: [String]
    public var isPaused: Bool
    public var addedAt: Date
    /// The configured device changed and this folder was never authorized on the new one (1.0.6): nothing is
    /// copied there until the user chooses its destination on that device. Absent = authorized.
    public var awaitingAuthorization: Bool?

    public init(id: UUID = UUID(), sourcePath: String, sourceInode: UInt64, destinationName: String,
                exclusions: [String] = [], isPaused: Bool = false, addedAt: Date = Date()) {
        self.id = id
        self.sourcePath = sourcePath
        self.sourceInode = sourceInode
        self.destinationName = destinationName
        self.exclusions = exclusions
        self.isPaused = isPaused
        // Whole seconds: the configuration file stores ISO-8601 dates without fractions.
        self.addedAt = Date(timeIntervalSince1970: addedAt.timeIntervalSince1970.rounded(.down))
    }

    public var displayName: String { (sourcePath as NSString).lastPathComponent }
    /// Monitored and allowed to write to the current device.
    public var isActive: Bool { !isPaused && awaitingAuthorization != true }
    public var isAwaitingAuthorization: Bool { awaitingAuthorization == true }
    /// The destination as shown in messages: relative to the device for explicit destinations, the folder's name otherwise.
    public var relativeDestinationForDisplay: String { mirrorsVolumeRoot == true ? "Raiz do dispositivo" : destinationPath ?? destinationName }

    /// Destination of this folder relative to the volume root.
    public func relativeDestination(rootName: String) -> String {
        mirrorsVolumeRoot == true ? "" : destinationPath ?? (rootName + "/" + destinationName)
    }
}

/// The configured destination device. Identity = volume UUID + random token stored on the device.
public struct DestinationConfig: Codable, Sendable, Hashable {
    public var volumeUUID: String?
    public var token: UUID
    public var volumeName: String
    public var totalCapacity: Int64
    public var fileSystem: String
    /// Name of the Mirror folder at the top of the volume (normally "Mirror"). It holds the device's identity
    /// and temporary files (`.mirror/`) and is the default place for mirrored folders.
    public var rootName: String
    /// Where new folders are mirrored by default, relative to the volume root ("" = root of the device).
    /// Absent (1.0.4 and earlier, or never changed) = inside `rootName` (1.0.5).
    public var defaultFolder: String?

    /// Default parent for new folders, relative to the volume root.
    public var defaultBase: String { defaultFolder ?? rootName }

    public init(volumeUUID: String?, token: UUID, volumeName: String, totalCapacity: Int64,
                fileSystem: String, rootName: String) {
        self.volumeUUID = volumeUUID
        self.token = token
        self.volumeName = volumeName
        self.totalCapacity = totalCapacity
        self.fileSystem = fileSystem
        self.rootName = rootName
    }
}

/// Barrier against abnormal, large-scale deletions.
public struct MassDeletionPolicy: Codable, Sendable, Hashable {
    public var enabled: Bool
    /// Hold deletions above this many files in one job.
    public var maxFiles: Int
    /// Hold deletions above this fraction of the folder's mirrored files…
    public var maxFraction: Double
    /// …when the mirror has at least this many files.
    public var minimumMirrorSize: Int

    public init(enabled: Bool = true, maxFiles: Int = 1000, maxFraction: Double = 0.5, minimumMirrorSize: Int = 20) {
        self.enabled = enabled
        self.maxFiles = maxFiles
        self.maxFraction = maxFraction
        self.minimumMirrorSize = minimumMirrorSize
    }

    public static let `default` = MassDeletionPolicy()

    /// Returns true if `count` deletions out of a mirror of `mirrorFileCount` files must be held for confirmation.
    public func requiresConfirmation(deleting count: Int, mirrorFileCount: Int) -> Bool {
        guard enabled, count > 0 else { return false }
        if count > maxFiles { return true }
        if mirrorFileCount >= minimumMirrorSize, Double(count) > maxFraction * Double(mirrorFileCount) { return true }
        return false
    }
}

public struct AppConfig: Codable, Sendable, Hashable {
    public static let currentVersion = 1
    public var version: Int
    public var destination: DestinationConfig?
    public var folders: [FolderMapping]
    public var massDeletion: MassDeletionPolicy
    /// Folders whose configuration could not be trusted (restored from the backup): every deletion in their
    /// mirror waits for confirmation until a full pass needs no deletion or the user confirms. Absent in
    /// files written by earlier versions.
    public var foldersUnderReview: [UUID]?

    public init(version: Int = AppConfig.currentVersion, destination: DestinationConfig? = nil,
                folders: [FolderMapping] = [], massDeletion: MassDeletionPolicy = .default) {
        self.version = version
        self.destination = destination
        self.folders = folders
        self.massDeletion = massDeletion
    }
}

/// Marker file stored on the device at `<root>/.mirror/volume.json`.
public struct VolumeMarker: Codable, Sendable, Hashable {
    public struct Folder: Codable, Sendable, Hashable {
        public var id: UUID
        public var destinationName: String
        public var sourcePath: String
        /// Destination relative to the volume root (1.0.5). Absent = `<rootName>/<destinationName>`.
        public var destinationPath: String?
        /// Identity of the folder's directory on this device (1.0.5), so that a configuration moved to another
        /// device and back still recognizes it.
        public var destinationStamp: String?
        public var mirrorsVolumeRoot: Bool?

        public init(id: UUID, destinationName: String, sourcePath: String, destinationPath: String? = nil, destinationStamp: String? = nil, mirrorsVolumeRoot: Bool? = nil) {
            self.id = id
            self.destinationName = destinationName
            self.sourcePath = sourcePath
            self.destinationPath = destinationPath
            self.destinationStamp = destinationStamp
            self.mirrorsVolumeRoot = mirrorsVolumeRoot
        }

        public func relativeDestination(rootName: String) -> String { mirrorsVolumeRoot == true ? "" : destinationPath ?? (rootName + "/" + destinationName) }
    }
    public var app: String
    public var formatVersion: Int
    public var token: UUID
    public var createdAt: Date
    public var folders: [Folder]

    public init(token: UUID, createdAt: Date = Date(), folders: [Folder] = []) {
        self.app = "Mirror"
        self.formatVersion = 1
        self.token = token
        self.createdAt = createdAt
        self.folders = folders
    }
}
