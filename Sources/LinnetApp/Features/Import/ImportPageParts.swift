import LinnetCore
import SwiftUI

enum ImportPageMetrics {
    /// Above a page's title, as on every other page of 添加.
    static let top: CGFloat = 32
}

/// A page behind 添加 (photos of no outing, works not found), written as 出行 writes an outing: a title row with its action, a row of cards (the choices
/// open the app's own menus), any notes, then its own content. The title row stays while the rest scrolls, so what is being
/// done and its button are in sight however long the list is.
struct ImportPage<Header: View, Content: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @State private var scrolled = false
    /// The page margin that follows the window's width, as the works grid and every other page use.
    @Environment(\.atlasPageInset) private var pageInset
    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, pageInset).padding(.top, ImportPageMetrics.top).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).opacity(scrolled ? 1 : 0) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) { content }
                    .padding(.horizontal, pageInset).padding(.bottom, 28)
            }
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top > 1 }) { _, now in scrolled = now }
        }
    }
}

/// The page's title (one line, shortened in the middle), what it is under it, and its action on the right, in the sizes of
/// every page of 添加.
struct ImportTitleRow<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .center, spacing: AtlasStyle.Spacing.medium) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(AtlasStyle.Scale.pageTitle).foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1).truncationMode(.middle).help(title)
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty { Text(subtitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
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
                Text(detail ?? " ").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit().lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

/// The row of cards under the title, one to a column of the page, all as high as the highest.
struct ImportCardRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .top, spacing: AddMetrics.gutter) { content }.fixedSize(horizontal: false, vertical: true)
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
        .padding(.horizontal, AddMetrics.inset).padding(.vertical, 12)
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
