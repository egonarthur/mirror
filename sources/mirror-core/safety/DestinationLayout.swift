import Foundation

/// Pure rules for where a folder may be mirrored on the device (1.0.5). Paths are relative to the volume root.
///
/// A managed folder is exactly one directory; the app creates, updates, moves and deletes only inside it.
/// It can never be the root of the device, the Mirror folder itself (which holds the device's identity),
/// anything inside `.mirror`, a hidden or system folder, or overlap another association's folder.
public enum DestinationLayout {
    /// Folders the system keeps at the root of volumes (macOS, Windows): never a destination.
    static let systemNames: Set<String> = ["system volume information", "$recycle.bin", "recycler", "lost+found"]

    /// Joins non-empty components with "/". Returns nil for "." or ".." components.
    public static func normalize(_ rel: String) -> String? {
        var parts: [String] = []
        for c in rel.split(separator: "/", omittingEmptySubsequences: true).map(String.init) {
            if c == "." || c == ".." { return nil }
            parts.append(c)
        }
        return parts.joined(separator: "/")
    }

    public static func join(_ base: String, _ name: String) -> String { base.isEmpty ? name : base + "/" + name }

    /// Comparison key: Unicode-normalized and case-folded per component (APFS, HFS+ and exFAT on macOS are
    /// normalization-insensitive; case is folded even on case-sensitive volumes, to stay conservative).
    public static func key(_ rel: String) -> String {
        rel.split(separator: "/").map { NameFolding.key(String($0), caseSensitive: false) }.joined(separator: "/")
    }

    /// Same directory, or one inside the other.
    public static func overlaps(_ a: String, _ b: String) -> Bool {
        let ka = key(a), kb = key(b)
        if ka.isEmpty || kb.isEmpty { return true }
        return ka == kb || ka.hasPrefix(kb + "/") || kb.hasPrefix(ka + "/")
    }

    /// Why `name` cannot be a folder name on a file system of type `fsType` (nil = acceptable).
    public static func nameProblem(_ name: String, fsType: String) -> String? {
        if name.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains("\u{0}") {
            return "Nome de pasta inválido."
        }
        if name.utf8.count > 255 { return "O nome da pasta é longo demais." }
        if fsType == "exfat" || fsType == "msdos" {
            let forbidden = CharacterSet(charactersIn: "\"*:<>?\\|").union(.controlCharacters)
            if name.unicodeScalars.contains(where: { forbidden.contains($0) }) {
                return "O nome \"\(name)\" tem caracteres que o formato do dispositivo não aceita (\" * : < > ? \\ |)."
            }
            if name.hasSuffix(" ") || name.hasSuffix(".") { return "O formato do dispositivo não aceita nomes terminados em espaço ou ponto." }
        }
        return nil
    }

    /// Why `rel` cannot be a managed folder at all (nil = acceptable). `rootName` is the Mirror folder.
    public static func reservedProblem(_ rel: String, rootName: String, fsType: String) -> String? {
        guard let n = normalize(rel), !n.isEmpty else {
            return "O espelhamento não pode ocupar a raiz inteira do dispositivo. Escolha ou crie uma pasta."
        }
        let parts = n.split(separator: "/").map(String.init)
        for (i, c) in parts.enumerated() {
            if let p = nameProblem(c, fsType: fsType) { return p }
            if c.hasPrefix(".") { return "Pastas ocultas não podem ser usadas como destino." }
            if i == 0, systemNames.contains(c.lowercased()) { return "Essa pasta pertence ao sistema e não pode ser usada como destino." }
        }
        if key(n) == key(rootName) {
            return "A pasta \(rootName) guarda a identificação do dispositivo e não pode receber o espelhamento diretamente. Use uma pasta dentro dela."
        }
        return nil
    }

    /// Why `rel` conflicts with one of `others` (name, relative destination), or nil.
    public static func conflict(_ rel: String, with others: [(name: String, rel: String)]) -> String? {
        for o in others where overlaps(rel, o.rel) {
            if key(rel) == key(o.rel) { return "Esse destino já é usado por \(o.name)." }
            if key(rel).hasPrefix(key(o.rel) + "/") { return "Esse destino fica dentro da pasta espelhada de \(o.name)." }
            return "Esse destino contém a pasta espelhada de \(o.name)."
        }
        return nil
    }
}
