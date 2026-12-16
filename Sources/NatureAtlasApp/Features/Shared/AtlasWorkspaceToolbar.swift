import AppKit
import NatureAtlasCore
import SwiftUI

enum AtlasToolbarSheet: String, Identifiable {
    case pageSearch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pageSearch: "搜索当前页面"
        }
    }
}
@MainActor final class AtlasToolbarPresentation: ObservableObject {
    @Published var sheet: AtlasToolbarSheet?
    @Published var isSettingsPresented = false

    func showSettings(for model: AppModel) {
        guard !isSettingsPresented, sheet == nil, model.allowsWorkspaceCommands else { return }
        isSettingsPresented = true
    }
    /// 关于 in the app menu: its page in 设置, turned to when 设置 is already open. False when 设置 cannot open now.
    func showAbout(for model: AppModel) -> Bool {
        showSettings(for: model)
        guard isSettingsPresented else { return false }
        UserDefaults.standard.set(AtlasSettingsCategory.about.rawValue, forKey: "workspace.settings.section")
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
        if model.setup == nil { content.allowsHitTesting(model.tourStep == nil) } else { Color.clear.accessibilityHidden(true) }
    }
    private var content: some View {
        Group {
            switch slot {
            case .title:
                Text(model.isPhotoImmersive ? "照片" : (model.selection ?? .dashboard).page.title)
                    .font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("workspace.title")
            case .viewerTitle:
                PhotoViewerTitle()
            case .speciesBack:
                AtlasBackButton(title: "图鉴") { model.personalLifeDex.update { $0.path = [] } }
                    .keyboardShortcut("[", modifiers: .command).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("返回图鉴").accessibilityIdentifier("lifedex.back")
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
                AtlasButton("检查器", atlasIcon: "sidebar.right") { model.toggleInspector() }
                    .atlasSelected(model.showsInspector)
                    .atlasTooltipText("显示或隐藏检查器").accessibilityIdentifier("inspector.toggle")
            case .photoSize: AtlasPhotoSizeSwitch()
            case .pageSort: AtlasPageSortButton(outings: model.outingsModel).padding(.leading, AtlasToolbarSlot.afterSearch)
            case .pageFilter: AtlasPageFilterButton(outings: model.outingsModel)
            case .search: AtlasSearchField()
            }
        }.controlSize(.regular)
    }
}

/// The works wall's size: small, medium, large, as three grid icons in the same switch as 列表 / 月历 / 地图.
enum PhotoWallSize {
    static let key = "workspace.photoWallSize"
    static let titles = ["小", "中", "大"]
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
                    withAnimation(AtlasStyle.Motion.curve(0.2, reduceMotion: reduceMotion)) { shown = index }
                    size = index
                } label: {
                    // Nearly the toolbar buttons' 18, so the strokes read as the same set.
                    AtlasIcon(symbol: PhotoWallSize.symbols[index], size: 17)
                        .foregroundStyle(on ? AtlasStyle.Palette.blue : hovered == index ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
                        .frame(width: Self.cell, height: AtlasControlMetrics.toolbarSize - Self.inset * 2).contentShape(.rect)
                        // The pointer's light plate is its own layer, so it never mixes with the sliding blue one.
                        .background {
                            RoundedRectangle(cornerRadius: AtlasControlMetrics.segmentPlateRadius)
                                .fill(AtlasStyle.Palette.ink.opacity(hovered == index && !on ? 0.07 : 0))
                                .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
                        }
                        // Where the blue plate goes when this size is chosen.
                        .background { Color.clear.matchedGeometryEffect(id: index, in: namespace) }
                }
                .buttonStyle(.plain)
                .atlasToolbarHover { inside in hovered = inside ? index : (hovered == index ? nil : hovered) }
                .atlasTooltipText("照片 · " + PhotoWallSize.titles[index])
                .accessibilityLabel("照片" + PhotoWallSize.titles[index]).accessibilityAddTraits(on ? .isSelected : [])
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
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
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
        AtlasButton("排序", atlasIcon: "arrow.up.arrow.down") { open.toggle() }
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
        case .species: atlas.state.sort != .number || atlas.state.direction != .ascending
        default: false
        }
    }
    private var oldestFirst: Bool { page == .photos ? model.photoWallOldestFirst : outings.oldestFirst }
    @ViewBuilder private var dateRows: some View {
        ForEach([false, true], id: \.self) { oldest in
            AtlasMenuRow(title: oldest ? "最早在前" : "最新在前", selected: oldestFirst == oldest) {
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
/// order and family): first 地区 / 年份 / 目科 with what each is set to, then the chosen one's list with a way back.
/// In every list 全部 stands apart from the choices under a hairline.
private struct AtlasPageFilterButton: View {
    @ObservedObject var outings: OutingsModel
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var atlas: LifeDexBrowserModel
    @State private var open = false
    /// The atlas list on show; nil for the first level.
    @State private var level: AtlasFilterLevel?
    private var page: AtlasDestination { model.selection ?? .dashboard }
    var body: some View {
        AtlasButton("筛选", atlasIcon: "line.3.horizontal.decrease.circle") { level = nil; open.toggle() }
            .atlasSelected(page == .species ? atlas.state.hasFilters : outings.checklistKind != .all)
            .accessibilityIdentifier("toolbar.filter")
            .atlasFloatingMenu(isPresented: $open, width: 260) {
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
            if let count { Text("\(count)").font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.faint) }
        }
    }
    @ViewBuilder private var checklistSection: some View {
        let all = outings.outings, complete = all.filter(\.isComplete).count
        title("清单")
        row("全部清单", count: all.count, selected: outings.checklistKind == .all) { open = false; outings.checklistKind = .all }
        hairline
        row("完整清单", count: complete, selected: outings.checklistKind == .complete) { open = false; outings.checklistKind = .complete }
        row("不完整清单", count: all.count - complete, selected: outings.checklistKind == .incomplete) { open = false; outings.checklistKind = .incomplete }
    }

    // MARK: 图鉴

    private var taxonID: String? { atlas.state.family.map { "family:" + $0 } ?? atlas.state.order }
    private func value(_ level: AtlasFilterLevel) -> String? {
        switch level {
        case .region: atlas.regionTitle
        case .year: atlas.state.year.map { $0 + " 年" }
        case .taxon: atlas.taxonTitle
        }
    }
    @ViewBuilder private var atlasLevels: some View {
        ForEach(AtlasFilterLevel.allCases, id: \.self) { level in
            let chosen = value(level)
            AtlasMenuRow(title: level.title, selected: false) { self.level = level } trailing: {
                HStack(spacing: 6) {
                    Text(chosen ?? "全部").font(AtlasStyle.Scale.body).lineLimit(1)
                        .foregroundStyle(chosen == nil ? AtlasStyle.Palette.faint : AtlasStyle.Palette.blue)
                    AtlasIcon(symbol: "chevron.right", size: 11).foregroundStyle(AtlasStyle.Palette.faint)
                }
            }
            .accessibilityIdentifier("toolbar.filter." + level.rawValue)
        }
        if atlas.state.hasFilters {
            hairline
            Button { atlas.clearFilters() } label: {
                Text("清除全部筛选").font(.system(size: AtlasChoiceMenuMetrics.fontSize)).foregroundStyle(AtlasStyle.Palette.blue)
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
        }
        let selected: String? = switch level {
        case .region: atlas.state.region
        case .year: atlas.state.year
        case .taxon: taxonID
        }
        func choose(_ id: String?) {
            switch level {
            case .region: atlas.update(resetPage: true) { $0.region = id }
            case .year: atlas.update(resetPage: true) { $0.year = id }
            case .taxon: atlas.setTaxon(id)
            }
            self.level = nil
        }
        let rows = CGFloat(options.count + 1)
        let height = min(380, rows * (AtlasPopoverStyle.rowHeight + AtlasChoiceMenuMetrics.rowSpacing) + 8)
        return VStack(alignment: .leading, spacing: 0) {
            Button { self.level = nil } label: {
                HStack(spacing: 3) { AtlasIcon(symbol: "chevron.left", size: 11); Text("筛选") }
                    .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue)
                    .padding(.horizontal, 8).frame(height: 24).contentShape(.rect)
            }
            .buttonStyle(AtlasButtonStyle(kind: .row, radius: AtlasPopoverStyle.rowRadius))
            .accessibilityLabel("返回筛选")
            title(level.title)
            row("全部" + level.title, count: nil, selected: selected == nil) { choose(nil) }
            hairline
            ScrollView {
                VStack(spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                    ForEach(options) { option in
                        row(option.title, count: option.count, selected: selected == option.id, indented: option.indented) { choose(option.id) }
                    }
                }
            }
            .frame(height: height)
        }
        .padding(AtlasPopoverStyle.inset)
    }
}

/// The atlas filter's kinds, the first level of its menu.
enum AtlasFilterLevel: String, CaseIterable {
    case region, year, taxon
    var title: String { switch self { case .region: "地区"; case .year: "年份"; case .taxon: "目科" } }
}
