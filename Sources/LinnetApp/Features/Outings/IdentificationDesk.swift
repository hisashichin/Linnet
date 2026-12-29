import AppKit
import LinnetCore
import SwiftUI

/// Finds the SwiftUI view the desk is drawn in, for handing it the keyboard.
@MainActor final class DeskKeyboard {
    fileprivate(set) weak var anchor: NSView?
    func take() {
        guard let anchor, let window = anchor.window else { return }
        var view = anchor.superview
        while let current = view, !String(describing: type(of: current)).contains("HostingView") { view = current.superview }
        if let view, window.firstResponder !== view { window.makeFirstResponder(view) }
    }
}
private struct DeskKeyboardAnchor: NSViewRepresentable {
    let keyboard: DeskKeyboard
    func makeNSView(context: Context) -> NSView { let view = NSView(); keyboard.anchor = view; return view }
    func updateNSView(_ view: NSView, context: Context) { keyboard.anchor = view }
}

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
    /// English names and buttons run longer.
    static var panelWidth: CGFloat { InterfaceLanguage.current == .chinese ? 264 : 308 }
    /// The margin of what stands in the panel, in both modes. Rows that light up under the pointer reach 8 past it, so
    /// their keys and names stand under the headings.
    private static let panelInset: CGFloat = 20
    @State private var showingKeys = false
    /// Brightness for looking and for "识别此处" only, photo by photo, for as long as the desk is open.
    @State private var adjustments: [String: DeskAdjustment] = [:]
    @State private var showingAdjust = false
    @FocusState private var searchFocused: Bool
    /// The search field was asked for (“/”, the menu, a click), rather than handed the keyboard as the desk opened.
    @State private var searchWanted = false
    @State private var keyboard = DeskKeyboard()

    /// The photo on screen could not be read.
    @State private var unreadableID: String?
    /// Nothing is decided about a photo that is not on screen: neither what it shows nor its stars.
    private var blocked: Bool { photo.map { $0.id == unreadableID || outings.isAway($0) } ?? false }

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
                        if blocked { Spacer(minLength: 0) } else { picking ? AnyView(pickPanel(group)) : AnyView(choices(group)) }
                    }.frame(width: Self.panelWidth)
                }
            }
            else { finished }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { DeskKeyboardAnchor(keyboard: keyboard) }
        .focusable().focusEffectDisabled().focused($deskFocused)
        .defaultFocus($deskFocused, true)
        .focusedValue(\.deskMenu, menuActions)
        .onChange(of: outings.deskSearchRequest) { _, _ in
            Task { try? await Task.sleep(for: .milliseconds(60)); focusSearch() }
        }
        // The card that opened the desk still holds the keyboard for a moment; take it once the desk is on screen,
        // so the arrow and number keys work without clicking the photo first. The list of outings lies in a pane with a
        // keyboard of its own: after a click on one of its rows the desk's focus alone left the keys there, and ↑ ↓ went
        // on to open other outings behind the desk (which closed it).
        .task {
            canvas.pressed = { if !showingAdjust { focusDesk() } }
            for delay in [0, 80, 250] {
                try? await Task.sleep(for: .milliseconds(delay))
                if !searchWanted { focusDesk() }
            }
        }
        .onDisappear { Task { await DeskPhotos.shared.clear() } }
        .onChange(of: outings.deskReturn) { _, id in if let id, group?.photos.contains(where: { $0.id == id }) == true { currentID = id } }
        .onChange(of: position) { _, _ in excluded = []; currentID = outings.deskReturn.flatMap { id in group?.photos.contains { $0.id == id } == true ? id : nil }; canvas.reset(); search = ""; if searchFocused { focusDesk() } else { deskFocused = true } }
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
                .accessibilityLabel(L("返回出行")).accessibilityIdentifier("desk.back")
            Spacer(minLength: 8)
            if let error = outings.deskError { Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).lineLimit(2).textSelection(.enabled) }
            else if let message = outings.deskMessage { Text(message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
            AtlasSegmentedControl(items: [(OutingsModel.DeskMode.identify, L("鉴定")), (.pick, L("选片"))],
                                  selection: Binding(get: { desk?.mode ?? .identify }, set: { outings.setDeskMode($0); deskFocused = true })) { $0 == .pick ? "desk.mode.pick" : "desk.mode.identify" }
                .fixedSize().accessibilityIdentifier("desk.mode")
            Button(L("撤销")) { Task { if picking { await outings.undoRating() } else { await outings.undoDecision() } } }
                .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.uturn.backward", height: AtlasStyle.controlHeight))
                .disabled(picking ? outings.ratingUndo.isEmpty : outings.undoStack.isEmpty || outings.deciding)
                .keyboardShortcut("z", modifiers: .command).accessibilityIdentifier("desk.undo")
            Button { showingKeys.toggle() } label: {
                Text("?").font(AtlasStyle.Scale.body.weight(.bold)).foregroundStyle(AtlasStyle.Palette.soft)
                    .frame(width: AtlasStyle.controlHeight, height: AtlasStyle.controlHeight).background(AtlasStyle.Palette.raised, in: .circle)
                    .atlasHover(radius: AtlasStyle.controlHeight / 2).contentShape(.circle)
            }
            .buttonStyle(.plain).atlasTooltip(L("快捷键")).accessibilityLabel(L("键盘快捷键")).accessibilityIdentifier("desk.keys")
            .atlasFloatingMenu(isPresented: $showingKeys, width: nil) { keyHelp }
        }.padding(.horizontal, 16).frame(height: 54)
    }

    /// The viewing area stays neutral dark in both appearances, so the surroundings never tint how a photo's colours read.
    private func viewer(_ group: OriginalGroup) -> some View {
        VStack(spacing: 10) {
            DeskImage(outings: outings, canvas: canvas, photo: photo, region: outings.region(of: photo, in: group), adjustment: adjustment, unreadable: $unreadableID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { if !blocked { zoomControls.padding(.bottom, 14) } }
            // The burst: stars and confirmation on each frame, the current one ringed; its name and where you are on the right, off the photo that is being judged.
            ScrollViewReader { proxy in
                GeometryReader { geometry in
                    let leading = DeskStrip.leading(shown.count, in: geometry.size.width)
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: DeskStrip.gap) {
                            ForEach(shown) { item in strip(item, group: group).id(item.id) }
                        }
                        .padding(.leading, leading).padding(.trailing, DeskStrip.label).frame(minWidth: geometry.size.width, alignment: .leading)
                    }
                }
                .frame(height: 76).scrollIndicators(.never)
                .overlay(alignment: .trailing) {
                    let index = (shown.firstIndex { $0.id == photo?.id } ?? 0) + 1
                    HStack(spacing: 0) {
                        LinearGradient(colors: [AtlasStyle.Palette.viewer.opacity(0), AtlasStyle.Palette.viewer], startPoint: .leading, endPoint: .trailing).frame(width: 36)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(L("\(index) / \(shown.count) 张")).font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                            if let photo {
                                Text([photo.stem, photo.capturedAt.map { String($0.suffix(8)) }].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 10.5)).monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150, alignment: .trailing)
                            }
                            if !picking, included.count < shown.count { Text(L("移出 \(shown.count - included.count)")).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)) }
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

    /// What the burst on screen is and how far through it is: one line in both modes, as high and in the same place, so
    /// that switching between them changes only what lies below. Once confirmed, the circled check and its birds; before
    /// that the batch being gone through (鉴定) or the first candidate (选片), marked 尚未确认.
    private var queue: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading
            if let desk, !desk.groups.isEmpty {
                let fraction = CGFloat(min(desk.index + 1, desk.groups.count)) / CGFloat(desk.groups.count)
                Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 3)
                    .overlay(alignment: .leading) { GeometryReader { proxy in Capsule().fill(AtlasStyle.Palette.blue).frame(width: proxy.size.width * fraction) } }
                    .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: fraction)
            }
        }
        .padding(.horizontal, Self.panelInset).padding(.vertical, 18).accessibilityElement(children: .combine)
    }
    @ViewBuilder private var place: some View {
        if let desk { Text(L("第 \(min(desk.index + 1, desk.groups.count)) / \(desk.groups.count) 组")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize() }
    }
    private var heading: some View {
        let decided = outings.decisions(of: photo)
        let waiting = picking ? group?.candidates.first.map { names.label($0.label) } : desk?.title
        let name = decided.isEmpty ? waiting ?? L("尚未鉴定") : decided.map(names.decision).joined(separator: L("、"))
        let chip = decided.isEmpty && waiting != nil
        let tick = HStack(spacing: 0) { if !decided.isEmpty { AtlasIcon(symbol: "checkmark.circle", size: 15).foregroundStyle(AtlasStyle.Palette.blue).padding(.trailing, 5) } }
        let title = Text(name).font(AtlasStyle.Scale.body.weight(.medium))
        let below = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) { tick; CardName(name: title, full: name) }.frame(height: 18)
            HStack(spacing: 8) {
                if chip { AtlasStatusChip(L("尚未确认"), tone: .neutral).fixedSize() }
                Spacer(minLength: 4)
                place
            }
            .frame(height: 18)
        }
        let beside = HStack(spacing: 0) {
            tick; title.lineLimit(1).fixedSize()
            if chip { AtlasStatusChip(L("尚未确认"), tone: .neutral).fixedSize().padding(.leading, 8) }
            Spacer(minLength: 12)
            place
        }
        .frame(height: 18)
        // A long name keeps a line to itself. In English nearly every one does until it is confirmed, so there it always
        // does: the candidates below stay where they are.
        return Group { if InterfaceLanguage.current == .english { below } else { ViewThatFits(in: .horizontal) { beside; below } } }
        .accessibilityIdentifier("desk.heading")
    }

    /// Every key of the current mode in one place, opened from "?" in the header.
    private var keyHelp: some View {
        let keys: [(String, String)] = picking
            ? [("P", L("留用并前往下一张")), ("X", L("排除并前往下一张")), ("U", L("取消旗标")), ("1–5", L("评星并前往下一张")), ("0", L("清除星级")), ("⏎", L("采纳自动星级并前往下一张")), ("⇧⏎", L("整组采纳（仅填入未评星的照片）")), (L("再按一次"), L("清除同样的星级或旗标")), ("← →", L("切换照片")), ("↑ ↓", L("切换组")), ("F", L("查看全图 / 放大鸟体")), ("Z", L("按实际像素显示")), ("A", L("自动调亮 / 还原")), ("⌘Z", L("撤销")), ("Esc", L("返回出行"))]
            : [("1–5", L("将本组确认为此候选")), ("⇧ 1–5", L("添加物种")), ("0", L("非鸟类")), (L("空格"), L("跳过本组")), ("X", L("移出本组")), ("R", L("识别此处")), ("/", L("搜索物种")), ("← →", L("切换照片")), ("↑ ↓", L("切换组")), ("F", L("查看全图 / 放大鸟体")), ("Z", L("按实际像素显示")), ("A", L("自动调亮 / 还原")), ("⌘Z", L("撤销")), ("Esc", L("返回出行"))]
        return VStack(alignment: .leading, spacing: 7) {
            Text(picking ? L("选片快捷键") : L("鉴定快捷键")).font(AtlasStyle.Scale.body.weight(.semibold)).padding(.bottom, 2)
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
                toolButton(outings.looking ? L("正在识别…") : L("识别此处", as: "button"), key: outings.looking ? nil : "R") { identifyHere() }.disabled(outings.looking || outings.deciding)
                    .atlasTooltip(L("将鸟置于画面中央，按当前画面重新识别")).accessibilityIdentifier("desk.identifyHere")
                toolDivider
            }
            toolButton("−") { canvas.zoom(by: 1 / 1.5) }.accessibilityLabel(L("缩小")).accessibilityIdentifier("desk.zoomOut")
            Text("\(Int((canvas.viewport.scale * displayScale * 100).rounded()))%").monospacedDigit().frame(minWidth: 40).accessibilityIdentifier("desk.zoom")
            toolButton("+") { canvas.zoom(by: 1.5) }.accessibilityLabel(L("放大")).accessibilityIdentifier("desk.zoomIn")
            toolDivider
            toolButton("100%") { canvas.actualSize(displayScale) }.accessibilityIdentifier("desk.actualSize")
            toolDivider
            toolButton(canvas.hasRegion && canvas.mode != .bird ? L("放大鸟体") : L("查看全图"), key: "F") { canvas.toggle() }.accessibilityIdentifier("desk.toggleZoom")
            toolDivider
            toolButton(adjustment.isNeutral ? L("调整") : L("调整 ●")) { showingAdjust.toggle() }
                .atlasTooltip(L("调整曝光、高光和阴影，仅影响显示与识别，不改动原片")).accessibilityIdentifier("desk.adjust")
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
    /// Only the two used with every photo show their key, and quietly; the others say theirs under the pointer and under "?".
    private func toolButton(_ title: String, key: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { Text(title).lineLimit(1).fixedSize(); if let key { Text(verbatim: key).opacity(0.55).accessibilityHidden(true) } }
                .padding(.horizontal, 10).frame(height: 30).atlasHover(radius: 15).contentShape(.rect)
        }.buttonStyle(.plain)
    }
    private var toolDivider: some View { Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 16) }

    private func strip(_ item: OriginalPhoto, group: OriginalGroup) -> some View {
        let isOut = !picking && excluded.contains(item.id), stars = outings.rating(of: item), suggested = picking ? outings.autoStars(of: item) : nil
        return Button { currentID = item.id } label: {
            OriginalThumbnailView(outings: outings, photo: item, region: outings.region(of: item, in: group), side: DeskStrip.side)
                .opacity(isOut ? 0.25 : 1)
                .overlay { if isOut { AtlasIcon(symbol: "xmark", size: 22).foregroundStyle(.white.opacity(0.7)) } }
                .overlay(alignment: .bottomLeading) {
                    if let value = stars ?? suggested, value != 0 { AtlasPhotoTag(on: AtlasStyle.Radius.thumbnail) { StarMark(value: value, automatic: stars == nil) } }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !picking, !outings.decisions(of: item).isEmpty {
                        AtlasBadgeIcon(symbol: "checkmark", tint: AtlasStyle.Palette.blue).padding(4)
                    } else if picking { FlagBadge(flag: outings.flag(of: item)) }
                }
                .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.thumbnail).strokeBorder(photo?.id == item.id ? AtlasStyle.Palette.blue : .clear, lineWidth: 3) }
                .atlasPhotoHover()
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .choose))
        .contextMenu { Button(isOut ? L("移回本组") : L("移出本组")) { toggle(item.id) }; Button(L("在 Finder 中显示")) { outings.reveal(item) } }
        .accessibilityLabel(item.stem + (isOut ? L("，已移出本组") : ""))
    }

    /// Identify, in two sections split by a hairline: the identifier's candidates, then a search and the day's
    /// checklist for anything else. Section titles are one size, sub-groups one smaller, rows plain. Nothing here changes height
    /// when a tag appears or the search takes focus.
    private func choices(_ group: OriginalGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        sectionTitle(L("候选")).atlasTooltip(L("按整组照片和当天清单排序，百分比取本组照片中的最高分"))
                        Spacer(minLength: 4)
                        if let photo, outings.pointedPhotos.contains(photo.id) {
                            // How many photos a key confirms matters more than where the candidates were read, which the button says.
                            if notBirdHere(photo) { Text(L("此处可能不是鸟")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).lineLimit(1) }
                            else { scope }
                            Button(L("恢复自动")) { Task { await outings.identify(photo, within: nil, in: group) } }
                                .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.counterclockwise", height: 22))
                                .disabled(outings.looking).atlasTooltip(L("不按画面位置，重新识别整张照片")).accessibilityIdentifier("desk.automatic")
                        } else { scope }
                    }.frame(height: 22)
                    if group.candidates.isEmpty { Text(L("无候选物种，请搜索或从清单中选择。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                    VStack(spacing: 2) { ForEach(Array(group.candidates.enumerated()), id: \.element.id) { index, candidate in candidateRow(index + 1, candidate) } }
                    HStack(spacing: 6) {
                        quickButton("0", L("非鸟类")) { confirm(.notBird, title: L("非鸟类")) }
                        quickButton(L("空格"), L("跳过")) { outings.deskSkip() }
                    }
                    .padding(.horizontal, -8)
                }
                sectionDivider
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        AtlasIcon(symbol: "magnifyingglass", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                        TextField(L("搜索中文、英文或学名"), text: $search).textFieldStyle(.plain).font(AtlasStyle.Scale.body).focused($searchFocused)
                            .simultaneousGesture(TapGesture().onEnded { searchWanted = true })
                            .onSubmit { if let first = results.first { confirm(choice(for: first), title: names.label(first), adding: NSEvent.modifierFlags.contains(.shift)) } }
                            .accessibilityIdentifier("desk.search")
                        keycap("/").opacity(searchFocused ? 0 : 1)
                    }
                    .padding(.horizontal, 10).frame(height: 30).background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.control))
                    if results.isEmpty, search.count > 1 { Text(L("没有匹配的物种。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                    ForEach(results) { label in
                        choice(key: nil, title: names.label(label), subtitle: label.scientificName, marks: DeskDayLists.marks(nil, label.ebirdCode, label.scientificName), add: { confirm(choice(for: label), title: names.label(label), adding: true) }) { confirm(choice(for: label), title: names.label(label)) }
                    }
                }
                dayLists
            }.padding(Self.panelInset)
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
        guard total > 1 else { return included == 0 && total == 1 ? L("已移出") : nil }
        return included == 0 ? L("本组照片已全部移出") : L("确认本组 \(included) 张")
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
    /// The same hairline as under the heading, run to the panel's edges.
    private var sectionDivider: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, -Self.panelInset) }

    private func caption(_ text: String) -> some View { Text(text).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.faint) }
    private func keycap(_ key: String) -> some View {
        Text(key).font(AtlasStyle.Scale.keycap).foregroundStyle(AtlasStyle.Palette.soft)
            .frame(minWidth: 18).padding(.horizontal, 4).padding(.vertical, 2)
            .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.photo))
            .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.ink.opacity(0.12), lineWidth: 0.5) }
    }

    /// A candidate: its key, name and notes, the likelihood as a number and a thin bar (blue when it is on the checklist), and ＋.
    private func candidateRow(_ number: Int, _ candidate: BirdCandidate) -> some View {
        let title = names.label(candidate.label)
        let note = candidate.recordedOnOuting ? outing.fromPhotos == nil ? L("清单内") : L("本次已有") : candidate.regionWeight < 1 ? L("本地罕见") : nil
        return HStack(spacing: 4) {
            Button { confirm(choice(for: candidate.label), title: title) } label: {
                HStack(spacing: 10) {
                    keycap(String(number))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            // A long name keeps the room: the note goes first, then the name ends in "…" (and is said whole under the pointer).
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) { candidateName(title); if let note { candidateNote(note) } }
                                candidateName(title).fixedSize()
                                candidateName(title).help(title)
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
            .buttonStyle(AtlasButtonStyle(kind: .row))
            addButton(title, marks: DeskDayLists.marks(nil, candidate.label.ebirdCode, candidate.label.scientificName), key: String(number)) { confirm(choice(for: candidate.label), title: title, adding: true) }
        }
        .padding(.horizontal, -8).accessibilityIdentifier("desk.candidate.\(number)")
    }

    private func candidateName(_ title: String) -> some View { Text(title).font(AtlasStyle.Scale.body.weight(.medium)).lineLimit(1) }
    private func candidateNote(_ note: String) -> some View {
        Text(note).font(.system(size: 10.5)).foregroundStyle(note == L("本地罕见") ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft).lineLimit(1).fixedSize()
    }

    private func quickButton(_ key: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { keycap(key); Text(title).font(AtlasStyle.Scale.body) }
                .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(AtlasButtonStyle(kind: .row))
    }

    /// Birds confirmed on this outing's photos though its checklist lacks them, to be chosen again without looking them up;
    /// then the day's checklist, whole and always in the same order, whatever the candidates above are: with those left
    /// out, other birds were missing from it at every burst, and it had fewer than its heading said.
    @ViewBuilder private var dayLists: some View {
        let lists = DeskDayLists(species: outing.species, rows: outings.review?.rows ?? [])
        if !lists.unlisted.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(L("清单外"), count: L("\(lists.unlisted.count) 种"))
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lists.unlisted) { bird in
                        let title = bird.label.map(names.label) ?? bird.taxon.map(names.taxon) ?? ""
                        choice(key: nil, title: title, subtitle: nil, marks: bird.marks, add: { confirm(bird.choice, title: title, adding: true) }) { confirm(bird.choice, title: title) }
                    }
                }
            }
            .accessibilityIdentifier("desk.unlisted")
        }
        // An outing made from photos has no checklist: what stands here was confirmed on its photos.
        if outing.fromPhotos == nil || !outing.species.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(outing.fromPhotos == nil ? L("当天清单") : L("本次出行"), count: L("\(outing.speciesCount) 种"))
                if !lists.confirmed.isEmpty { checklistGroup(L("已确认 \(lists.confirmed.count)"), lists.confirmed) }
                if !lists.open.isEmpty { checklistGroup(L("尚未确认 \(lists.open.count)"), lists.open) }
            }
        }
    }
    private func checklistGroup(_ title: String, _ items: [OutingSpecies]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            caption(title).padding(.top, 4)
            ForEach(items) { item in
                let name = names.species(item)
                if let id = item.taxonID {
                    choice(key: nil, title: name, subtitle: nil, marks: DeskDayLists.marks(id, item.ebirdCode, item.scientificName), add: { confirm(.taxon(id), title: name, adding: true) }) { confirm(.taxon(id), title: name) }
                } else {
                    // Not a species of the library yet: said rather than left out, as the count in the heading has it.
                    choice(key: nil, title: name, subtitle: nil) {}.disabled(true).opacity(0.45)
                        .atlasTooltip(L("此名称尚未对照到物种，请先在“名称待对照”中确认"))
                }
            }
        }
    }

    /// What every photo a click would confirm is already named as, by any of a species' marks (`DeskDayLists.marks`).
    private var marked: Set<String> {
        var shared: Set<String>?
        for photo in included {
            let own = Set(outings.decisions(of: photo).flatMap { DeskDayLists.marks($0.taxonID, $0.ebirdCode, $0.taxon?.scientificName) })
            shared = shared?.intersection(own) ?? own
            if shared?.isEmpty == true { break }
        }
        return shared ?? []
    }
    /// ＋ at the end of a species' row; a check once these photos have the species, where another click would add nothing.
    @ViewBuilder private func addButton(_ title: String, marks: Set<String>, key: String? = nil, action: @escaping () -> Void) -> some View {
        if marked.isDisjoint(with: marks) {
            Button(action: action) { AtlasIcon(symbol: "plus", size: 12).frame(width: 24, height: 24) }
                .buttonStyle(AtlasButtonStyle(kind: .row)).atlasTooltip(L("添加\(title)，保留已确认的物种") + (key.map { L("（⇧\($0)）") } ?? ""))
                .accessibilityLabel(L("添加\(title)"))
        } else {
            AtlasIcon(symbol: "checkmark.circle", size: 12).foregroundStyle(AtlasStyle.Palette.blue).frame(width: 24, height: 24).accessibilityLabel(L("已确认"))
        }
    }

    private func choice(key: String?, title: String, subtitle: String?, marks: Set<String> = [], add: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            choiceButton(key: key, title: title, subtitle: subtitle, action: action)
            if let add { addButton(title, marks: marks, key: key, action: add) }
        }
        .padding(.horizontal, -8)
    }
    private func choiceButton(key: String?, title: String, subtitle: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let key { keycap(key) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(AtlasStyle.Scale.body).lineLimit(1)
                    if let subtitle { Text(subtitle).font(AtlasStyle.Scale.supporting).italic().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                }
            }.padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(AtlasButtonStyle(kind: .row))
    }

    /// After the last burst: say so near the top, where the photo was, and offer the next step in the same pills as elsewhere.
    private var finished: some View {
        VStack(spacing: 14) {
            AtlasIcon(symbol: "checkmark.circle", size: 36).foregroundStyle(AtlasStyle.Palette.blue)
            Text(picking ? L("本批已选片完毕") : L("本批已鉴定完毕")).font(AtlasStyle.Scale.section)
            // Lightroom keeps the stars it read before and writes them back on its next change to the photo; reopened, it reads the .xmp again.
            Text(picking ? outings.photos.allSatisfy(OutingsModel.marksInApp) ? L("星级和旗标已保存在 App 中。") : L("星级已写入 RAW 旁的 .xmp 文件。Lightroom 若已打开，请重新启动后再编辑这些照片。") : L("结果已保存；跳过的照片可在出行页继续鉴定。"))
                .font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
            HStack(spacing: 10) {
                if !picking { Button(L("继续选片")) { outings.setDeskMode(.pick); deskFocused = true }.buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")) }
                Button(L("返回出行")) { outings.closeDesk() }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.left"))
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
        guard !included.isEmpty, !blocked else { return }
        let photos = included, group = group
        Task { await outings.decide(photos, choice: choice, title: title, group: group, adding: adding) }
    }
    private static let shifted = ["!": "1", "@": "2", "\"": "2", "#": "3", "$": "4", "%": "5"]
    private func handle(digit: String, adding: Bool = false) -> KeyPress.Result {
        guard !searchFocused, !blocked, let group, let number = Int(digit), !outings.deciding, !outings.looking else { return .ignored }
        if number == 0 { confirm(.notBird, title: L("非鸟类")); return .handled }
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
        searchWanted = true
        searchFocused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0 : 0.12)) {
            // Right after a menu closes the window may not be key yet; the window holding the field is used, and asked once more.
            let windows = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 } + NSApp.windows.filter(\.isVisible)
            guard let (window, field) = windows.lazy.compactMap({ window in Self.searchField(in: window.contentView).map { (window, $0) } }).first else { return }
            if window.firstResponder !== field.currentEditor(), !window.makeFirstResponder(field), attempt < 2 { focusSearch(attempt: attempt + 1) }
        }
    }
    /// Gives the desk the keys, from the search field or from another pane. Set from code alone, the keyboard stays where it
    /// was and no key reaches the desk; the desk's own SwiftUI view is made the first responder, then the desk focused.
    private func focusDesk() {
        searchWanted = false
        searchFocused = false
        keyboard.take()
        deskFocused = true
        DispatchQueue.main.async { if !searchWanted { deskFocused = true } }
    }
    private static func searchField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable, field.placeholderString == L("搜索中文、英文或学名") { return field }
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
        guard let photo, !blocked, (0...5).contains(value) else { return }
        let target = value != 0 && outings.rating(of: photo) == value ? 0 : value
        Task {
            guard await outings.rate(photo, target) else { return }
            if target != 0 { advance(from: photo) }
        }
    }
    /// The flag, also as in Lightroom: P picks, X rejects, U clears, and the flag a photo already has toggles off.
    private func mark(_ flag: XMPFlag?) {
        guard let photo, !blocked else { return }
        let target = flag != nil && outings.flag(of: photo) == flag ? nil : flag
        Task {
            guard await outings.setFlag(photo, target) else { return }
            if target != nil { advance(from: photo) }
        }
    }
    /// Takes the suggestion as this photo's stars and moves on, like pressing its number.
    private func adopt() {
        guard let photo, !blocked, outings.autoStars(of: photo) != nil else { return }
        Task { if await outings.adopt(photo) { advance(from: photo) } }
    }
    private func adoptBurst() {
        guard let group, !blocked else { return }
        Task { await outings.adoptBurst(group) }
    }
    private func advance(from photo: OriginalPhoto) {
        let list = shown
        if let index = list.firstIndex(where: { $0.id == photo.id }), index + 1 < list.count { currentID = list[index + 1].id }
        else if let desk = outings.desk, desk.index + 1 < desk.groups.count { outings.deskMove(1) }
    }
    /// Pick, in two parts split by a hairline: this photo's flag and stars, then what has been chosen in the burst.
    private func pickPanel(_ group: OriginalGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let photo { photoMarks(photo).padding(Self.panelInset) }
                Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1)
                burstMarks(group).padding(Self.panelInset)
            }
        }
    }
    /// The flag first: it is the choice; the stars below are the grade, then the suggested one.
    private func photoMarks(_ photo: OriginalPhoto) -> some View {
        let flag = outings.flag(of: photo), current = max(0, outings.rating(of: photo) ?? 0)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                FlagButton(title: L("留用"), symbol: "checkmark", on: flag == .picked, tint: AtlasStyle.Palette.blue) { mark(.picked) }
                FlagButton(title: L("排除"), symbol: "xmark", on: flag == .rejected, tint: AtlasStyle.Palette.red) { mark(.rejected) }
            }
            .transaction(value: photo.id) { $0.animation = nil }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: flag)
            starBar(current, of: photo).padding(.top, 14)
            automaticRow(photo, current: current).padding(.top, 18)
            if OutingsModel.marksInApp(photo) {
                Text(L("星级和旗标只保存在 App 中，Lightroom 无法读取")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
        }
    }
    /// The five stars on one bar, which deepens with each of them: how good a frame was judged shows before its stars are counted.
    /// Going on to the next photo shows that photo's own marks at once: faded over, the stars just given to the last one
    /// lit up on the next for a moment.
    private func starBar(_ current: Int, of photo: OriginalPhoto) -> some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { value in
                Button { pick(value) } label: {
                    AtlasIcon(symbol: "star.fill", size: 18).foregroundStyle(value <= current ? AtlasStyle.Palette.amber : AtlasStyle.Palette.ink.opacity(0.22))
                        .frame(width: 30, height: 30).atlasHover(radius: AtlasStyle.Radius.thumbnail)
                        // The plate is square; the click takes the bar's full height and the gaps, so none falls between two stars.
                        .padding(.horizontal, 2).frame(height: 36).contentShape(.rect).padding(.horizontal, -2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("\(value) 星")).accessibilityAddTraits(value == current ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity).frame(height: 36)
        .background(current > 0 ? AtlasStyle.Palette.amber.opacity([0.10, 0.16, 0.23, 0.31, 0.40][min(current, 5) - 1]) : AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
        .transaction(value: photo.id) { $0.animation = nil }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: current)
    }
    /// The suggestion in words, and its button while the photo has no stars: those the person gave are never replaced from here.
    private func automaticRow(_ photo: OriginalPhoto, current: Int) -> some View {
        HStack(spacing: 6) {
            if let suggested = outings.autoStars(of: photo) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L("自动"))
                    Text(verbatim: "☆\(suggested)").font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.ink)
                    Text(reason(photo)).lineLimit(2)
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("desk.auto")
                Spacer(minLength: 4)
                if current == 0 {
                    Button(L("采纳")) { adopt() }.buttonStyle(AtlasTintedButtonStyle(height: 26))
                        .accessibilityIdentifier("desk.adopt")
                }
            } else {
                Text(!outings.awaitsStars(photo) ? L("未识别出鸟，不自动评星") : outings.measuringStars ? L("正在评星…") : L("尚未自动评星")).foregroundStyle(AtlasStyle.Palette.faint).lineLimit(2)
                    .accessibilityIdentifier("desk.auto")
            }
        }
        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).frame(minHeight: 26)
    }
    private func reason(_ photo: OriginalPhoto) -> String {
        switch outings.autoReason(of: photo) {
        case .best: return L("本组最佳")
        case .good: return L("鸟体较大且清晰")
        case .fair: return L("尚可")
        case .small: return L("鸟体在画面中偏小")
        case .soft: return L("鸟体不够清晰")
        case nil: return ""
        }
    }

    /// The burst: whether it counts as picked (one photo with stars or a flag is enough, as the outing page counts it), how
    /// many of each, and the suggestions for the photos without stars.
    private func burstMarks(_ group: OriginalGroup) -> some View {
        let flags = group.photos.map { outings.flag(of: $0) }, rated = group.photos.filter { (outings.rating(of: $0) ?? 0) > 0 }.count
        let counts = [(L("留用", as: "count"), flags.filter { $0 == .picked }.count), (L("排除", as: "count"), flags.filter { $0 == .rejected }.count), (L("评星", as: "count"), rated)].filter { $0.1 > 0 }
        let open = outings.adoptable(group).count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(L("本组")).font(AtlasStyle.Scale.body.weight(.semibold))
                Text(L("\(group.photos.count) 张")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                Spacer(minLength: 4)
                if outings.isPicked(group) {
                    HStack(spacing: 4) { AtlasIcon(symbol: "checkmark.circle", size: 12); Text(L("已选片")) }
                        .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue).fixedSize().accessibilityIdentifier("desk.burstPicked")
                }
            }
            if !counts.isEmpty {
                HStack(spacing: 16) {
                    ForEach(counts, id: \.0) { label, count in
                        HStack(spacing: 4) { Text(label).foregroundStyle(AtlasStyle.Palette.soft); Text(verbatim: "\(count)").fontWeight(.semibold).monospacedDigit() }
                    }
                }
                .font(AtlasStyle.Scale.supporting).lineLimit(1).padding(.top, 14).accessibilityElement(children: .combine)
            }
            // A photo alone has its own button above.
            if open > 0, group.photos.count > 1 {
                Button(open == group.photos.count ? L("采纳整组 \(open) 张的自动星级") : rated > 0 ? L("采纳其余 \(open) 张的自动星级") : L("采纳 \(open) 张的自动星级")) { adoptBurst() }
                    .buttonStyle(AtlasTintedButtonStyle(height: 26)).padding(.top, 18)
                    .accessibilityIdentifier("desk.adoptBurst")
            }
        }
        .transaction(value: group.id) { $0.animation = nil }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: counts.map(\.1))
    }
    private func toggleCurrent() { if let photo { toggle(photo.id) } }
    private func toggle(_ id: String) { if excluded.remove(id) == nil { excluded.insert(id) } }
}

/// A large toggle for the flag: grey until it is set, as the star bar below it is, so a photo that has been judged stands
/// out from one that has not. Clicking the set one clears it. Its key is in "?" and the menu.
private struct FlagButton: View {
    let title: String
    let symbol: String
    let on: Bool
    let tint: Color
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                AtlasIcon(symbol: symbol, size: 12)
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
            }
            .frame(maxWidth: .infinity).frame(height: 36)
            .foregroundStyle(on ? Color.white : hovered ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
            .background(on ? tint : AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
            .atlasHover(enabled: !on).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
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

/// Stars in a photo's tag as ★1–★5, a suggestion as ☆1–☆5; a reject shows as ✕ and an unrated frame shows nothing.
struct StarMark: View {
    let value: Int?
    /// A suggestion rather than the person's own stars: a hollow star in grey.
    var automatic = false
    var body: some View {
        if let value, value != 0 {
            // "★4" fits the smallest thumbnails; five stars in a row would wrap.
            // Always over a photo, so fixed bright colors on a dark plate in both appearances.
            Text(value < 0 ? "✕" : (automatic ? "☆" : "★") + "\(value)")
                .foregroundStyle(automatic ? Color.white.opacity(0.85) : Color(nsColor: AtlasStyle.Palette.rgb(value < 0 ? 0xFF8A80 : 0xFFD363)))
        }
    }
}

private struct DeskImage: View {
    @ObservedObject var outings: OutingsModel
    @ObservedObject var canvas: DeskCanvas
    let photo: OriginalPhoto?
    let region: CGRect?
    let adjustment: DeskAdjustment
    @Binding var unreadable: String?
    @ObservedObject private var contents = PhotoContents.shared
    @State private var tries = 0
    @State private var shown: DeskPhotos.Photo?
    /// The adjusted picture and what it was made from; a stale one never shows on another photo.
    @State private var adjusted: (key: AdjustKey, image: CGImage)?
    @State private var shownID: String?
    private var failed: Bool { photo.map { $0.id == unreadable } ?? false }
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
    /// Why there is no picture, and what brings it back.
    private var missing: some View {
        let folder = outings.missing.first(where: \.holdsOriginals)?.ofOriginals
        return VStack(spacing: 8) {
            AtlasIcon(symbol: "photo.badge.exclamationmark", size: 36).foregroundStyle(.white.opacity(0.4)).padding(.bottom, 4)
            Text(folder?.title ?? L("此照片无法读取")).font(AtlasStyle.Scale.cardTitle).foregroundStyle(.white.opacity(0.9))
            if let folder { Text(folder.advice).font(AtlasStyle.Scale.body).foregroundStyle(.white.opacity(0.6)) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 420).accessibilityElement(children: .combine).accessibilityIdentifier("desk.unreadable")
    }
    var body: some View {
        DeskCanvasView(canvas: canvas, viewport: canvas.viewport, image: image)
            .background(AtlasStyle.Palette.viewer)
            .overlay { if failed { missing } else if current == nil { ProgressView().controlSize(.small) } }
            .overlay(alignment: .bottomTrailing) {
                if let current, !canvas.viewport.isFitted { DeskNavigator(canvas: canvas, small: current.small).padding(12) }
                else if current != nil, region == nil {
                    Text(L("未找到鸟的位置，双击可放大查看。")).font(AtlasStyle.Scale.supporting).foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8).padding(.vertical, 4).atlasPhotoGlass(.rect(cornerRadius: AtlasStyle.Radius.tag)).padding(12)
                }
            }
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)).padding(.horizontal, 12)
            .onChange(of: contents.disks) { _, _ in if failed { tries += 1 } }
            .task(id: "\(photo?.id ?? "")|\(tries)") {
                guard let photo, let url = outings.url(photo) else { return }
                let value = await DeskPhotos.shared.photo(url)
                guard !Task.isCancelled, photo.id == self.photo?.id else { return }
                unreadable = value == nil ? photo.id : nil
                guard let value else { shownID = nil; return }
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
/// The lists under the desk's search: the birds confirmed off the checklist, and the checklist itself in two parts that
/// together are all of it.
struct DeskDayLists {
    struct Unlisted: Identifiable { let id: String, choice: OriginalChoice, label: BirdSpeciesLabel?, taxon: TaxonFields?, marks: Set<String> }
    let unlisted: [Unlisted]
    let confirmed: [OutingSpecies]
    let open: [OutingSpecies]
    init(species: [OutingSpecies], rows: [OutingSpeciesRow]) {
        // A name eBird counts as no species ("Anas sp.") is none to choose.
        let countable = species.filter { $0.uncountedAs == nil }, seen = Set(rows.filter(\.isConfirmed).compactMap { $0.species?.id })
        confirmed = countable.filter { seen.contains($0.id) }; open = countable.filter { !seen.contains($0.id) }
        // By scientific name, so a bird keeps its place however many photos it gets.
        unlisted = rows.filter { $0.species == nil && $0.isConfirmed }.compactMap { row in
            let taxon = row.groups.lazy.compactMap { $0.decision }.first { $0.taxonID != nil }
            guard let choice = (taxon?.taxonID).map(OriginalChoice.taxon) ?? row.label.map(OriginalChoice.label) else { return nil }
            return Unlisted(id: row.id, choice: choice, label: row.label, taxon: taxon?.taxon ?? row.decidedTaxon,
                            marks: Self.marks(taxon?.taxonID, row.label?.ebirdCode ?? taxon?.ebirdCode, row.label?.scientificName ?? row.decidedTaxon?.scientificName))
        }.sorted { ($0.label?.scientificName ?? $0.taxon?.scientificName ?? "", $0.id) < ($1.label?.scientificName ?? $1.taxon?.scientificName ?? "", $1.id) }
    }
    /// What tells a species by whichever of its names is at hand: the library's own identity, eBird's code, the scientific name.
    static func marks(_ taxonID: UUID?, _ code: String?, _ scientificName: String?) -> Set<String> { Set([taxonID?.uuidString, code, scientificName].compactMap { $0 }.filter { !$0.isEmpty }) }
}

struct OutingNames: Equatable {
    let preference: SpeciesNamePreference
    let common: [String: String]

    func label(_ label: BirdSpeciesLabel) -> String { preference.language() == .english ? label.englishName : common[label.ebirdCode] ?? label.englishName }
    func taxon(_ taxon: TaxonFields) -> String { SpeciesNamePresentation(taxon, preference: preference).primary }
    /// A species created from eBird may have only its English name in the library; eBird's own name in the preferred language fills in.
    func decision(_ decision: OriginalDecision) -> String {
        decision.taxon.map { taxon($0, code: decision.ebirdCode) } ?? L("非鸟类")
    }
    func taxon(_ taxon: TaxonFields, code: String?) -> String {
        let language = preference.language()
        let local = switch language { case .chinese: taxon.chineseName; case .japanese: taxon.japaneseName; case .english: taxon.englishName }
        if local?.isEmpty != false, language != .english, let code, let name = common[code] { return name }
        return self.taxon(taxon)
    }
    func species(_ species: OutingSpecies) -> String {
        guard let taxon = species.taxon else { return species.originalName }
        // Without a local name in the preferred language, the name on the user's own checklist is the familiar one, if it is in that language.
        let local = switch preference.language() { case .chinese: taxon.chineseName; case .japanese: taxon.japaneseName; case .english: taxon.englishName }
        if local?.isEmpty == false { return self.taxon(taxon) }
        // One in another language, or an outing made from photos, which has only the English one: eBird's own is asked instead.
        if !preference.language().writes(species.originalName) || species.originalName == taxon.englishName || species.originalName == taxon.scientificName, let code = species.ebirdCode, let name = common[code] { return name }
        return species.originalName
    }
    func search(_ text: String, labels: [BirdSpeciesLabel], region: BirdRegion? = nil) -> [BirdSpeciesLabel] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines); guard query.count >= (query.unicodeScalars.contains { $0.value > 0x2e80 } ? 1 : 2) else { return [] }
        let wanted = BirdNameIndex.folded(query), typed = PinyinName.query(query); guard !wanted.isEmpty else { return [] }
        // An exact name always leads; otherwise birds known from the region come first.
        func away(_ label: BirdSpeciesLabel) -> Int { region.map { ($0.weight(label.ebirdCode) ?? 0) >= 1 ? 0 : $0.weight(label.ebirdCode) != nil ? 1 : 2 } ?? 0 }
        return BirdNameIndex.shared.entries(labels, common: common).compactMap { entry in
            entry.rank(wanted, pinyin: typed).map { ($0 == 0 ? 0 : 1, away(entry.label), $0, entry.label) }
        }.sorted { ($0.0, $0.1, $0.2, $0.3.scientificName) < ($1.0, $1.1, $1.2, $1.3.scientificName) }.prefix(8).map(\.3)
    }
}

/// eBird's 11,000 species by their names, folded once (case, accents and width) and kept. A search field asks again each
/// time its page is drawn: comparing the names as they are took 0.2 seconds of the main thread for each, so naming a photo
/// with a word still in the field froze the window for seconds.
final class BirdNameIndex: @unchecked Sendable {
    struct Entry {
        let label: BirdSpeciesLabel
        fileprivate let names: [[UInt8]]
        fileprivate let pinyin: PinyinName?
        /// 0 the whole name, 1 its beginning, 2 within it, 3 and 4 the same typed in pinyin; nil when no name has it.
        fileprivate func rank(_ query: [UInt8], pinyin typed: [UInt8]?) -> Int? {
            var best: Int?
            for name in names where name.count >= query.count {
                guard let place = name.withUnsafeBytes({ whole in query.withUnsafeBytes { part in
                    memmem(whole.baseAddress!, whole.count, part.baseAddress!, part.count).map { UnsafeRawPointer($0) - whole.baseAddress! }
                } }) else { continue }
                if place == 0, name.count == query.count { return 0 }
                best = min(best ?? 2, place == 0 ? 1 : 2)
            }
            if best == nil, let typed, let found = pinyin?.rank(typed) { return found == 0 ? 0 : found + 2 }
            return best
        }
    }
    static let shared = BirdNameIndex()
    static func folded(_ text: String) -> [UInt8] { Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).precomposedStringWithCanonicalMapping.utf8) }

    private let lock = NSLock()
    private var kept: (labels: [BirdSpeciesLabel], common: [String: String], entries: [Entry])?
    func entries(_ labels: [BirdSpeciesLabel], common: [String: String]) -> [Entry] {
        lock.lock(); defer { lock.unlock() }
        // The same list and names compare at once: they share their storage.
        if let kept, kept.labels == labels, kept.common == common { return kept.entries }
        let entries = labels.filter { $0.category != "hybrid" }.map { label in
            Entry(label: label, names: [common[label.ebirdCode] ?? "", label.englishName, label.scientificName].filter { !$0.isEmpty }.map(Self.folded),
                  pinyin: common[label.ebirdCode].flatMap(PinyinName.init))
        }
        kept = (labels, common, entries)
        return entries
    }
}

/// The burst along the foot of the desk: in the middle of the photo above it, as the viewer's strip is, while there is room
/// for that beside the photo's name at the right; a longer one starts at the left edge and scrolls.
enum DeskStrip {
    static let side: CGFloat = 72, gap: CGFloat = 6, edge: CGFloat = 12, label: CGFloat = 170
    static func leading(_ count: Int, in width: CGFloat) -> CGFloat {
        let photos = CGFloat(count) * side + CGFloat(max(0, count - 1)) * gap
        return photos + label * 2 <= width ? ((width - photos) / 2).rounded() : edge
    }
}
