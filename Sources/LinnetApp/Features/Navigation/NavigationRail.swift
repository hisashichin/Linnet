import LinnetCore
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
                    // Three groups, as Lightroom divides its rail: home; outings, atlas, photos, statistics; adding.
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
            // Without a library no page has anything to show; the gear below still leads to where one is opened or restored.
            .disabled(locked || model.snapshot == nil)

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
                .overlay(alignment: .topTrailing) { if destination == .species { AtlasNewsDot(browser: model.personalLifeDex) } }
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

/// On the atlas in the rail while cards there wait to be turned over: species that have a photo since it was last open, or a round number
/// reached. Gone once they are.
private struct AtlasNewsDot: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var browser: LifeDexBrowserModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Circle().fill(AtlasStyle.Palette.blue).frame(width: 7, height: 7)
            .scaleEffect(browser.hasNews ? 1 : 0.01).opacity(browser.hasNews ? 1 : 0)
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: browser.hasNews)
            .padding(7).allowsHitTesting(false)
            // Their photos are read while the dot is there, for reading new ones took the atlas up to two seconds.
            .task(id: browser.waiting) {
                guard !browser.waiting.isEmpty else { return }
                await AtlasTurning.read(browser.cards.filter { browser.waiting.contains($0.id) }.prefix(AtlasTurningPlan.most).compactMap(browser.picture), model: model)
            }
            .accessibilityHidden(!browser.hasNews).accessibilityLabel(L("有新拍到的鸟"))
    }
}
