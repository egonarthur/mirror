import SwiftUI

/// Save only a relative position in memory. A link to a specific folder takes precedence.
struct PageScroll<Content: View>: View {
    @Environment(AppModel.self) private var model
    let section: AppSection
    @ViewBuilder var content: Content
    @State private var restored = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content
                    .id(section)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        guard let viewport = geometry.bounds(of: .scrollView) else { return 0 }
                        let distance = geometry.size.height - viewport.height
                        return distance > 0 ? min(1, max(0, viewport.minY / distance)) : 0
                    } action: { fraction in
                        if restored { model.scrollPositions[section] = fraction }
                    }
            }
            .onAppear {
                if section == .folders, let id = model.revealFolder {
                    model.revealFolder = nil
                    proxy.scrollTo(id, anchor: .center)
                } else if let y = model.scrollPositions[section], y > 0 {
                    proxy.scrollTo(section, anchor: UnitPoint(x: 0, y: y))
                }
                restored = true
            }
        }
    }
}
