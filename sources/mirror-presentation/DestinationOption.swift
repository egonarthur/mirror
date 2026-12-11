import Foundation
import MirrorCore

/// Where to put copies: the Mirror folder (recommended), the device root, or a folder chosen by the user.
public enum DestinationOption: Hashable, Sendable {
    case mirror, root, custom(String), newFolder(String), flatRoot

    public init(base: String, rootName: String) {
        self = base == rootName ? .mirror : base.isEmpty ? .root : .custom(base)
    }

    public func base(rootName: String) -> String {
        switch self {
        case .mirror: return rootName
        case .root: return ""
        case .custom(let rel), .newFolder(let rel): return rel
        case .flatRoot: return ""
        }
    }

    public var isCustom: Bool { if case .custom = self { return true }; return false }

    /// The only translation from what the user picked to what the service plans and writes.
    public func choice(rootName: String, direct: Bool) -> DestinationChoice {
        switch self {
        case .flatRoot:
            return DestinationChoice(base: "", contentsAtVolumeRoot: true)
        case .newFolder(let name):
            return DestinationChoice(base: name.trimmingCharacters(in: .whitespacesAndNewlines), direct: true, createFolder: true)
        case .mirror, .root, .custom:
            return DestinationChoice(base: base(rootName: rootName), direct: direct && isCustom)
        }
    }

    /// Starting option: a new folder named after the source when the device default is the Mirror folder,
    /// otherwise the device's default folder. `sourceName` nil (several sources) never proposes a single new folder.
    public static func initial(defaultFolder: String?, rootName: String, sourceName: String?) -> DestinationOption {
        if let sourceName, defaultFolder == rootName { return .newFolder(sourceName) }
        return DestinationOption(base: defaultFolder ?? rootName, rootName: rootName)
    }
}
