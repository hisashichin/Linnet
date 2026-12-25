import NatureAtlasCore
import SwiftUI

/// The parts the two kinds of import share on 整理's right side: three steps — choose a file, check it, done — the first
/// a large drop zone, the check (and a finished import) two columns.
enum ImportPageMetrics {
    /// The first step's drop zone, centred in the right side.
    static let startWidth: CGFloat = 640
    static let startHeight: CGFloat = 300
    /// The check's and a finished import's left column: what was read, the choices, the action at its foot.
    static let sideWidth: CGFloat = 300
    static let stepSize: CGFloat = 18
}

/// The steps across the top of the right side, a hairline under them: the same place on every step.
struct ImportStepsBar: View {
    let current: Int
    var titles = ImportSteps.checklist
    var body: some View {
        ImportSteps(current: current, titles: titles).frame(maxWidth: .infinity).frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
    }
}

/// The check and a finished import, written as 出行 writes an outing: a title row with its action, a row of cards (the
/// choices open the app's own menus), any notes, then the file's own content. The steps sit on top; the title row stays
/// under them while the rest scrolls, so what is being done and its button are in sight however long the list is.
struct ImportPage<Header: View, Content: View>: View {
    var step: Int? = 2
    var titles = ImportSteps.checklist
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @State private var scrolled = false
    /// The page margin that follows the window's width, as the works grid and every other page use.
    @Environment(\.atlasPageInset) private var pageInset
    var body: some View {
        VStack(spacing: 0) {
            if let step { ImportStepsBar(current: step, titles: titles) }
            header.padding(.horizontal, pageInset).padding(.top, 20).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).opacity(scrolled ? 1 : 0) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) { content }
                    .padding(.horizontal, pageInset).padding(.bottom, 28)
            }
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top > 1 }) { _, now in scrolled = now }
        }
    }
}

/// The page's title (one line, shortened in the middle), what it is under it, and its action on the right: every page on
/// 整理's right side starts with it (20 above it, 16 after it), so they all read alike.
struct ImportTitleRow<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .center, spacing: AtlasStyle.Spacing.medium) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(AtlasStyle.Scale.section).foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1).truncationMode(.middle).help(title)
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty { Text(subtitle).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
            }
            Spacer(minLength: 8)
            HStack(spacing: AtlasStyle.Spacing.small) { trailing }.font(AtlasStyle.Scale.body)
        }
        .padding(.bottom, AtlasStyle.Spacing.medium)
    }
}

/// One card in the row under the title, as the four cards of an outing: a small label, the value, a line under it. A card
/// that is a choice shows a chevron and opens the app's floating menu.
struct ImportCard<Menu: View>: View {
    let label: String
    let value: String
    var detail: String? = nil
    var valueColor: Color = AtlasStyle.Palette.ink
    var menuWidth: CGFloat = 280
    var identifier = ""
    /// The menu's rows; given the way to close it, which a single choice calls once chosen (a menu of several ticks stays open).
    @ViewBuilder var menu: (_ close: @escaping () -> Void) -> Menu
    @State private var presented = false
    private var interactive: Bool { !(Menu.self == EmptyView.self) }

    var body: some View {
        Button { presented.toggle() } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(label).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft)
                    Spacer(minLength: 4)
                    if interactive { AtlasIcon(symbol: "chevron.down", size: 10).foregroundStyle(AtlasStyle.Palette.faint) }
                }
                Text(value).font(AtlasStyle.Scale.cardTitle.weight(.medium)).monospacedDigit().foregroundStyle(valueColor).lineLimit(1).truncationMode(.middle)
                Text(detail ?? " ").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit().lineLimit(1)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            .atlasHover(radius: AtlasStyle.Radius.card, enabled: interactive)
            .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        }
        .buttonStyle(.plain).allowsHitTesting(interactive)
        .atlasFloatingMenu(isPresented: $presented, width: menuWidth) {
            AtlasMenuList(rowHeight: AtlasPopoverStyle.rowHeight) { menu { presented = false } }.padding(AtlasPopoverStyle.inset)
        }
        .accessibilityElement(children: .combine).accessibilityLabel(label + L("，") + value)
        .accessibilityIdentifier(identifier)
    }
}

/// The row of cards under the title, equal widths, a gap of the cards' own.
struct ImportCardRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .top, spacing: AtlasStyle.cardGap) { content }.padding(.bottom, AtlasStyle.Spacing.medium)
    }
}

/// A question of two answers on a card of the page: what it is about, what the answer now means, and the app's switch. An
/// answer that cannot be changed here is shown dimmed, with the reason beside it.
struct ImportChoiceRow<Value: Hashable>: View {
    let title: String
    let detail: String
    let items: [(value: Value, title: String)]
    @Binding var selection: Value
    var enabled = true
    var identifier: (Value) -> String = { "\($0)" }
    var body: some View {
        HStack(spacing: AtlasStyle.Spacing.small) {
            Text(title).font(AtlasStyle.Scale.body).fixedSize()
            Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2)
            Spacer(minLength: 8)
            AtlasSegmentedControl(items: items, selection: $selection, identifier: identifier).fixedSize()
                .disabled(!enabled)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        // As a note's: the cards above it have their own room below.
        .padding(.bottom, AtlasStyle.Spacing.small)
        .accessibilityElement(children: .contain)
    }
}

/// A note above the content on a soft card: an icon in its colour, a sentence, and an optional action on the right.
struct ImportNote<Trailing: View>: View {
    let icon: String
    var tint: Color = AtlasStyle.Palette.blue
    let text: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .center, spacing: AtlasStyle.Spacing.small) {
            AtlasIcon(symbol: icon, size: 15).foregroundStyle(AtlasStyle.Palette.text(on: tint))
            Text(text).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(tint == AtlasStyle.Palette.amber ? AtlasStyle.Palette.amber.opacity(0.10) : AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .padding(.bottom, AtlasStyle.Spacing.small)
    }
}

/// The switch above a check's or an import's content: only the outcomes there are (a count of 0 is left out), and no
/// switch at all when there is nothing to tell apart — every line one outcome, or none of the counted ones. Its own
/// spacing: a little under the notes above, 12 before the content.
struct ImportFilterBar<Value: Hashable>: View {
    let all: Value
    let total: Int
    let options: [(value: Value, title: String, count: Int)]
    @Binding var selection: Value
    var identifier: (Value) -> String = { "\($0)" }

    /// The options worth showing; empty when the switch would tell nothing apart.
    static func visible(_ options: [(value: Value, title: String, count: Int)], total: Int) -> [(value: Value, title: String, count: Int)] {
        let present = options.filter { $0.count > 0 }
        if present.isEmpty || (present.count == 1 && present[0].count >= total) { return [] }
        return present
    }
    /// What the content should follow: the chosen outcome while it is still shown, otherwise all of it.
    static func active(_ selection: Value, all: Value, options: [(value: Value, title: String, count: Int)], total: Int) -> Value {
        visible(options, total: total).contains { $0.value == selection } ? selection : all
    }

    var body: some View {
        let shown = Self.visible(options, total: total)
        if !shown.isEmpty {
            AtlasSegmentedControl(items: [(all, L("全部 \(total.grouped)"))] + shown.map { ($0.value, "\($0.title) \($0.count.grouped)") },
                                  selection: $selection, identifier: identifier)
                .fixedSize().padding(.top, AtlasStyle.Spacing.xxs).padding(.bottom, AtlasStyle.Spacing.small)
        }
    }
}

/// What one line of a file or one photo came to: new or already there in grey, changed or a problem in amber.
enum ImportRowState: Equatable {
    case new, existing, changed, problem(String), waiting
    var title: String {
        switch self {
        case .new: L("新增")
        case .existing: L("已存在")
        case .changed: L("有变更")
        case .problem(let title): title
        case .waiting: L("待核对")
        }
    }
    var tone: AtlasStatusTone {
        switch self {
        case .new, .existing, .waiting: .neutral
        case .changed, .problem: .attention
        }
    }
}


/// 选择文件 — 核对 — 完成: done steps are blue with a check, the current one blue with its number, later ones grey.
struct ImportSteps: View {
    let current: Int
    var titles = ImportSteps.checklist
    /// An eBird checklist's steps, and photos' (which are copied or moved, not imported).
    static var checklist: [String] { [L("选择文件"), L("核对内容"), L("导入完成")] }
    static func photos(moving: Bool = false) -> [String] { [L("选择文件"), L("核对内容"), moving ? L("移动完成") : L("复制完成")] }
    var body: some View {
        HStack(spacing: AtlasStyle.Spacing.xs) {
            ForEach(titles.indices, id: \.self) { index in
                let step = index + 1, reached = step <= current
                if index > 0 { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.18)).frame(width: 24, height: 1) }
                HStack(spacing: 6) {
                    Group {
                        if step < current || (step == current && step == titles.count) { AtlasIcon(symbol: "checkmark", size: 10) }
                        else { Text("\(step)").font(AtlasStyle.Scale.label) }
                    }
                    .foregroundStyle(reached ? Color.white : AtlasStyle.Palette.soft)
                    .frame(width: ImportPageMetrics.stepSize, height: ImportPageMetrics.stepSize)
                    .background(reached ? AtlasStyle.Palette.blue : AtlasStyle.Palette.raised, in: .circle)
                    Text(titles[index]).font(AtlasStyle.Scale.body).foregroundStyle(step == current ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(L("第 \(current) 步，共 \(titles.count) 步：\(titles[max(0, min(titles.count - 1, current - 1))])"))
    }
}

/// The first of the three steps, for one kind of import: a large place to drop the file (or click to choose it),
/// what may go in it and any option (the imports so far are in the left column).
struct ImportStartPanel<Options: View>: View {
    let icon: String
    let title: String
    let message: String
    let choose: String
    let identifier: String
    let perform: () -> Void
    var titles = ImportSteps.checklist
    @ViewBuilder var options: Options
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasPageInset) private var pageInset

    var body: some View {
        VStack(spacing: 0) {
            ImportStepsBar(current: 1, titles: titles)
            ScrollView {
            VStack(alignment: .leading, spacing: AtlasStyle.Spacing.medium) {
                Button(action: perform) {
                    VStack(spacing: AtlasStyle.Spacing.small) {
                        AtlasIcon(symbol: icon, size: 22).foregroundStyle(AtlasStyle.Palette.blue)
                            .frame(width: 48, height: 48).background(AtlasStyle.Palette.blue.opacity(0.14), in: .rect(cornerRadius: AtlasStyle.Radius.card))
                        Text(title).font(AtlasStyle.Scale.cardTitle).foregroundStyle(AtlasStyle.Palette.ink)
                        Text(message).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        // The app's pill (`AtlasTintedButtonStyle`), drawn: the whole panel is the button.
                        Text(choose).font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.text(on: AtlasStyle.Palette.blue))
                            .padding(.horizontal, 10).padding(.vertical, 4).background(AtlasStyle.Palette.blue.opacity(0.14), in: .capsule).padding(.top, 6)
                    }
                    .padding(.vertical, 36).padding(.horizontal, 24).frame(maxWidth: .infinity, minHeight: ImportPageMetrics.startHeight)
                    .atlasHover(radius: AtlasStyle.Radius.card)
                    .overlay {
                        RoundedRectangle(cornerRadius: AtlasStyle.Radius.card, style: .continuous)
                            .strokeBorder(AtlasStyle.Palette.ink.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    }
                    .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                }
                .buttonStyle(.plain).disabled(model.isBusy)
                .accessibilityLabel(title + L("，") + choose).accessibilityIdentifier(identifier)
                options
            }
            .padding(.vertical, 40).padding(.horizontal, pageInset)
            .frame(maxWidth: ImportPageMetrics.startWidth).frame(maxWidth: .infinity)
            }
        }
    }
}
