import DiskArbitration
import Foundation

/// Reads volume information from Foundation resource values and statfs(2).
public enum VolumeInspector {
    static let keys: [URLResourceKey] = [
        .volumeNameKey, .volumeLocalizedNameKey, .volumeUUIDStringKey, .volumeTotalCapacityKey,
        .volumeAvailableCapacityKey, .volumeLocalizedFormatDescriptionKey, .volumeIsReadOnlyKey,
        .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeSupportsCaseSensitiveNamesKey,
        .volumeIsLocalKey, .volumeIsRootFileSystemKey, .volumeIsBrowsableKey,
    ]

    /// Information about the volume mounted at `path` (must be the mount point).
    public static func inspect(path: String) -> VolumeInfo? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let mountPoint = withUnsafeBytes(of: &fs.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let fsType = withUnsafeBytes(of: &fs.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        var st = stat()
        guard stat(mountPoint, &st) == 0 else { return nil }

        let url = URL(fileURLWithPath: mountPoint, isDirectory: true)
        let v = try? url.resourceValues(forKeys: Set(keys))
        let total = Int64(v?.volumeTotalCapacity ?? Int(Int64(fs.f_blocks) * Int64(fs.f_bsize)))
        let available = Int64(v?.volumeAvailableCapacity ?? Int(Int64(fs.f_bavail) * Int64(fs.f_bsize)))
        let isRemovable = (v?.volumeIsRemovable ?? false) || (v?.volumeIsEjectable ?? false)
        var info = VolumeInfo(
            path: mountPoint,
            name: v?.volumeLocalizedName ?? v?.volumeName ?? (mountPoint as NSString).lastPathComponent,
            uuid: v?.volumeUUIDString,
            totalCapacity: total,
            availableCapacity: available,
            fileSystemType: fsType,
            fileSystemDescription: v?.volumeLocalizedFormatDescription ?? fsType.uppercased(),
            isReadOnly: (fs.f_flags & UInt32(MNT_RDONLY)) != 0 || (v?.volumeIsReadOnly ?? false),
            isInternal: v?.volumeIsInternal ?? false,
            isRemovable: isRemovable,
            isCaseSensitive: v?.volumeSupportsCaseSensitiveNames ?? false,
            deviceID: Int32(st.st_dev))
        if fs.f_bsize > 0 { info.allocationUnit = Int64(fs.f_bsize) }
        return info
    }

    /// External (non-system) local volumes that can be chosen as a destination.
    public static func externalVolumes() -> [VolumeInfo] {
        var rootDev = stat()
        _ = stat("/", &rootDev)
        // Mounted file systems from the kernel's table without waiting on any of them (MNT_NOWAIT), and
        // non-local ones (network shares, which can hang for minutes) dropped before any query touches them.
        let session = DASessionCreate(kCFAllocatorDefault)
        return localMountPoints().compactMap { path -> VolumeInfo? in
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard path.hasPrefix("/Volumes/") else { return nil }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            if v.volumeIsRootFileSystem == true { return nil }
            if v.volumeIsLocal == false { return nil } // network shares are out of scope
            guard var info = inspect(path: path), info.path == path else { return nil }
            if info.deviceID == Int32(rootDev.st_dev) { return nil }
            // Internal APFS volumes (Preboot, Data, …) are hidden; internal secondary partitions are excluded.
            if info.isInternal { return nil }
            if let session, let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
               let description = DADiskCopyDescription(disk) as? [String: Any] {
                info.isDiskImage = description[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image"
                    || description[kDADiskDescriptionDeviceProtocolKey as String] as? String == "Disk Image"
            }
            return info
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Mount points of local, browsable file systems.
    static func localMountPoints() -> [String] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        let zero = statfs()
        var buf = Array(repeating: zero, count: Int(count) + 8)
        let bytes = Int32(buf.count * MemoryLayout.size(ofValue: zero))
        let n = buf.withUnsafeMutableBufferPointer { getfsstat($0.baseAddress, bytes, MNT_NOWAIT) }
        guard n > 0 else { return [] }
        return buf.prefix(Int(n)).compactMap { fs in
            var fs = fs
            guard fs.f_flags & UInt32(MNT_LOCAL) != 0, fs.f_flags & UInt32(MNT_DONTBROWSE) == 0 else { return nil }
            return withUnsafeBytes(of: &fs.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        }
    }
}
