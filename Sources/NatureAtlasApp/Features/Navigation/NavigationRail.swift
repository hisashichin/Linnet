import NatureAtlasCore
import AppKit
import SwiftUI

struct NavigationRail: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasChromeBreadth) private var chromeBreadth
    @Environment(\.atlasOpenSettings) private var openSettings

    private var locked: Bool { (model.isBusy && !model.isEnrichingAfterImport) || model.photoEditorSelection != nil || model.isMaintenancePresented }

    var body: some View {
        VStack(spacing: 0) {
            // No app icon at the top: it was the heaviest thing in the rail, did nothing, and the Dock and window already
            // say which app this is. The pages begin right under the window's buttons.
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    // Three groups, as Lightroom divides its rail: home; outings, atlas, photos, statistics; tidying.
                    destinations(AtlasDestination.home)
                    Divider().frame(width: 28).padding(.vertical, 8).accessibilityHidden(true)
                    destinations(AtlasDestination.browsing)
                    Divider().frame(width: 28).padding(.vertical, 8).accessibilityHidden(true)
                    destinations(AtlasDestination.secondary)
                }
                // No top inset: the first page's plate lines up with the content panel's top edge.
                .frame(maxWidth: .infinity)
                .offset(x: AtlasShellStyle.windowEdgeHighlight / 2)
            }
            .scrollIndicators(.hidden)
            // Scrolls only when the window is too short for the pages; otherwise the icons stay put under the trackpad.
            .scrollBounceBehavior(.basedOnSize)
            .disabled(locked)

            // Above the gear, only while something runs behind the pages, 4 apart like the pages above. It stays
            // usable while the rest is locked (the taxonomy filled in after an import is one of the things it lists).
            VStack(spacing: 4) {
                BackgroundActivityButton(activity: model.backgroundActivity)
                UpdateButton(updates: .shared)
                Button { openSettings() } label: {
                    Image("NavSettings").renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 20, height: 20).frame(width: AtlasShellStyle.navigationTargetSize, height: AtlasShellStyle.navigationTargetSize).contentShape(.rect)
                }
                .buttonStyle(AtlasButtonStyle(rail: true))
                .atlasTooltip(L("设置"), edge: .right).accessibilityLabel(L("设置"))
                .accessibilityIdentifier("nav.settings")
                .disabled(locked)
            }
            .padding(.vertical, 10)
            .offset(x: AtlasShellStyle.windowEdgeHighlight / 2)
        }
        .frame(width: chromeBreadth)
        .frame(maxHeight: .infinity)
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("主导航"))
        .accessibilityIdentifier("navigation.rail")
    }

    private func destinations(_ items: [AtlasDestination]) -> some View {
        ForEach(items) { destination($0) }
    }

    private func destination(_ destination: AtlasDestination) -> some View {
        let selected = (model.selection ?? .dashboard).page == destination
        return Button {
            model.openPage(destination)
        } label: {
            Image(destination.iconAsset).renderingMode(.template).resizable().scaledToFit()
                .frame(width: 20, height: 20)
                .frame(width: AtlasShellStyle.navigationTargetSize, height: AtlasShellStyle.navigationTargetSize).contentShape(.rect)
        }
            .buttonStyle(AtlasButtonStyle(selected: selected, rail: true))
            .focusable(interactions: .activate)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { RailAnchors.shared.frames[destination] = $0 }
            .atlasTooltip(destination.title, edge: .right)
            .accessibilityLabel(destination.title)
            .accessibilityIdentifier("nav." + destination.rawValue)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
