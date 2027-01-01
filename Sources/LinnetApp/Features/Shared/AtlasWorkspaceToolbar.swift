import AppKit
import LinnetCore
import SwiftUI

enum AtlasToolbarSheet: String, Identifiable {
    case pageSearch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pageSearch: L("搜索当前页面")
        }
    }
}
@MainActor final class AtlasToolbarPresentation: ObservableObject {
    @Published var sheet: AtlasToolbarSheet?
    @Published var isSettingsPresented = false
    /// The page 设置 shows. It is not kept: each opening begins at 通用, or at the page the button that opened it is about
    ///.
    @Published var settingsPage = AtlasSettingsCategory.general

    func showSettings(for model: AppModel, at page: AtlasSettingsCategory = .general) {
        guard !isSettingsPresented, sheet == nil, model.allowsWorkspaceCommands else { return }
        settingsPage = page
        isSettingsPresented = true
    }
    /// 关于 in the app menu: its page in 设置, turned to when 设置 is already open. False when 设置 cannot open now.
    func showAbout(for model: AppModel) -> Bool {
        showSettings(for: model)
        guard isSettingsPresented else { return false }
        settingsPage = .about
        return true
    }
}

struct AtlasToolbarItemContent: View {
    let slot: AtlasToolbarSlot
    @ObservedObject var presentation: AtlasToolbarPresentation
    @EnvironmentObject private var model: AppModel
    /// Watched too: whether a species page is open decides the toolbar (and the hairline before the account), and that
    /// lives in the atlas, not the app model. Unwatched, the hairline stayed hidden after coming back from a species page.
    @EnvironmentObject private var atlas: LifeDexBrowserModel
    /// The hairline goes with the outings' search and buttons while the desk is open.
    @State private var showsDesk = false
    var body: some View {
        // Nothing on the bar while the setup assistant shows: there is no page to name and nobody to switch to.
        if let review = model.review {
            // Over the year in review only the way back.
            if slot == .title { ReviewBackButton(stage: review) } else { Color.clear.accessibilityHidden(true) }
        } else if model.setup == nil { content.allowsHitTesting(model.tourStep == nil) } else { Color.clear.accessibilityHidden(true) }
    }
    private var content: some View {
        Group {
            switch slot {
            case .title:
                Text(model.isPhotoImmersive ? L("照片") : (model.selection ?? .dashboard).page.title)
                    .font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("workspace.title")
            case .viewerTitle:
                PhotoViewerTitle()
            case .speciesBack:
                SpeciesBack(page: model.speciesPage)
            case .speciesLeft:
                SpeciesLeftBack()
            case .addBack:
                AtlasBackButton(title: model.organizeBackTitle ?? L("添加"), shortens: true) { model.leaveOrganizePage() }
                    .keyboardShortcut("[", modifiers: .command).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(L("返回\(model.organizeBackTitle ?? L("添加"))")).accessibilityIdentifier("add.back")
            case .profile:
                HStack(spacing: AtlasControlMetrics.profileGroupSpacing) {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 20)
                        .opacity(AtlasToolbarSlot.hasContext(for: model) && !(showsDesk && model.selection == .outings) ? 1 : 0).accessibilityHidden(true)
                    AtlasProfileSwitcher()
                }
                .onReceive(model.outingsModel.deskShown) { showsDesk = $0 }
                .padding(.leading, AtlasControlMetrics.profileGroupSpacing)
                .padding(.trailing, AtlasControlMetrics.profileTrailingInset)
            case .inspector:
                // ⌥⌘I is the 显示 menu's 显示检查器.
                AtlasButton(L("检查器"), atlasIcon: "sidebar.right") { model.toggleInspector() }
                    .atlasSelected(model.showsInspector).disabled(!model.canToggleInspector)
                    .atlasTooltipText(L("显示或隐藏检查器")).accessibilityIdentifier("inspector.toggle")
            case .photoSize: AtlasPhotoSizeSwitch()
            case .pageSort: AtlasPageSortButton(outings: model.outingsModel).padding(.leading, AtlasToolbarSlot.afterSearch)
            case .pageFilter: AtlasPageFilterButton(outings: model.outingsModel).padding(.leading, AtlasToolbarSlot.betweenButtons)
            case .search: AtlasSearchField()
            }
        }.controlSize(.regular)
    }
}

/// The works wall's size: small, medium, large, as three grid icons in the same switch as 列表 / 月历 / 地图.
enum PhotoWallSize {
    static let key = "workspace.photoWallSize"
    static var titles: [String] { [L("小"), L("中"), L("大")] }
    static let symbols = ["photo.size.small", "photo.size.medium", "photo.size.large"]
    static var current: Int {
        get { min(2, max(0, (UserDefaults.standard.object(forKey: key) as? Int) ?? 1)) }
        set { UserDefaults.standard.set(min(2, max(0, newValue)), forKey: key) }
    }
}
/// One control, not three buttons: a single track as tall as the toolbar buttons beside it, three small grid icons inside,
/// the chosen one on a blue plate that slides between them (as Finder's view switch). The others darken under the pointer.
private struct AtlasPhotoSizeSwitch: View {
    @AppStorage(PhotoWallSize.key) private var size = 1
    /// The plate's own copy of the size, moved only inside the click's animation: the wall and toolbar redraw when the
    /// size changes, and an implicit animation on the stored value sometimes lost to that redraw, so the plate jumped
    /// instead of sliding. Synced quietly when the size changes elsewhere (the menu).
    @State private var shown = 1
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace
    static let cell: CGFloat = 32, inset: CGFloat = AtlasControlMetrics.segmentInset
    static var width: CGFloat { cell * 3 + inset * 2 }
    var body: some View {
        HStack(spacing: 0) {
            ForEach(PhotoWallSize.symbols.indices, id: \.self) { index in
                let on = shown == index
                Button {
                    // As the pages' segmented switch: the plate slides in a fifth of a second, every time.
                    withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.slide, reduceMotion: reduceMotion)) { shown = index }
                    size = index
                } label: {
                    // Nearly the toolbar buttons' 18, so the strokes read as the same set.
                    AtlasIcon(symbol: PhotoWallSize.symbols[index], size: 18)
                        .foregroundStyle(on ? AtlasStyle.Palette.blue : hovered == index ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
                        .frame(width: Self.cell, height: AtlasControlMetrics.toolbarSize - Self.inset * 2).contentShape(.rect)
                        // The pointer's light plate is its own layer, so it never mixes with the sliding blue one.
                        .background {
                            RoundedRectangle(cornerRadius: AtlasControlMetrics.segmentPlateRadius)
                                .fill(AtlasStyle.Palette.ink.opacity(hovered == index && !on ? AtlasStyle.Fill.plate : 0))
                                .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
                        }
                        // Where the blue plate goes when this size is chosen.
                        .background { Color.clear.matchedGeometryEffect(id: index, in: namespace) }
                }
                .buttonStyle(.plain)
                .atlasToolbarHover { inside in hovered = inside ? index : (hovered == index ? nil : hovered) }
                .atlasTooltipText(L("照片 · ") + PhotoWallSize.titles[index])
                .accessibilityLabel(L("照片 · ") + PhotoWallSize.titles[index]).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        // One blue plate following the chosen size, so it slides as one piece instead of fading between two.
        .background {
            RoundedRectangle(cornerRadius: AtlasControlMetrics.segmentPlateRadius).fill(AtlasStyle.Palette.selectedFill)
                .matchedGeometryEffect(id: shown, in: namespace, isSource: false)
        }
        .padding(Self.inset).frame(height: AtlasControlMetrics.toolbarSize)
        .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: AtlasControlMetrics.segmentRadius))
        .onAppear { shown = size }
        .onChange(of: size) { _, value in if shown != value { shown = value } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("photos.size")
    }
}

struct AtlasToolbarSheetView: View {
    let kind: AtlasToolbarSheet
    @ObservedObject var presentation: AtlasToolbarPresentation
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(kind.title).font(.headline)
                Spacer()
                Button(L("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            AtlasSearchField(focusOnAppear: true).padding(24)
        }.frame(minWidth: 400).buttonStyle(AtlasButtonStyle())
    }
}



/// The browsing pages' order, beside the search: blue while it is not the page's usual one. 出行 and 照片 have one key, the
/// date, newest or oldest first; 图鉴 keeps its kinds of order, the chosen one with its direction (choosing it again turns
/// it round). What is chosen is also written on the page (`AtlasRefineNote`).
private struct AtlasPageSortButton: View {
    @ObservedObject var outings: OutingsModel
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var atlas: LifeDexBrowserModel
    @State private var open = false
    private var page: AtlasDestination { model.selection ?? .dashboard }
    var body: some View {
        AtlasButton(L("排序"), atlasIcon: "arrow.up.arrow.down") { open.toggle() }
            .atlasSelected(changed)
            .accessibilityIdentifier("toolbar.sort")
            .atlasFloatingMenu(isPresented: $open, width: page == .species ? 200 : 170) {
                VStack(spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                    if page == .species { atlasRows } else { dateRows }
                }.padding(AtlasPopoverStyle.inset)
            }
    }
    private var changed: Bool {
        switch page {
        case .outings: outings.oldestFirst
        case .photos: model.photoWallOldestFirst
        case .species: atlas.state.sort != .number || atlas.state.direction != .descending
        default: false
        }
    }
    private var oldestFirst: Bool { page == .photos ? model.photoWallOldestFirst : outings.oldestFirst }
    @ViewBuilder private var dateRows: some View {
        ForEach([false, true], id: \.self) { oldest in
            AtlasMenuRow(title: oldest ? L("最早在前") : L("最新在前"), selected: oldestFirst == oldest) {
                open = false
                if page == .photos { model.photoWallOldestFirst = oldest } else { outings.oldestFirst = oldest }
            } trailing: {
                AtlasIcon(symbol: oldest ? "arrow.up" : "arrow.down", size: 12).foregroundStyle(AtlasStyle.Palette.soft)
            }
        }
    }
    @ViewBuilder private var atlasRows: some View {
        ForEach(LifeDexSort.allCases, id: \.self) { sort in
            let current = atlas.state.sort == sort
            AtlasMenuRow(title: sort.title, selected: current) {
                open = false
                atlas.update(resetPage: true) { value in
                    if current { value.direction = value.direction == .ascending ? .descending : .ascending }
                    else { value.sort = sort; value.direction = sort.naturalDirection }
                }
            } trailing: {
                if current { AtlasIcon(symbol: atlas.state.direction == .ascending ? "arrow.up" : "arrow.down", size: 12).foregroundStyle(AtlasStyle.Palette.soft) }
            }
        }
    }
}

/// The browsing pages' filters, beside the order: blue while something is filtered. 出行: complete or incomplete
/// checklists, one short list. 图鉴: two levels in the one menu, as its lists are long (every country and province,
/// order and family): first 地区 / 年份 / 目科 / 照片 with what each is set to, then the chosen one's list with a way back.
/// In every list 全部 stands apart from the choices under a hairline.
private struct AtlasPageFilterButton: View {
    @ObservedObject var outings: OutingsModel
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var atlas: LifeDexBrowserModel
    @State private var open = false
    /// The atlas list on show; nil for the first level.
    @State private var level: AtlasFilterLevel?
    private var page: AtlasDestination { model.selection ?? .dashboard }
    /// Families have longer names in English (“Ducks, Geese, and Waterfowl”).
    private static var atlasWidth: CGFloat { InterfaceLanguage.current == .english ? 290 : 260 }
    var body: some View {
        AtlasButton(L("筛选"), atlasIcon: "line.3.horizontal.decrease.circle") { level = nil; open.toggle() }
            .atlasSelected(page == .species ? atlas.state.hasFilters : outings.checklistKind != .all)
            .accessibilityIdentifier("toolbar.filter")
            .atlasFloatingMenu(isPresented: $open, width: page == .species ? Self.atlasWidth : 260) {
                if page == .species, let level { atlasList(level) }
                else {
                    VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                        if page == .species { atlasLevels } else { checklistSection }
                    }.padding(AtlasPopoverStyle.inset)
                }
            }
    }
    private func title(_ text: String) -> some View {
        Text(text).font(AtlasStyle.Scale.label.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.soft)
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
    }
    /// Between 全部 and the choices.
    private var hairline: some View {
        Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 3)
    }
    private func row(_ title: String, count: Int?, selected: Bool, indented: Bool = false, choose: @escaping () -> Void) -> some View {
        AtlasMenuRow(title: title, selected: selected, indent: indented ? 14 : 0, secondary: indented) { choose() } trailing: {
            if let count { Text(verbatim: count.grouped).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.faint) }
        }
    }
    @ViewBuilder private var checklistSection: some View {
        let all = outings.outings, complete = all.filter(\.isComplete).listCount
        title(model.usesEBird ? L("清单") : L("出行"))
        row(model.usesEBird ? L("全部清单") : L("全部出行"), count: all.listCount, selected: outings.checklistKind == .all) { open = false; outings.checklistKind = .all }
        hairline
        if model.usesEBird {
        row(L("完整清单"), count: complete, selected: outings.checklistKind == .complete) { open = false; outings.checklistKind = .complete }
        row(L("不完整清单"), count: all.filter { OutingChecklistKind.incomplete.admits($0) }.listCount, selected: outings.checklistKind == .incomplete) { open = false; outings.checklistKind = .incomplete }
            hairline
        }
        row(L("鉴定未完成", as: "filter"), count: all.filter { outings.unfinished.contains($0.id) }.listCount, selected: outings.checklistKind == .unfinished) { open = false; outings.checklistKind = .unfinished }
        // Only while there is something to enter, or something said to be left alone that can be taken back.
        if model.usesEBird, outings.gaps.count > 0 || outings.gaps.dismissed > 0 {
            row(L("待补记到 eBird"), count: outings.gaps.count, selected: outings.checklistKind == .gaps) { open = false; outings.checklistKind = .gaps }
        }
    }

    // MARK: 图鉴

    private var taxonID: String? { atlas.state.family.map { "family:" + $0 } ?? atlas.state.order }
    private func value(_ level: AtlasFilterLevel) -> String? {
        switch level {
        case .region: atlas.regionTitle
        case .year: atlas.state.year.map { L("\($0) 年") }
        case .taxon: atlas.taxonTitle
        case .pictures: atlas.state.pictures?.title
        }
    }
    @ViewBuilder private var atlasLevels: some View {
        // Without checklists every species has a photo: there is nothing to tell apart.
        ForEach(AtlasFilterLevel.allCases.filter { $0 != .pictures || model.usesEBird || atlas.state.pictures != nil }, id: \.self) { level in
            let chosen = value(level)
            AtlasMenuRow(title: level.title, selected: false) { self.level = level } trailing: {
                HStack(spacing: 6) {
                    Text(chosen ?? L("全部")).font(AtlasStyle.Scale.body).lineLimit(1)
                        .foregroundStyle(chosen == nil ? AtlasStyle.Palette.faint : AtlasStyle.Palette.blue)
                    AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                }
            }
            .accessibilityIdentifier("toolbar.filter." + level.rawValue)
        }
        if atlas.state.hasFilters {
            hairline
            Button { atlas.clearFilters() } label: {
                Text(L("清除全部筛选")).font(.system(size: AtlasChoiceMenuMetrics.fontSize)).foregroundStyle(AtlasStyle.Palette.plain)
                    .padding(.leading, AtlasChoiceMenuMetrics.rowInset + AtlasChoiceMenuMetrics.checkmarkWidth + AtlasChoiceMenuMetrics.columnSpacing)
                    .frame(maxWidth: .infinity, minHeight: AtlasPopoverStyle.rowHeight, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(AtlasButtonStyle(kind: .row, radius: AtlasPopoverStyle.rowRadius))
        }
    }
    /// One kind's list: back to the first level, the kind, 全部 apart, then its choices; choosing goes back up, where the
    /// new value shows, so another kind can be set before the menu is left.
    private func atlasList(_ level: AtlasFilterLevel) -> some View {
        let options: [LifeDexFilterOption] = switch level {
        case .region: atlas.regionOptions
        case .year: atlas.yearOptions
        case .taxon: atlas.taxonOptions
        case .pictures: atlas.pictureOptions
        }
        let selected: String? = switch level {
        case .region: atlas.state.region
        case .year: atlas.state.year
        case .taxon: taxonID
        case .pictures: atlas.state.pictures?.rawValue
        }
        func choose(_ id: String?) {
            switch level {
            case .region: atlas.update(resetPage: true) { $0.region = id }
            case .year: atlas.update(resetPage: true) { $0.year = id }
            case .taxon: atlas.setTaxon(id)
            case .pictures: atlas.update(resetPage: true) { $0.pictures = id.flatMap(LifeDexPictures.init) }
            }
            self.level = nil
        }
        return VStack(alignment: .leading, spacing: 0) {
            Button { self.level = nil } label: {
                HStack(spacing: 3) { AtlasIcon(symbol: "chevron.left", size: 12); Text(L("筛选")) }
                    .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue)
                    .padding(.horizontal, 8).frame(height: 24).contentShape(.rect)
            }
            .buttonStyle(AtlasButtonStyle(kind: .row, radius: AtlasPopoverStyle.rowRadius))
            .accessibilityLabel(L("返回筛选"))
            title(level.title)
            row(level.allTitle, count: nil, selected: selected == nil) { choose(nil) }
            hairline
            AtlasMenuList(limit: 380) {
                VStack(spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                    ForEach(options) { option in
                        row(option.title, count: option.count, selected: selected == option.id, indented: option.indented) { choose(option.id) }
                    }
                }
            }
        }
        .padding(AtlasPopoverStyle.inset)
    }
}

/// The atlas filter's kinds, the first level of its menu.
enum AtlasFilterLevel: String, CaseIterable {
    case region, year, taxon, pictures
    var title: String { switch self { case .region: L("地区"); case .year: L("年份"); case .taxon: L("目科"); case .pictures: L("照片") } }
    var allTitle: String { switch self { case .region: L("全部地区"); case .year: L("全部年份"); case .taxon: L("全部目科"); case .pictures: L("全部物种") } }
}

/// Back to the species' page that led to 照片 or 出行.
private struct SpeciesLeftBack: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    var body: some View {
        // While the item leaves the bar there is no species any more.
        let left = model.speciesLeft?.id, title = model.personalLifeDex.cards.first { $0.id == left }.map { model.personalLifeDex.names($0.taxon, preference: preference).primary } ?? ""
        AtlasBackButton(title: title, shortens: true) { model.returnToSpecies() }
            .keyboardShortcut("[", modifiers: .command).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(L("返回\(title)")).accessibilityIdentifier("species.return")
    }
}

/// Back from a species' page; from the photos or the sightings lying over it, to the page itself.
private struct SpeciesBack: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var page: SpeciesPageModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    private var title: String {
        guard page.side != nil, let id = page.taxonID, let record = model.personalLifeDex.cards.first(where: { $0.id == id }) else { return model.speciesReturn?.page.title ?? L("图鉴") }
        return model.personalLifeDex.names(record.taxon, preference: preference).primary
    }
    var body: some View {
        AtlasBackButton(title: title, shortens: true) { if page.side != nil { page.side = nil } else { model.leaveSpeciesPage() } }
            .keyboardShortcut("[", modifiers: .command).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(L("返回\(title)")).accessibilityIdentifier("lifedex.back")
    }
}
