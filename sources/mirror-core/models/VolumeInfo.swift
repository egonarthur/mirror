import Foundation

/// Snapshot of a mounted volume, as shown to the user and used for identity checks.
public struct VolumeInfo: Sendable, Hashable, Identifiable {
    public var id: String { uuid ?? path }
    public var path: String
    public var name: String
    public var uuid: String?
    public var totalCapacity: Int64
    public var availableCapacity: Int64
    /// Kernel file system type: "apfs", "hfs", "exfat", "msdos", …
    public var fileSystemType: String
    /// Human description ("APFS", "ExFAT", "MS-DOS (FAT32)").
    public var fileSystemDescription: String
    public var isDiskImage: Bool = false
    public var isReadOnly: Bool
    public var isInternal: Bool
    public var isRemovable: Bool
    public var isCaseSensitive: Bool
    public var deviceID: Int32
    /// Allocation unit (cluster) of the file system: every file takes at least this much space (1.6.1).
    public var allocationUnit: Int64 = 4096

    public init(path: String, name: String, uuid: String?, totalCapacity: Int64, availableCapacity: Int64,
                fileSystemType: String, fileSystemDescription: String, isReadOnly: Bool, isInternal: Bool,
                isRemovable: Bool, isCaseSensitive: Bool, deviceID: Int32) {
        self.path = path
        self.name = name
        self.uuid = uuid
        self.totalCapacity = totalCapacity
        self.availableCapacity = availableCapacity
        self.fileSystemType = fileSystemType
        self.fileSystemDescription = fileSystemDescription
        self.isReadOnly = isReadOnly
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isCaseSensitive = isCaseSensitive
        self.deviceID = deviceID
    }

    public var usedCapacity: Int64 { max(0, totalCapacity - availableCapacity) }

    public var capabilities: FileSystemCapabilities { FileSystemCapabilities(type: fileSystemType, caseSensitive: isCaseSensitive) }
}

/// What the destination file system can represent. Drives planning decisions.
public struct FileSystemCapabilities: Sendable, Hashable {
    public var type: String
    public var caseSensitive: Bool
    /// Extended attributes stored natively (otherwise macOS writes `._name` AppleDouble files).
    public var nativeXattrs: Bool
    /// POSIX permission bits are meaningful.
    public var supportsPermissions: Bool
    /// Largest file the format can hold, if limited.
    public var maxFileSize: Int64?
    /// Modification-time resolution, in nanoseconds.
    public var mtimeGranularityNs: Int64

    public init(type: String, caseSensitive: Bool) {
        self.type = type
        self.caseSensitive = caseSensitive
        switch type {
        case "apfs":
            nativeXattrs = true; supportsPermissions = true; maxFileSize = nil; mtimeGranularityNs = 1_000
        case "hfs":
            nativeXattrs = true; supportsPermissions = true; maxFileSize = nil; mtimeGranularityNs = 1_000_000_000
        case "exfat":
            nativeXattrs = false; supportsPermissions = false; maxFileSize = nil; mtimeGranularityNs = 10_000_000
        case "msdos":
            nativeXattrs = false; supportsPermissions = false; maxFileSize = 4_294_967_295; mtimeGranularityNs = 2_000_000_000
        default:
            nativeXattrs = false; supportsPermissions = false; maxFileSize = nil; mtimeGranularityNs = 2_000_000_000
        }
    }

    /// Short user-facing note about format limitations.
    public var limitationNote: String? {
        switch type {
        case "msdos": return "FAT32 não aceita arquivos maiores que 4 GB e não preserva permissões."
        case "exfat": return "exFAT não preserva permissões; metadados estendidos ficam em arquivos ocultos \"._\"."
        case "hfs": return "HFS+ registra datas com precisão de 1 segundo."
        default: return nil
        }
    }
}
