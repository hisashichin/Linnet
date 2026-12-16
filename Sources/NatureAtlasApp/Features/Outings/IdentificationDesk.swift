import AppKit
import NatureAtlasCore
import SwiftUI

/// One burst at a time: look, press a number, next. Every confirmation can be undone.
struct IdentificationDesk: View {
    @ObservedObject var outings: OutingsModel
    let outing: Outing
    let names: OutingNames
    @State private var excluded: Set<String> = []
    @State private var currentID: String?
    @StateObject private var canvas = DeskCanvas()
    @Environment(\.displayScale) private var displayScale
    @State private var search = ""
    @FocusState private var deskFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var toolsHovered = false
    /// Narrow enough that the photo gets the room and five stars sit centred, wide enough for a candidate's name, likelihood and ＋.
    static let panelWidth: CGFloat = 264
    @State private var showingKeys = false
    /// Brightness for looking and for "识别此处" only, photo by photo, for as long as the desk is open.
    @State private var adjustments: [String: DeskAdjustment] = [:]
    @State private var showingAdjust = false
    @FocusState private var searchFocused: Bool

    private var desk: OutingsModel.Desk? { outings.desk }
    private var group: OriginalGroup? { desk?.group }
    /// Photos left out of a burst form a group that starts with the same photo, so the place in the queue counts too.
    private var position: String { "\(desk?.index ?? -1)|\(group?.id ?? "")" }
    private var picking: Bool { desk?.mode == .pick }
    /// The photos the strip and the arrows go through. A star filter set on the outing page has already cut the bursts.
    private var shown: [OriginalPhoto] { group?.photos ?? [] }
    private var photo: OriginalPhoto? {
        guard let group else { return nil }
        if let current = group.photos.first(where: { $0.id == currentID }) { return current }
        // Every burst opens on its first frame, as the strip reads left to right; the frame the identifier judged
        // keeps its marked area when you get to it.
        return shown.first ?? group.cover
    }
    private var adjustment: DeskAdjustment { photo.flatMap { adjustments[$0.id] } ?? DeskAdjustment() }
    private var adjustmentBinding: Binding<DeskAdjustment> {
        Binding(get: { adjustment }, set: { value in if let id = photo?.id { adjustments[id] = value.isNeutral ? nil : value } })
    }
    private var included: [OriginalPhoto] { group?.photos.filter { !excluded.contains($0.id) } ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let group {
                HStack(spacing: 0) {
                    viewer(group); Divider()
                    VStack(spacing: 0) {
                        queue
                        Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1)
                        picking ? AnyView(pickPanel(group)) : AnyView(choices(group))
                    }.frame(width: Self.panelWidth)
                }
            }
            else { finished }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .focusable().focusEffectDisabled().focused($deskFocused)
        .defaultFocus($deskFocused, true)
        .focusedValue(\.deskMenu, menuActions)
        .onChange(of: outings.deskSearchRequest) { _, _ in
            Task { try? await Task.sleep(for: .milliseconds(60)); focusSearch() }
        }
        // The card that opened the desk still holds the keyboard for a moment; take it once the desk is on screen,
        // so the arrow and number keys work without clicking the photo first.
        .task {
            for delay in [0, 80, 250] {
                try? await Task.sleep(for: .milliseconds(delay))
                if !searchFocused { deskFocused = true }
            }
        }
        .onDisappear { Task { await DeskPhotos.shared.clear() } }
        .onChange(of: position) { _, _ in excluded = []; currentID = nil; canvas.reset(); search = ""; if searchFocused { focusDesk() } else { deskFocused = true } }
        .onKeyPress(characters: .decimalDigits) { press in picking ? shortcut { pick(Int(press.characters) ?? 0) } : handle(digit: press.characters) }
        // ⇧ with a number: US and Japanese layouts both send these characters.
        .onKeyPress(characters: CharacterSet(charactersIn: "!@\"#$%")) { press in picking ? .ignored : handle(digit: Self.shifted[press.characters] ?? "", adding: true) }
        .onKeyPress(.space) { shortcut { outings.deskSkip() } }
        .onKeyPress(keys: [.return]) { press in picking ? shortcut { if press.modifiers.contains(.shift) { adoptBurst() } else { adopt() } } : .ignored }
        .onKeyPress(.leftArrow) { shortcut { step(-1) } }
        .onKeyPress(.rightArrow) { shortcut { step(1) } }
        .onKeyPress(.upArrow) { shortcut { outings.deskMove(-1) } }
        .onKeyPress(.downArrow) { shortcut { outings.deskMove(1) } }
        .onKeyPress(characters: CharacterSet(charactersIn: "xX")) { _ in shortcut { if picking { mark(.rejected) } else { toggleCurrent() } } }
        .onKeyPress(characters: CharacterSet(charactersIn: "pP")) { _ in picking ? shortcut { mark(.picked) } : .ignored }
        .onKeyPress(characters: CharacterSet(charactersIn: "uU")) { _ in picking ? shortcut { mark(nil) } : .ignored }
        .onKeyPress(characters: CharacterSet(charactersIn: "fF")) { _ in shortcut { canvas.toggle() } }
        .onKeyPress(characters: CharacterSet(charactersIn: "+=")) { _ in shortcut { canvas.zoom(by: 1.5) } }
        .onKeyPress(characters: CharacterSet(charactersIn: "-_")) { _ in shortcut { canvas.zoom(by: 1 / 1.5) } }
        .onKeyPress(characters: CharacterSet(charactersIn: "zZ")) { press in press.modifiers.contains(.command) ? .ignored : shortcut { canvas.actualSize(displayScale) } }
        .onKeyPress(characters: CharacterSet(charactersIn: "aA")) { _ in shortcut { autoAdjust() } }
        .onKeyPress(characters: CharacterSet(charactersIn: "rR")) { _ in picking ? .ignored : shortcut { identifyHere() } }
        .onKeyPress(characters: CharacterSet(charactersIn: "/")) { _ in shortcut { focusSearch() } }
        .onKeyPress(.escape) { if searchFocused { focusDesk() } else { outings.closeDesk() }; return .handled }
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.desk")
    }

    /// Back to the outing on the left, the species and how far through its bursts in the middle, the mode switch and undo on the right.
    private var header: some View {
        HStack(spacing: 14) {
            // Back to the outing, by its day and its place's own short name; this desk replaced the outing's pane, so the
            // button stays in that pane's corner.
            AtlasBackButton(title: OutingText.when(outing, sharesDay: outings.sharesDay(outing)) + " · " + shortPlaceName(outing.placeName)) { outings.closeDesk() }
                .frame(maxWidth: 420, alignment: .leading)
                .accessibilityLabel("返回出行").accessibilityIdentifier("desk.back")
            Spacer(minLength: 8)
            if let error = outings.deskError { Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).lineLimit(2).textSelection(.enabled) }
            else if let message = outings.deskMessage { Text(message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
            AtlasSegmentedControl(items: [(OutingsModel.DeskMode.identify, "鉴定"), (.pick, "选片")],
                                  selection: Binding(get: { desk?.mode ?? .identify }, set: { outings.setDeskMode($0); deskFocused = true })) { $0 == .pick ? "desk.mode.pick" : "desk.mode.identify" }
                .fixedSize().accessibilityIdentifier("desk.mode")
            Button("撤销") { Task { if picking { await outings.undoRating() } else { await outings.undoDecision() } } }
                .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.soft, symbol: "arrow.uturn.backward", height: AtlasStyle.controlHeight))
                .disabled(picking ? outings.ratingUndo.isEmpty : outings.undoStack.isEmpty || outings.deciding)
                .keyboardShortcut("z", modifiers: .command).accessibilityIdentifier("desk.undo")
            Button { showingKeys.toggle() } label: {
                Text("?").font(AtlasStyle.Scale.body.weight(.bold)).foregroundStyle(AtlasStyle.Palette.soft)
                    .frame(width: AtlasStyle.controlHeight, height: AtlasStyle.controlHeight).background(AtlasStyle.Palette.raised, in: .circle)
                    .atlasHover(radius: AtlasStyle.controlHeight / 2).contentShape(.circle)
            }
            .buttonStyle(.plain).atlasTooltip("按键").accessibilityLabel("按键说明").accessibilityIdentifier("desk.keys")
            .atlasFloatingMenu(isPresented: $showingKeys, width: nil) { keyHelp }
        }.padding(.horizontal, 16).frame(height: 54)
    }

    /// The viewing area stays neutral dark in both appearances, so the surroundings never tint how a photo's colours read.
    private func viewer(_ group: OriginalGroup) -> some View {
        VStack(spacing: 10) {
            DeskImage(outings: outings, canvas: canvas, photo: photo, region: outings.region(of: photo, in: group), adjustment: adjustment)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { zoomControls.padding(.bottom, 14) }
                .overlay(alignment: .topLeading) {
                    if let photo {
                        Text([photo.stem, photo.capturedAt.map { String($0.suffix(8)) }, adjustment.isNeutral ? nil : "已调整"].compactMap { $0 }.joined(separator: " · "))
                            .font(AtlasStyle.Scale.label).monospacedDigit().foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 7).padding(.vertical, 3).atlasPhotoGlass(.rect(cornerRadius: AtlasStyle.Radius.tag)).padding(.leading, 22).padding(.top, 10)
                    }
                }
            // The burst: stars and confirmation on each frame, the current one ringed, where you are on the right.
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 6) {
                        ForEach(shown) { item in strip(item, group: group).id(item.id) }
                    }.padding(.leading, 12).padding(.trailing, 90)
                }
                .frame(height: 76).scrollIndicators(.never)
                .overlay(alignment: .trailing) {
                    let index = (shown.firstIndex { $0.id == photo?.id } ?? 0) + 1
                    HStack(spacing: 0) {
                        LinearGradient(colors: [AtlasStyle.Palette.viewer.opacity(0), AtlasStyle.Palette.viewer], startPoint: .leading, endPoint: .trailing).frame(width: 36)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(index) / \(shown.count) 张").font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                            if !picking, included.count < shown.count { Text("剔除 \(shown.count - included.count)").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)) }
                        }
                        .padding(.trailing, 14).frame(maxHeight: .infinity).background(AtlasStyle.Palette.viewer)
                    }.allowsHitTesting(false)
                }
                .onChange(of: currentID) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
            }
            .padding(.bottom, 10)
        }
        .padding(.top, 10).background(AtlasStyle.Palette.viewer).environment(\.colorScheme, .dark)
    }

    /// Which batch this is and how far through it: small and plain, so it never reads as the species judged below it.
    private var queue: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("当前").font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.faint)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(desk?.title ?? "").font(AtlasStyle.Scale.body.weight(.medium)).lineLimit(1)
                // Picking hides the judgment line, and a species' name alone would read as settled.
                if picking, desk?.namesSpecies == true, outings.decisions(of: photo).isEmpty { AtlasStatusChip("尚未确认", tone: .neutral).fixedSize() }
                Spacer(minLength: 4)
                if let desk { Text("第 \(min(desk.index + 1, desk.groups.count)) / \(desk.groups.count) 组").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize() }
            }
            if let desk, !desk.groups.isEmpty {
                let fraction = CGFloat(min(desk.index + 1, desk.groups.count)) / CGFloat(desk.groups.count)
                Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 3)
                    .overlay(alignment: .leading) { GeometryReader { proxy in Capsule().fill(AtlasStyle.Palette.blue).frame(width: proxy.size.width * fraction) } }
                    .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: fraction)
            }
            if !picking { judgment }
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, picking ? 18 : 12).accessibilityElement(children: .combine)
    }

    /// Every key of the current mode in one place, opened from "?" in the header.
    private var keyHelp: some View {
        let keys: [(String, String)] = picking
            ? [("P", "留用并前往下一张"), ("X", "排除并前往下一张"), ("U", "取消旗标"), ("1–5", "评星并前往下一张"), ("0", "清除星级"), ("⏎", "采纳自动星级并前往下一张"), ("⇧⏎", "整组采纳（仅填入未评星的照片）"), ("再按一次", "清除同样的星级或旗标"), ("← →", "切换照片"), ("↑ ↓", "切换组"), ("F", "查看全图 / 放大到鸟"), ("Z", "按实际像素显示"), ("A", "自动调亮 / 还原"), ("⌘Z", "撤销"), ("Esc", "返回出行")]
            : [("1–5", "将本组确认为此候选"), ("⇧ 1–5", "添加物种"), ("0", "非鸟类"), ("空格", "跳过本组"), ("X", "剔除此照片"), ("R", "识别此处"), ("/", "搜索物种"), ("← →", "切换照片"), ("↑ ↓", "切换组"), ("F", "查看全图 / 放大到鸟"), ("Z", "按实际像素显示"), ("A", "自动调亮 / 还原"), ("⌘Z", "撤销"), ("Esc", "返回出行")]
        return VStack(alignment: .leading, spacing: 7) {
            Text(picking ? "选片按键" : "鉴定按键").font(AtlasStyle.Scale.body.weight(.semibold)).padding(.bottom, 2)
            ForEach(keys, id: \.0) { key, text in
                HStack(spacing: 10) {
                    Text(key).font(AtlasStyle.Scale.keycap).foregroundStyle(AtlasStyle.Palette.soft)
                        .frame(width: picking ? 56 : 44).padding(.vertical, 2).background(AtlasStyle.Palette.ink.opacity(0.08), in: .rect(cornerRadius: AtlasStyle.Radius.photo))
                        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.ink.opacity(0.12), lineWidth: 0.5) }
                    Text(text).font(AtlasStyle.Scale.supporting)
                }
            }
        }.padding(16).fixedSize()
    }

    /// One quiet capsule at the bottom of the photo; it brightens under the pointer.
    private var zoomControls: some View {
        HStack(spacing: 0) {
            if outings.canIdentify, !picking {
                toolButton(outings.looking ? "识别中…" : "识别此处  R") { identifyHere() }.disabled(outings.looking || outings.deciding)
                    .atlasTooltip("将鸟置于画面中央，按当前画面重新识别").accessibilityIdentifier("desk.identifyHere")
                toolDivider
            }
            toolButton("−") { canvas.zoom(by: 1 / 1.5) }.atlasTooltip("缩小（−）").accessibilityLabel("缩小").accessibilityIdentifier("desk.zoomOut")
            Text("\(Int((canvas.viewport.scale * displayScale * 100).rounded()))%").monospacedDigit().frame(minWidth: 40).accessibilityIdentifier("desk.zoom")
            toolButton("+") { canvas.zoom(by: 1.5) }.atlasTooltip("放大（+）").accessibilityLabel("放大").accessibilityIdentifier("desk.zoomIn")
            toolDivider
            toolButton("100%  Z") { canvas.actualSize(displayScale) }.atlasTooltip("按实际像素显示").accessibilityIdentifier("desk.actualSize")
            toolDivider
            toolButton(canvas.mode == .bird && canvas.hasRegion ? "查看全图  F" : canvas.hasRegion ? "放大到鸟  F" : "查看全图  F") { canvas.toggle() }.accessibilityIdentifier("desk.toggleZoom")
            toolDivider
            toolButton(adjustment.isNeutral ? "调整" : "调整 ●") { showingAdjust.toggle() }
                .atlasTooltip("调整曝光、高光和阴影，仅影响显示与识别，不改动原片").accessibilityIdentifier("desk.adjust")
                .atlasFloatingMenu(isPresented: $showingAdjust, width: nil, onPhoto: true) {
                    DeskAdjustPanel(adjustment: adjustmentBinding, burstCount: shown.count, automatic: { autoAdjust(always: true) }) {
                        let value = adjustment
                        for item in shown { adjustments[item.id] = value.isNeutral ? nil : value }
                    }
                }
        }
        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(toolsHovered ? 0.95 : 0.75)).frame(height: 30)
        .atlasPhotoGlass(.capsule, hovered: toolsHovered)
        .onHover { toolsHovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: toolsHovered)
    }
    /// Brightens the bird — where it was found, else what is on screen; pressed again on an adjusted photo, puts it back.
    private func autoAdjust(always: Bool = false) {
        guard let photo, let group else { return }
        if !always, !adjustment.isNeutral { adjustments[photo.id] = nil; return }
        guard let url = outings.url(photo), canvas.isShowing(photo.id) else { return }
        let size = canvas.viewport.imageSize, visible = canvas.viewport.visible
        let area = outings.region(of: photo, in: group) ?? (visible.isEmpty ? CGRect(origin: .zero, size: size) : visible)
        Task {
            guard let value = await DeskPhotos.shared.photo(url), photo.id == self.photo?.id else { return }
            let full = value.full
            let next = await Task.detached(priority: .userInitiated) { DeskAdjustment.automatic(full, area: area) }.value
            guard photo.id == self.photo?.id else { return }
            adjustments[photo.id] = next.isNeutral ? nil : next
        }
    }
    private func toolButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).padding(.horizontal, 10).frame(height: 30).atlasHover(radius: 15).contentShape(.rect) }.buttonStyle(.plain)
    }
    private var toolDivider: some View { Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 16) }

    private func strip(_ item: OriginalPhoto, group: OriginalGroup) -> some View {
        let isOut = !picking && excluded.contains(item.id), stars = outings.rating(of: item), suggested = picking ? outings.autoStars(of: item) : nil
        return Button { currentID = item.id } label: {
            OriginalThumbnailView(outings: outings, photo: item, region: outings.region(of: item, in: group), side: 72)
                .opacity(isOut ? 0.25 : photo?.id == item.id ? 1 : 0.85)
                .overlay { if isOut { AtlasIcon(symbol: "xmark", size: 24).foregroundStyle(.white.opacity(0.7)) } }
                .overlay(alignment: .bottomLeading) { if stars != nil { StarBadge(value: stars) } else if suggested != nil { StarBadge(value: suggested, automatic: true) } }
                .overlay(alignment: .topTrailing) {
                    if !picking, !outings.decisions(of: item).isEmpty {
                        AtlasBadgeIcon(symbol: "checkmark", tint: AtlasStyle.Palette.blue).padding(4)
                    } else if picking { FlagBadge(flag: outings.flag(of: item)) }
                }
                .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.thumbnail).strokeBorder(photo?.id == item.id ? AtlasStyle.Palette.blue : .clear, lineWidth: 3) }
                .atlasPhotoHover()
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .choose))
        .contextMenu { Button(isOut ? "重新纳入此照片" : "剔除此照片") { toggle(item.id) }; Button("在 Finder 中显示") { outings.reveal(item) } }
        .accessibilityLabel(item.stem + (isOut ? "，已剔除" : ""))
    }

    /// Identify, in two sections split by a hairline: the identifier's candidates, then a search and the day's
    /// checklist for anything else. Section titles are one size, sub-groups one smaller, rows plain. Nothing here changes height
    /// when a tag appears or the search takes focus.
    private func choices(_ group: OriginalGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        sectionTitle("候选").atlasTooltip("按整组照片和当天清单排序，百分比取本组照片中的最高分")
                        Spacer(minLength: 4)
                        if let photo, outings.pointedPhotos.contains(photo.id) {
                            // How many photos a key confirms matters more than where the candidates were read, which the button says.
                            if notBirdHere(photo) { Text("此处可能不是鸟").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).lineLimit(1) }
                            else { scope }
                            Button("恢复自动") { Task { await outings.identify(photo, within: nil, in: group) } }
                                .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "arrow.counterclockwise", height: 22))
                                .disabled(outings.looking).atlasTooltip("不按画面位置，重新识别整张照片").accessibilityIdentifier("desk.automatic")
                        } else { scope }
                    }.frame(height: 22)
                    if group.candidates.isEmpty { Text("无候选物种，请搜索或从清单中选择。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                    VStack(spacing: 2) { ForEach(Array(group.candidates.enumerated()), id: \.element.id) { index, candidate in candidateRow(index + 1, candidate) } }
                    HStack(spacing: 6) {
                        quickButton("0", "非鸟类") { confirm(.notBird, title: "非鸟类") }
                        quickButton("空格", "跳过") { outings.deskSkip() }
                    }
                }
                sectionDivider
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        AtlasIcon(symbol: "magnifyingglass", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                        TextField("搜索中文、英文或学名", text: $search).textFieldStyle(.plain).font(AtlasStyle.Scale.body).focused($searchFocused)
                            .onSubmit { if let first = results.first { confirm(choice(for: first), title: names.label(first), adding: NSEvent.modifierFlags.contains(.shift)) } }
                            .accessibilityIdentifier("desk.search")
                        keycap("/").opacity(searchFocused ? 0 : 1)
                    }
                    .padding(.horizontal, 10).frame(height: 30).background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.control))
                    if results.isEmpty, search.count > 1 { Text("没有匹配的物种。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                    ForEach(results) { label in
                        choice(key: nil, title: names.label(label), subtitle: label.scientificName, trailing: nil, add: { confirm(choice(for: label), title: names.label(label), adding: true) }) { confirm(choice(for: label), title: names.label(label)) }
                    }
                }
                checklist(group)
            }.padding(16)
        }
        .disabled(outings.deciding || outings.looking)
    }

    /// Right above the keys that do it: the blue frame in the strip is only the photo being looked at.
    @ViewBuilder private var scope: some View {
        if let text = Self.scope(confirming: included.count, of: shown.count) {
            Text(text).font(AtlasStyle.Scale.supporting.weight(.medium)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(included.isEmpty ? AtlasStyle.Palette.soft : AtlasStyle.Palette.ink).accessibilityIdentifier("desk.scope")
        }
    }
    /// "确认本组 4 张": what a number key, a species searched for or one of the day's list confirms. Nothing for a photo alone.
    nonisolated static func scope(confirming included: Int, of total: Int) -> String? {
        guard total > 1 else { return included == 0 && total == 1 ? "已剔除" : nil }
        return included == 0 ? "本组已全部剔除" : "确认本组 \(included) 张"
    }

    private func notBirdHere(_ photo: OriginalPhoto) -> Bool {
        if case .probablyNotBird = outings.review?.identifications[photo.id]?.presence { return true }
        return false
    }
    private func sectionTitle(_ text: String, count: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(text).font(AtlasStyle.Scale.body.weight(.semibold))
            if let count { Text(count).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
        }
    }
    /// The same hairline as under "当前", run to the panel's edges.
    private var sectionDivider: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, -16) }

    private func caption(_ text: String) -> some View { Text(text).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.faint) }
    private func keycap(_ key: String) -> some View {
        Text(key).font(AtlasStyle.Scale.keycap).foregroundStyle(AtlasStyle.Palette.soft)
            .frame(minWidth: 18).padding(.horizontal, 4).padding(.vertical, 2)
            .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.photo))
            .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.ink.opacity(0.12), lineWidth: 0.5) }
    }

    /// What has been decided on this photo, in one line of fixed height, so the candidates below never move: "尚未确认", or the
    /// circled check and the species. What can still be done about it is in the tooltip.
    private var judgment: some View {
        let decided = outings.decisions(of: photo), title = decided.map(names.decision).joined(separator: "、")
        return HStack(spacing: 5) {
            if decided.isEmpty { Text("尚未确认").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            else {
                AtlasIcon(symbol: "checkmark.circle", size: 14).foregroundStyle(AtlasStyle.Palette.blue)
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold)).lineLimit(1)
                    // Three species or more no longer fit the panel; then the names matter more than the keys.
                    .atlasTooltip(decided.count > 2 ? title : decided.contains(where: \.isBird) ? "画面中还有其他鸟时，按 ⇧+数字或＋ 添加" : "按数字可改为其他物种")
            }
        }
        .frame(height: 18).padding(.top, 2).accessibilityIdentifier("desk.judgment")
    }

    /// A candidate: its key, name and notes, the likelihood as a number and a thin bar (blue when it is on the checklist), and ＋.
    private func candidateRow(_ number: Int, _ candidate: BirdCandidate) -> some View {
        let title = names.label(candidate.label)
        let note = candidate.recordedOnOuting ? "清单内" : candidate.regionWeight < 1 ? "本地罕见" : nil
        return HStack(spacing: 4) {
            Button { confirm(choice(for: candidate.label), title: title) } label: {
                HStack(spacing: 10) {
                    keycap(String(number))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            // A long name keeps the room: the note goes first, then the name ends in "…" (the full name is in the tooltip).
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) { candidateName(title); if let note { candidateNote(note) } }
                                candidateName(title)
                            }
                            Spacer(minLength: 4)
                            Text(candidate.score < 0.01 ? "<1%" : "\(Int((candidate.score * 100).rounded()))%").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize()
                        }
                        Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 3)
                            .overlay(alignment: .leading) { GeometryReader { proxy in Capsule().fill(candidate.recordedOnOuting ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).frame(width: max(3, proxy.size.width * candidate.score)) } }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(AtlasButtonStyle(kind: .row)).atlasTooltip(title + "  " + candidate.label.scientificName + (note.map { "（\($0)）" } ?? ""))
            Button { confirm(choice(for: candidate.label), title: title, adding: true) } label: { AtlasIcon(symbol: "plus", size: 12).frame(width: 24, height: 24) }
                .buttonStyle(AtlasButtonStyle(kind: .row)).atlasTooltip("添加\(title)，保留已确认的物种（⇧\(number)）").accessibilityLabel("添加\(title)")
        }
        .accessibilityIdentifier("desk.candidate.\(number)")
    }

    private func candidateName(_ title: String) -> some View { Text(title).font(AtlasStyle.Scale.body.weight(.medium)).lineLimit(1) }
    private func candidateNote(_ note: String) -> some View {
        Text(note).font(.system(size: 10.5)).foregroundStyle(note == "本地罕见" ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft).lineLimit(1).fixedSize()
    }

    private func quickButton(_ key: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { keycap(key); Text(title).font(AtlasStyle.Scale.body) }
                .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(AtlasButtonStyle(kind: .row))
    }

    /// The day's checklist, split into species already confirmed in this outing's photos and those not yet seen.
    private func checklist(_ group: OriginalGroup) -> some View {
        let items = outing.species.filter { item in item.taxonID != nil && !group.candidates.contains { $0.label.ebirdCode == item.ebirdCode } }
        let seen = Set((outings.review?.rows ?? []).filter { $0.decidedCount > 0 }.compactMap { $0.species?.ebirdCode })
        let inPhotos = items.filter { $0.ebirdCode.map(seen.contains) == true }, notYet = items.filter { $0.ebirdCode.map(seen.contains) != true }
        return VStack(alignment: .leading, spacing: 6) {
            sectionTitle("当天清单", count: "\(outing.species.count) 种").padding(.top, 6)
            if !inPhotos.isEmpty { checklistGroup("照片中已有 \(inPhotos.count)", inPhotos) }
            if !notYet.isEmpty { checklistGroup("尚未拍到 \(notYet.count)", notYet) }
        }
    }
    private func checklistGroup(_ title: String, _ items: [OutingSpecies]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            caption(title).padding(.top, 4)
            ForEach(items) { item in
                choice(key: nil, title: names.species(item), subtitle: nil, trailing: item.countText, add: { confirm(.taxon(item.taxonID!), title: names.species(item), adding: true) }) { confirm(.taxon(item.taxonID!), title: names.species(item)) }
            }
        }
    }

    private func choice(key: String?, title: String, subtitle: String?, trailing: String?, add: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            choiceButton(key: key, title: title, subtitle: subtitle, trailing: trailing, action: action)
            if let add {
                Button(action: add) { AtlasIcon(symbol: "plus", size: 12).frame(width: 24, height: 24) }
                    .buttonStyle(AtlasButtonStyle(kind: .row)).atlasTooltip("添加\(title)，保留已确认的物种" + (key.map { "（⇧\($0)）" } ?? ""))
                    .accessibilityLabel("添加\(title)")
            }
        }
    }
    private func choiceButton(key: String?, title: String, subtitle: String?, trailing: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let key { keycap(key) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(AtlasStyle.Scale.body).lineLimit(1)
                    if let subtitle { Text(subtitle).font(AtlasStyle.Scale.supporting).italic().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if let trailing { Text(trailing).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit().fixedSize() }
            }.padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(AtlasButtonStyle(kind: .row))
    }

    /// After the last burst: say so near the top, where the photo was, and offer the next step in the same pills as elsewhere.
    private var finished: some View {
        VStack(spacing: 14) {
            AtlasIcon(symbol: "checkmark.circle", size: 36).foregroundStyle(AtlasStyle.Palette.blue)
            Text(picking ? "本批已选片完毕" : "本批已鉴定完毕").font(AtlasStyle.Scale.section)
            // Lightroom keeps the stars it read before and writes them back on its next change to the photo; reopened, it reads the .xmp again.
            Text(picking ? "星级已写入 RAW 旁的 .xmp 文件。Lightroom 若已打开，请重新启动后再编辑这些照片。" : "已确认的结果已保存到资料库；跳过的照片仍保留在出行页。")
                .font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
            HStack(spacing: 10) {
                if !picking { Button("继续选片") { outings.setDeskMode(.pick); deskFocused = true }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)) }
                Button("返回出行") { outings.closeDesk() }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "arrow.uturn.backward"))
            }.padding(.top, 4)
        }
        .padding(.top, 120).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: actions

    private var results: [BirdSpeciesLabel] { names.search(search, labels: outings.labels, region: outings.region) }

    /// A species already on the list keeps its library identity; others are resolved by their eBird code.
    private func choice(for label: BirdSpeciesLabel) -> OriginalChoice {
        outing.species.first { $0.ebirdCode == label.ebirdCode || $0.scientificName == label.scientificName }?.taxonID.map { .taxon($0) } ?? .label(label)
    }
    private func confirm(_ choice: OriginalChoice, title: String, adding: Bool = false) {
        guard !included.isEmpty else { return }
        let photos = included, group = group
        Task { await outings.decide(photos, choice: choice, title: title, group: group, adding: adding) }
    }
    private static let shifted = ["!": "1", "@": "2", "\"": "2", "#": "3", "$": "4", "%": "5"]
    private func handle(digit: String, adding: Bool = false) -> KeyPress.Result {
        guard !searchFocused, let group, let number = Int(digit), !outings.deciding, !outings.looking else { return .ignored }
        if number == 0 { confirm(.notBird, title: "非鸟类"); return .handled }
        guard group.candidates.indices.contains(number - 1) else { return .ignored }
        let label = group.candidates[number - 1].label
        confirm(choice(for: label), title: names.label(label), adding: adding); return .handled
    }
    private func identifyHere() {
        guard let photo, let group, canvas.isShowing(photo.id), !canvas.viewport.visible.isEmpty else { return }
        let place = canvas.viewport.visible
        canvas.hold()
        let adjustment = adjustment
        Task { await outings.identify(photo, within: place, in: group, adjustment: adjustment) }
    }
    /// The same actions as the keys below, for the menu bar's 鉴定 menu.
    private var menuActions: DeskMenuActions {
        DeskMenuActions(picking: picking, typing: searchFocused,
                        mode: { outings.setDeskMode($0); deskFocused = true },
                        candidate: { number, adding in _ = handle(digit: "\(number)", adding: adding) },
                        skip: { outings.deskSkip() }, reject: { toggleCurrent() }, identifyHere: { identifyHere() },
                        search: { outings.deskSearchRequest += 1 },
                        pick: { mark(.picked) }, exclude: { mark(.rejected) }, unflag: { mark(nil) },
                        rate: { pick($0) }, adopt: { $0 ? adoptBurst() : adopt() },
                        toggleView: { canvas.toggle() }, actualSize: { canvas.actualSize(displayScale) }, autoAdjust: { autoAdjust() },
                        back: { outings.closeDesk() })
    }
    /// “/” and the menu's 搜索物种. Asked from code, SwiftUI leaves the keyboard on the desk (which is itself focusable),
    /// so the field's own AppKit view is made the first responder; the focus state follows it.
    private func focusSearch(attempt: Int = 0) {
        searchFocused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0 : 0.12)) {
            // Right after a menu closes the window may not be key yet; the window holding the field is used, and asked once more.
            let windows = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 } + NSApp.windows.filter(\.isVisible)
            guard let (window, field) = windows.lazy.compactMap({ window in Self.searchField(in: window.contentView).map { (window, $0) } }).first else { return }
            if window.firstResponder !== field.currentEditor(), !window.makeFirstResponder(field), attempt < 2 { focusSearch(attempt: attempt + 1) }
        }
    }
    /// Back from the search field to the desk's keys. Set from code alone, the keyboard stayed with the field's editor and no
    /// key reached the desk until a click; the window's SwiftUI view is made the first responder again, then the desk focused.
    private func focusDesk() {
        searchFocused = false
        deskFocused = true
        DispatchQueue.main.async {
            let windows = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 } + NSApp.windows.filter(\.isVisible)
            guard let field = windows.lazy.compactMap({ Self.searchField(in: $0.contentView) }).first, let window = field.window else { return }
            var host: NSView?, view: NSView? = field
            while let current = view { if String(describing: type(of: current)).contains("HostingView") { host = current }; view = current.superview }
            if let host { window.makeFirstResponder(host) }
            deskFocused = true
        }
    }
    private static func searchField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable, field.placeholderString == "搜索中文、英文或学名" { return field }
        for child in view.subviews { if let found = searchField(in: child) { return found } }
        return nil
    }
    /// While typing in the search field every key belongs to the text.
    private func shortcut(_ action: () -> Void) -> KeyPress.Result {
        guard !searchFocused else { return .ignored }
        action(); return .handled
    }
    private func step(_ offset: Int) {
        let list = shown
        guard !list.isEmpty else { return }
        guard let photo, let index = list.firstIndex(where: { $0.id == photo.id }) else { currentID = list[0].id; return }
        currentID = list[min(max(0, index + offset), list.count - 1)].id
    }

    // MARK: picking

    /// 1–5 stars, 0 clears, -1 rejects; then on to the next frame, and the next burst after the last one.
    /// Stars as in Lightroom: giving a photo the stars it already has clears them. Setting stars moves on; clearing stays.
    private func pick(_ value: Int) {
        guard let photo, (0...5).contains(value) else { return }
        let target = value != 0 && outings.rating(of: photo) == value ? 0 : value
        Task {
            guard await outings.rate(photo, target) else { return }
            if target != 0 { advance(from: photo) }
        }
    }
    /// The flag, also as in Lightroom: P picks, X rejects, U clears, and the flag a photo already has toggles off.
    private func mark(_ flag: XMPFlag?) {
        guard let photo else { return }
        let target = flag != nil && outings.flag(of: photo) == flag ? nil : flag
        Task {
            guard await outings.setFlag(photo, target) else { return }
            if target != nil { advance(from: photo) }
        }
    }
    /// Takes the suggestion as this photo's stars and moves on, like pressing its number.
    private func adopt() {
        guard let photo, outings.autoStars(of: photo) != nil, outings.canRate(photo) else { return }
        Task { if await outings.adopt(photo) { advance(from: photo) } }
    }
    private func adoptBurst() {
        guard let group else { return }
        Task { await outings.adoptBurst(group) }
    }
    private func advance(from photo: OriginalPhoto) {
        let list = shown
        if let index = list.firstIndex(where: { $0.id == photo.id }), index + 1 < list.count { currentID = list[index + 1].id }
        else if let desk = outings.desk, desk.index + 1 < desk.groups.count { outings.deskMove(1) }
    }
    private func pickFooter(_ group: OriginalGroup) -> String {
        let rated = group.photos.filter { (outings.rating(of: $0) ?? 0) != 0 }.count
        return "连拍 \(group.photos.count) 张 · 已评 \(rated) 张 · 1–5 评星并前往下一张，0 清除，X 排除 · ←→ 切换照片，↑↓ 切换组"
    }
    /// Pick: this photo's stars and reject in one card, then how the burst is rated so far.
    private func pickPanel(_ group: OriginalGroup) -> some View {
        let current = outings.rating(of: photo) ?? 0, suggested = outings.autoStars(of: photo)
        // Until the person rates the photo, the suggestion shows through the stars in grey.
        let shownStars = current > 0 ? current : suggested ?? 0
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    if outings.canRate(photo) {
                        let flag = outings.flag(of: photo)
                        // The flag first: it is the choice; the stars below are the grade (and later the automatic one).
                        HStack(spacing: 8) {
                            flagButton("留用", key: "P", symbol: "checkmark", on: flag == .picked, tint: AtlasStyle.Palette.blue) { mark(.picked) }
                            flagButton("排除", key: "X", symbol: "xmark", on: flag == .rejected, tint: AtlasStyle.Palette.red) { mark(.rejected) }
                        }
                        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: flag)
                        HStack(spacing: 2) {
                            ForEach(1...5, id: \.self) { value in
                                Button { pick(value) } label: {
                                    AtlasIcon(symbol: value <= shownStars ? "star.fill" : "star", size: 20)
                                        .foregroundStyle(value <= current ? AtlasStyle.Palette.amber : value <= shownStars ? AtlasStyle.Palette.ink.opacity(0.22) : AtlasStyle.Palette.faint)
                                        .frame(width: 34, height: 34).atlasHover(radius: 8).contentShape(.rect)
                                }.buttonStyle(.plain).atlasTooltip(value == current ? "再次点按以清除星级" : "\(value) 星（按 \(value)）").accessibilityLabel("\(value) 星")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: current)
                        automaticRow(group, current: current, suggested: suggested)
                    } else {
                        Text("此照片不是 RAW 格式。Lightroom 不以 .xmp 记录 JPEG、HEIF 的星级和旗标，暂不支持。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
                burstRatings(group)
            }.padding(16)
        }
    }
    /// The suggestion in words, and the two ways to take it. Stars the person gave are never replaced from here.
    private func automaticRow(_ group: OriginalGroup, current: Int, suggested: Int?) -> some View {
        let open = outings.adoptable(group).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("自动").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(AtlasStyle.Palette.soft)
                    .padding(.horizontal, 5).padding(.vertical, 1).overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.ink.opacity(0.2), lineWidth: 1) }
                if let suggested {
                    Text("☆\(suggested)").font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                    Text(autoText(current: current, suggested: suggested)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(outings.measuringStars ? "正在评星…" : "未识别出鸟，不自动评星").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.faint)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("desk.auto")
            if suggested != nil || open > 0 {
                HStack(spacing: 8) {
                    if let suggested, current == 0 {
                        smallButton("采纳 ☆\(suggested)", key: "⏎") { adopt() }.atlasTooltip("将自动星级设为此照片的星级，并前往下一张（⏎）").accessibilityIdentifier("desk.adopt")
                    }
                    if open > 0 {
                        smallButton("整组采纳 \(open) 张", key: "⇧⏎") { adoptBurst() }.atlasTooltip("仅为本组未评星的照片填入自动星级（⇧⏎），可一次撤销").accessibilityIdentifier("desk.adoptBurst")
                    }
                }
            }
        }
        .padding(.top, 4)
    }
    private func autoText(current: Int, suggested: Int) -> String {
        if current > 0 { return current == suggested ? "与已评星级相同" : "已评 ★\(current)，自动星级 ☆\(suggested)" }
        switch outings.autoReason(of: photo) {
        case .best: return "本组最佳"
        case .good: return "鸟体够大且清晰"
        case .fair: return "可用"
        case .small: return "鸟在画面中偏小"
        case .soft: return "鸟不够清晰"
        case nil: return ""
        }
    }
    private func smallButton(_ title: String, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(AtlasStyle.Scale.supporting.weight(.semibold)).lineLimit(1)
                Text(key).font(AtlasStyle.Scale.keycap).opacity(0.6)
            }
            .foregroundStyle(AtlasStyle.Palette.ink).padding(.horizontal, 9).frame(height: 26)
            .background(AtlasStyle.Palette.ink.opacity(0.07), in: .rect(cornerRadius: AtlasStyle.Radius.thumbnail)).atlasHover(radius: 6).contentShape(.rect)
        }.buttonStyle(.plain).fixedSize()
    }

    /// A large toggle for the flag: tinted when set, quiet when not; clicking the set one clears it.
    private func flagButton(_ title: String, key: String, symbol: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                AtlasIcon(symbol: symbol, size: 13)
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
                Spacer(minLength: 2)
                Text(key).font(AtlasStyle.Scale.keycap).opacity(0.7)
            }
            .foregroundStyle(on ? Color.white : tint)
            .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 34)
            .background(on ? tint : tint.opacity(0.14), in: .rect(cornerRadius: AtlasStyle.Radius.control))
            .atlasHover(radius: 8, enabled: !on).contentShape(.rect)
        }
        .buttonStyle(.plain).atlasTooltip(on ? "再次点按以取消（U）" : "\(title)（\(key)）").accessibilityAddTraits(on ? .isSelected : [])
    }

    /// One bar per star level, rejects and unrated, against the burst size.
    private func burstRatings(_ group: OriginalGroup) -> some View {
        let values = group.photos.map { outings.rating(of: $0) ?? 0 }, total = max(1, values.count)
        let flags = group.photos.map { outings.flag(of: $0) }
        let picked: Int = flags.filter { $0 == .picked }.count, rejected: Int = flags.filter { $0 == .rejected }.count
        var rows: [(String, Int, Color)] = [("留用", picked, AtlasStyle.Palette.blue), ("排除", rejected, AtlasStyle.Palette.red)]
        for level in [5, 4, 3, 2, 1] { rows.append(("\(level)★", values.filter { $0 == level }.count, AtlasStyle.Palette.amber)) }
        rows.append(("未评", values.filter { $0 == 0 }.count, AtlasStyle.Palette.soft))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("本组").font(AtlasStyle.Scale.body.weight(.semibold))
                Text("\(values.count) 张 · 已评 \(values.filter { $0 != 0 }.count) · 留用 \(picked)").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
            }
            ForEach(rows, id: \.0) { label, count, tint in
                HStack(spacing: 8) {
                    Text(label).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).frame(width: 30, alignment: .leading)
                    Capsule().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 6)
                        .overlay(alignment: .leading) { GeometryReader { proxy in Capsule().fill(tint).frame(width: proxy.size.width * CGFloat(count) / CGFloat(total)) } }
                    Text("\(count)").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).frame(width: 22, alignment: .trailing)
                }
            }
        }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: values)
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: flags)
    }
    private func toggleCurrent() { if let photo { toggle(photo.id) } }
    private func toggle(_ id: String) { if excluded.remove(id) == nil { excluded.insert(id) } }
}

/// Lightroom's flag on a thumbnail: a blue circled check for picked, a red circled cross for rejected, nothing otherwise.
struct FlagBadge: View {
    let flag: XMPFlag?
    var body: some View {
        if let flag {
            AtlasBadgeIcon(symbol: flag == .picked ? "checkmark" : "xmark", tint: flag == .picked ? AtlasStyle.Palette.blue : AtlasStyle.Palette.red, size: 15).padding(4)
        }
    }
}

/// Stars on a thumbnail as ★1–★5, a suggestion as ☆1–☆5; a reject shows as ✕ and an unrated frame shows nothing.
struct StarBadge: View {
    let value: Int?
    /// A suggestion rather than the person's own stars: a hollow star in grey.
    var automatic = false
    var body: some View {
        if let value, value != 0 {
            // "★4" fits the smallest thumbnails; five stars in a row would wrap.
            // Always over a photo, so fixed bright colors on a dark plate in both appearances.
            Text(value < 0 ? "✕" : (automatic ? "☆" : "★") + "\(value)").font(.system(size: 10.5, weight: .bold)).monospacedDigit()
                .foregroundStyle(automatic ? Color.white.opacity(0.7) : Color(nsColor: AtlasStyle.Palette.rgb(value < 0 ? 0xFF6B5E : 0xF2C14E)))
                .padding(.horizontal, 4).padding(.vertical, 1).background(.black.opacity(0.55), in: .rect(cornerRadius: AtlasStyle.Radius.photo)).padding(5)
        }
    }
}

private struct DeskImage: View {
    @ObservedObject var outings: OutingsModel
    @ObservedObject var canvas: DeskCanvas
    let photo: OriginalPhoto?
    let region: CGRect?
    let adjustment: DeskAdjustment
    @State private var shown: DeskPhotos.Photo?
    /// The adjusted picture and what it was made from; a stale one never shows on another photo.
    @State private var adjusted: (key: AdjustKey, image: CGImage)?
    @State private var shownID: String?
    @State private var failed = false
    /// Never leaves the previous bird on screen beside the next one's candidates.
    private var current: DeskPhotos.Photo? { shownID == photo?.id ? shown : nil }
    private struct AdjustKey: Hashable { let photo: String?; let adjustment: DeskAdjustment }
    private var key: AdjustKey { AdjustKey(photo: current == nil ? nil : shownID, adjustment: adjustment) }
    /// The adjusted copy only while it matches the photo; the original stands in while the first copy is made.
    private var image: CGImage? {
        guard let current else { return nil }
        if adjustment.isNeutral { return current.full }
        if let adjusted, adjusted.key.photo == shownID { return adjusted.image }
        return current.full
    }
    var body: some View {
        DeskCanvasView(canvas: canvas, viewport: canvas.viewport, image: image)
            .background(AtlasStyle.Palette.viewer)
            .overlay { if failed { Text("此照片无法读取。").foregroundStyle(.white.opacity(0.6)) } else if current == nil { ProgressView().controlSize(.small) } }
            .overlay(alignment: .bottomTrailing) {
                if let current, !canvas.viewport.isFitted { DeskNavigator(canvas: canvas, small: current.small).padding(12) }
                else if current != nil, region == nil {
                    Text("未找到鸟的位置，双击可放大查看。").font(AtlasStyle.Scale.supporting).foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8).padding(.vertical, 4).atlasPhotoGlass(.rect(cornerRadius: AtlasStyle.Radius.tag)).padding(12)
                }
            }
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)).padding(.horizontal, 12)
            .task(id: photo?.id) {
                failed = false
                guard let photo, let url = outings.url(photo) else { return }
                let value = await DeskPhotos.shared.photo(url)
                guard !Task.isCancelled, photo.id == self.photo?.id else { return }
                guard let value else { failed = true; shownID = nil; return }
                let view = await outings.deskView(photo, area: region, image: value.full)
                guard !Task.isCancelled, photo.id == self.photo?.id else { return }
                canvas.show(imageSize: CGSize(width: value.full.width, height: value.full.height), region: view, photo: photo.id)
                shown = value; shownID = photo.id
                await outings.preloadDesk(after: photo)
            }
            .onChange(of: region) { _, region in
                guard let photo, let current else { return }
                Task {
                    let view = await outings.deskView(photo, area: region, image: current.full)
                    if photo.id == self.photo?.id, region == self.region { canvas.found(view) }
                }
            }
            // A quick smaller copy follows a slider at once; the full-size one comes when it rests.
            .task(id: key) {
                let key = key
                guard let source = current?.full, !key.adjustment.isNeutral else { adjusted = nil; return }
                if let quick = await Task.detached(priority: .userInitiated, operation: { key.adjustment.render(source, longestSide: 2000) }).value, !Task.isCancelled {
                    adjusted = (key, quick)
                }
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                if let full = await Task.detached(priority: .userInitiated, operation: { key.adjustment.render(source) }).value, !Task.isCancelled { adjusted = (key, full) }
            }
            .accessibilityElement(children: .contain).accessibilityLabel(photo?.stem ?? "")
    }
}

/// One place for how a species is called on the outings pages.
struct OutingNames: Equatable {
    let preference: SpeciesNamePreference
    let common: [String: String]

    func label(_ label: BirdSpeciesLabel) -> String { preference.language() == .english ? label.englishName : common[label.ebirdCode] ?? label.englishName }
    func taxon(_ taxon: TaxonFields) -> String { SpeciesNamePresentation(taxon, preference: preference).primary }
    /// A species created from eBird may have only its English name in the library; eBird's own name in the preferred language fills in.
    func decision(_ decision: OriginalDecision) -> String {
        guard let taxon = decision.taxon else { return "非鸟类" }
        let language = preference.language()
        let local = switch language { case .chinese: taxon.chineseName; case .japanese: taxon.japaneseName; case .english: taxon.englishName }
        if local?.isEmpty != false, language != .english, let code = decision.ebirdCode, let name = common[code] { return name }
        return self.taxon(taxon)
    }
    func species(_ species: OutingSpecies) -> String {
        guard let taxon = species.taxon else { return species.originalName }
        // Without a local name in the preferred language, the name on the user's own checklist is the familiar one.
        let local = switch preference.language() { case .chinese: taxon.chineseName; case .japanese: taxon.japaneseName; case .english: taxon.englishName }
        return local?.isEmpty == false ? self.taxon(taxon) : species.originalName
    }
    func search(_ text: String, labels: [BirdSpeciesLabel], region: BirdRegion? = nil) -> [BirdSpeciesLabel] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines); guard query.count >= (query.unicodeScalars.contains { $0.value > 0x2e80 } ? 1 : 2) else { return [] }
        func rank(_ label: BirdSpeciesLabel) -> Int? {
            guard label.category != "hybrid" else { return nil }
            let fields = [common[label.ebirdCode] ?? "", label.englishName, label.scientificName]
            if fields.contains(where: { $0.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return 0 }
            if fields.contains(where: { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }) { return 1 }
            return fields.contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil } ? 2 : nil
        }
        // An exact name always leads; otherwise birds known from the region come first.
        func away(_ label: BirdSpeciesLabel) -> Int { region.map { ($0.weight(label.ebirdCode) ?? 0) >= 1 ? 0 : $0.weight(label.ebirdCode) != nil ? 1 : 2 } ?? 0 }
        return labels.compactMap { label in rank(label).map { ($0 == 0 ? 0 : 1, away(label), $0, label) } }.sorted { ($0.0, $0.1, $0.2, $0.3.scientificName) < ($1.0, $1.1, $1.2, $1.3.scientificName) }.prefix(8).map(\.3)
    }
}
