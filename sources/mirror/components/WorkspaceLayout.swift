import SwiftUI

enum WorkspaceLayout {
    static let inset: CGFloat = 28
    static let top: CGFloat = 22
    static let width: CGFloat = 920
    static let section: CGFloat = 22
    static let panelInset: CGFloat = 24
    static let rowInsets = EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset)
}

struct WorkspaceHeading: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WorkspaceEmptyState: View {
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func workspaceColumn() -> some View {
        frame(maxWidth: WorkspaceLayout.width, alignment: .leading)
            .padding(.horizontal, WorkspaceLayout.inset)
            .padding(.top, WorkspaceLayout.top)
            .padding(.bottom, WorkspaceLayout.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum MirrorPalette {
    static let canvas = adaptive(light: 0xF7F8FA, dark: 0x111214)
    static let sidebar = adaptive(light: 0xEDF0F4, dark: 0x17181B)
    static let surface = adaptive(light: 0xE8ECF2, dark: 0x26272D)
    static let accent = adaptive(light: 0x315CC7, dark: 0x7198FF)
    static let brand = adaptive(light: 0x254CAA, dark: 0xA9BFFF)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1
            )
        })
    }
}

struct MirrorPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(isEnabled ? (colorScheme == .dark ? Color.black : Color.white) : Color.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(isEnabled ? MirrorPalette.accent : MirrorPalette.surface,
                        in: RoundedRectangle(cornerRadius: 7))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}
