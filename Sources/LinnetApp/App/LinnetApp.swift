import LinnetCore
import SwiftUI

@main
struct LinnetApp: App {
    @StateObject private var model = AppModel(opens: true)

    init() {
        InterfaceLanguage.start()
        UnnamedPlaces.use { OutingRegions.area($0, $1) }
    }

    var body: some Scene {
        // Without a name SwiftUI calls the window after the type of its content, which holds an address that differs at every
        // launch, and each launch left another saved frame in the preferences.
        WindowGroup(id: "main") {
            RootView()
                .environmentObject(model)
                .atlasInterfaceTypesetting()
                .atlasWindowMinimum(model.setup == nil ? CGSize(width: 980, height: 640) : SetupMetrics.window)
                .onAppear { AtlasMenuTitles.start(); SparkleUpdates.startIfAllowed() }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1280, height: 820)
        .commands { AtlasCommands(model: model) }

    }
}

/// The window's smallest size, given without measuring the page for it. A `frame(minWidth:minHeight:)` here made the
/// window lay the whole page out a second time, at the minimum size, on every frame of a resize.
private struct AtlasWindowMinimum: Layout {
    let size: CGSize
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: max(size.width, proposal.width ?? size.width), height: max(size.height, proposal.height ?? size.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size)) }
    }
}

private extension View {
    func atlasWindowMinimum(_ size: CGSize) -> some View {
        AtlasWindowMinimum(size: size) { self }
    }
}
