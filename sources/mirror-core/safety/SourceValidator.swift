import Foundation

/// Validates a folder chosen by the user before it becomes a mirrored source.
public enum SourceValidator {
    public struct Accepted: Sendable, Hashable {
        public var canonicalPath: String
        public var inode: UInt64
    }

    static let systemPrefixes = ["/System", "/Library", "/usr", "/bin", "/sbin", "/private", "/Applications", "/opt", "/cores", "/dev", "/Volumes"]

    public static func validate(path rawPath: String, existing: [FolderMapping], destinationDevice: Int32?) -> Result<Accepted, ValidationError> {
        guard let path = DestinationGuard.realPath(rawPath) else { return .failure(.init("A pasta não está acessível.")) }
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return .failure(.init("O item escolhido não é uma pasta.")) }
        if path == "/" { return .failure(.init("Não é possível espelhar o disco inteiro. Escolha pastas específicas.")) }

        var fs = statfs()
        if statfs(path, &fs) == 0 {
            let mnt = withUnsafeBytes(of: &fs.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if mnt == path { return .failure(.init("Não é possível espelhar um volume inteiro. Escolha pastas dentro dele.")) }
        }
        // Folders on external volumes are allowed; system folders are not.
        let isOnExternal = path.hasPrefix("/Volumes/")
        if !isOnExternal, systemPrefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }), !path.hasPrefix("/private/tmp/"), !path.hasPrefix("/private/var/folders/") {
            return .failure(.init("Pastas do sistema não podem ser espelhadas."))
        }
        if let dev = destinationDevice, st.st_dev == dev {
            return .failure(.init("A pasta está no próprio dispositivo de destino."))
        }
        for m in existing {
            if m.sourcePath == path { return .failure(.init("Esta pasta já está sendo espelhada.")) }
            if path.hasPrefix(m.sourcePath + "/") { return .failure(.init("Esta pasta já está incluída em \"\(m.displayName)\".")) }
            if m.sourcePath.hasPrefix(path + "/") { return .failure(.init("Esta pasta contém \"\(m.displayName)\", que já é espelhada. Remova-a primeiro.")) }
        }
        guard access(path, R_OK | X_OK) == 0 else {
            return .failure(.init("Sem permissão para ler esta pasta. Verifique em Ajustes do Sistema › Privacidade e Segurança."))
        }
        return .success(Accepted(canonicalPath: path, inode: UInt64(st.st_ino)))
    }

    /// A destination directory name that does not collide (case-insensitively) with existing ones.
    public static func uniqueDestinationName(for path: String, taken: [String]) -> String {
        var base = (path as NSString).lastPathComponent
        if base.isEmpty || base.hasPrefix(".") { base = "Pasta" + base }
        let lowered = Set(taken.map { $0.lowercased() })
        if !lowered.contains(base.lowercased()) { return base }
        var i = 2
        while lowered.contains("\(base) (\(i))".lowercased()) { i += 1 }
        return "\(base) (\(i))"
    }

    public struct ValidationError: Error, Sendable, Hashable {
        public var message: String
        init(_ m: String) { message = m }
    }
}
