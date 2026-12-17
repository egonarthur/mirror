import Foundation

/// Read-only preview for the folder list. Runs on demand, independently of synchronization.
public struct SourcePreview: Sendable {
    public let paths: [String]
    public let limited: Bool
    public let incomplete: Bool

    public static func load(path: String, exclusions: [String]) throws -> SourcePreview {
        let root = try TreeScanner.list(path, side: .source)
        let matcher = ExclusionMatcher(exclusions)
        var paths: [String] = []
        var remaining = 2_000
        var limited = false
        var incomplete = false

        func visit(_ listing: DirListing, relative: String, depth: Int) throws {
            incomplete = incomplete || !listing.complete
            for entry in listing.entries.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                try Task.checkCancellation()
                guard remaining > 0, paths.count < 250 else { limited = true; return }
                remaining -= 1
                let child = RelPath.join(relative, entry.name)
                let directory = entry.kind == .directory
                guard !matcher.isExcluded(relativePath: child, name: entry.name, isDirectory: directory),
                      entry.kind != .other else { continue }
                if directory {
                    guard entry.device == root.device, !entry.isDataless else { continue }
                    guard depth < 20 else { limited = true; continue }
                    let nested: DirListing
                    do { nested = try TreeScanner.list(path + "/" + child, side: .source) }
                    catch { incomplete = true; continue }
                    guard nested.device == root.device else { continue }
                    try visit(nested, relative: child, depth: depth + 1)
                } else {
                    paths.append(child)
                }
            }
        }

        try visit(root, relative: "", depth: 0)
        return SourcePreview(paths: paths, limited: limited, incomplete: incomplete)
    }
}
