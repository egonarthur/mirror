import Foundation

/// User-defined exclusion patterns. Never applied silently: they come only from the user's configuration.
///
/// - `node_modules`  → any item named exactly so, at any depth
/// - `*.tmp`         → glob on the item name, at any depth
/// - `build/`        → trailing slash: directories only
/// - `src/cache`     → contains a slash: glob on the path relative to the folder root
///
/// Matching ignores case. Excluded items are neither copied nor deleted on the device.
public struct ExclusionMatcher: Sendable, Hashable {
    struct Pattern: Sendable, Hashable {
        var glob: String
        var directoryOnly: Bool
        var anchored: Bool
    }

    private let patterns: [Pattern]

    public init(_ raw: [String]) {
        patterns = raw.compactMap { line in
            var p = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty, !p.hasPrefix("#") else { return nil }
            var dirOnly = false
            if p.hasSuffix("/") { dirOnly = true; p.removeLast() }
            if p.hasPrefix("/") { p.removeFirst() }
            guard !p.isEmpty else { return nil }
            return Pattern(glob: p, directoryOnly: dirOnly, anchored: p.contains("/"))
        }
    }

    public var isEmpty: Bool { patterns.isEmpty }

    public func isExcluded(relativePath: String, name: String, isDirectory: Bool) -> Bool {
        for p in patterns {
            if p.directoryOnly && !isDirectory { continue }
            let subject = p.anchored ? relativePath : name
            let flags = p.anchored ? (FNM_PATHNAME | FNM_CASEFOLD) : FNM_CASEFOLD
            if fnmatch(p.glob, subject, flags) == 0 { return true }
        }
        return false
    }

    /// Whether a directory path lies inside an excluded directory (checks every ancestor).
    public func isInsideExcluded(_ rel: String) -> Bool {
        guard !isEmpty, !rel.isEmpty else { return false }
        var prefix = ""
        for part in rel.split(separator: "/") {
            prefix = RelPath.join(prefix, String(part))
            if isExcluded(relativePath: prefix, name: String(part), isDirectory: true) { return true }
        }
        return false
    }

    /// Validates a pattern typed by the user. Returns a pt-BR error, or nil when acceptable.
    public static func validate(_ pattern: String) -> String? {
        let p = pattern.trimmingCharacters(in: .whitespaces)
        if p.isEmpty { return "Digite um nome ou padrão." }
        if p == "*" || p == "/" || p == "**" || p == "*/" { return "Esse padrão excluiria a pasta inteira." }
        if p.contains("..") { return "O padrão não pode conter \"..\"." }
        return nil
    }

    /// Suggestions shown to the user (never applied automatically).
    public static let suggestions: [(pattern: String, label: String)] = [
        ("node_modules/", "Dependências de projetos JavaScript"),
        (".cache/", "Caches de ferramentas"),
        ("*.tmp", "Arquivos temporários"),
        (".git/", "Repositórios Git"),
        ("DerivedData/", "Compilações do Xcode"),
        (".venv/", "Ambientes Python"),
    ]
}

/// File-name comparison rules for the destination.
public enum NameFolding {
    /// Key under which two names are considered "the same file" on the destination.
    /// APFS, HFS+ and exFAT on macOS are normalization-insensitive; case-sensitivity depends on the volume.
    public static func key(_ name: String, caseSensitive: Bool) -> String {
        let n = name.precomposedStringWithCanonicalMapping
        return caseSensitive ? n : n.lowercased()
    }

    /// True when two names refer to the same item but differ in letter case
    /// (differences in Unicode normalization alone are not considered a rename).
    public static func differsOnlyInCase(_ a: String, _ b: String) -> Bool {
        a != b && a.lowercased() == b.lowercased()
    }
}
