import Foundation

public enum DestinationProblem: Sendable, Hashable {
    /// Right volume, but the mirror area (and its marker) is gone. Needs consent to recreate.
    case markerMissing
    /// The volume holds a mirror created by another installation (different token).
    case foreignMirror
    /// Mounted read-only.
    case readOnly
    /// Could not prove it is the same device (no UUID and capacity differs, or marker unreadable).
    case identityUncertain
    /// A call to a disk did not return in time (stuck in the system). Nothing is attempted until it does.
    case notResponding

    public var message: String {
        switch self {
        case .markerMissing: return "A pasta do espelho não foi encontrada neste dispositivo. Confirme para criá-la novamente."
        case .foreignMirror: return "Este dispositivo contém um espelho de outra instalação do Mirror. Nada foi alterado."
        case .readOnly: return "O dispositivo está protegido contra gravação."
        case .identityUncertain: return "Não foi possível confirmar a identidade do dispositivo. Nenhuma alteração foi feita."
        case .notResponding: return "Um disco conectado ao Mac não está respondendo. A sincronização será retomada automaticamente quando ele voltar a responder."
        }
    }
}

public enum DestinationValidation: Sendable {
    case ready(DestinationContext, VolumeInfo)
    case notConnected
    case problem(DestinationProblem, VolumeInfo)
}

public struct DestinationSetupError: Error, Sendable, CustomStringConvertible {
    public var message: String
    public var description: String { message }
}

/// Decides whether a mounted volume is *the* configured destination. Name and mount path never count.
public enum DestinationValidator {
    public static func markerPath(volumePath: String, rootName: String) -> String {
        volumePath + "/" + rootName + "/" + DestinationGuard.internalDirName + "/volume.json"
    }

    public static func readMarker(volumePath: String, rootName: String) -> VolumeMarker? {
        let path = markerPath(volumePath: volumePath, rootName: rootName)
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let m = try? dec.decode(VolumeMarker.self, from: data), m.app == "Mirror" else { return nil }
        return m
    }

    public static func validate(_ config: DestinationConfig, among volumes: [VolumeInfo]) -> DestinationValidation {
        let candidate: VolumeInfo?
        if let uuid = config.volumeUUID {
            candidate = volumes.first { $0.uuid == uuid }
        } else {
            // No UUID on this format: the random token stored on the device plus capacity must match.
            candidate = volumes.first {
                $0.uuid == nil && $0.totalCapacity == config.totalCapacity
                    && readMarker(volumePath: $0.path, rootName: config.rootName)?.token == config.token
            }
        }
        guard let volume = candidate else { return .notConnected }
        if volume.isReadOnly { return .problem(.readOnly, volume) }

        let rootPath = volume.path + "/" + config.rootName
        var st = stat()
        guard lstat(rootPath, &st) == 0 else { return .problem(.markerMissing, volume) }
        guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_dev == volume.deviceID else { return .problem(.identityUncertain, volume) }
        guard let marker = readMarker(volumePath: volume.path, rootName: config.rootName) else {
            let markerExists = FileManager.default.fileExists(atPath: markerPath(volumePath: volume.path, rootName: config.rootName))
            return .problem(markerExists ? .identityUncertain : .markerMissing, volume)
        }
        guard marker.token == config.token else { return .problem(.foreignMirror, volume) }
        guard let real = DestinationGuard.realPath(rootPath) else { return .problem(.identityUncertain, volume) }
        let ctx = DestinationContext(volumePath: volume.path, rootPath: real, deviceID: volume.deviceID, caps: volume.capabilities,
                                     markerToken: marker.token)
        // Recreate the internal tmp directory if a user deleted it.
        _ = mkdir(ctx.internalDirectory, 0o755)
        _ = mkdir(ctx.temporaryDirectory, 0o755)
        guard (try? DestinationGuard.verifyDirectory(ctx.temporaryDirectory, ctx)) != nil else { return .problem(.identityUncertain, volume) }
        return .ready(ctx, volume)
    }

    /// Prepares a volume chosen by the user. Creates `<volume>/Mirror` (or `Mirror 2`, … if a foreign
    /// folder named "Mirror" exists) and the marker. Reuses an existing Mirror marker found on the device.
    /// Never deletes or modifies anything else on the device.
    public static func prepare(volume: VolumeInfo, reuseToken: UUID? = nil) throws -> (DestinationConfig, VolumeMarker) {
        guard !volume.isReadOnly else { throw DestinationSetupError(message: "O dispositivo está protegido contra gravação.") }
        guard let current = VolumeInspector.inspect(path: volume.path), current.path == volume.path,
              current.deviceID == volume.deviceID else {
            throw DestinationSetupError(message: "O dispositivo não está mais conectado.")
        }

        var rootName = "Mirror"
        var existingMarker: VolumeMarker?
        for i in 1...50 {
            let name = i == 1 ? "Mirror" : "Mirror \(i)"
            let path = volume.path + "/" + name
            var st = stat()
            if lstat(path, &st) != 0 { rootName = name; break }
            if (st.st_mode & S_IFMT) == S_IFDIR, let m = readMarker(volumePath: volume.path, rootName: name) {
                rootName = name; existingMarker = m; break
            }
            if i == 50 { throw DestinationSetupError(message: "Não foi possível criar a pasta do espelho no dispositivo.") }
        }

        let rootPath = volume.path + "/" + rootName
        for dir in [rootPath, rootPath + "/" + DestinationGuard.internalDirName, rootPath + "/" + DestinationGuard.internalDirName + "/tmp"] {
            if mkdir(dir, 0o755) != 0 && errno != EEXIST {
                throw DestinationSetupError(message: "Não foi possível criar a pasta do espelho no dispositivo (\(String(cString: strerror(errno)))).")
            }
            var st = stat()
            guard lstat(dir, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_dev == volume.deviceID else {
                throw DestinationSetupError(message: "A pasta do espelho não pôde ser verificada no dispositivo.")
            }
        }
        // Hide the internal folder in Finder.
        _ = lchflags(rootPath + "/" + DestinationGuard.internalDirName, UInt32(UF_HIDDEN))

        let marker = existingMarker ?? VolumeMarker(token: reuseToken ?? UUID())
        guard let real = DestinationGuard.realPath(rootPath) else { throw DestinationSetupError(message: "Caminho do espelho inválido.") }
        let ctx = DestinationContext(volumePath: volume.path, rootPath: real, deviceID: volume.deviceID, caps: volume.capabilities)
        try writeMarker(marker, ctx: ctx)
        let config = DestinationConfig(volumeUUID: volume.uuid, token: marker.token, volumeName: volume.name,
                                       totalCapacity: volume.totalCapacity, fileSystem: volume.fileSystemType, rootName: rootName)
        return (config, marker)
    }

    /// Atomically writes the marker inside the managed root.
    public static func writeMarker(_ marker: VolumeMarker, ctx: DestinationContext) throws {
        try DestinationGuard.verifyDirectory(ctx.internalDirectory, ctx)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(marker)
        // Next to the marker, not in tmp/: the temporary-file cleanup of a sync pass must never race with it.
        let tmp = ctx.internalDirectory + "/volume.json.partial"
        let final = ctx.internalDirectory + "/volume.json"
        guard FileManager.default.createFile(atPath: tmp, contents: data) else {
            throw DestinationSetupError(message: "Não foi possível gravar o marcador no dispositivo.")
        }
        let fd = open(tmp, O_RDONLY)
        if fd >= 0 { _ = fcntl(fd, F_FULLFSYNC); close(fd) }
        guard rename(tmp, final) == 0 else {
            unlink(tmp)
            throw DestinationSetupError(message: "Não foi possível gravar o marcador no dispositivo.")
        }
    }
}
