import LinnetCore
import SwiftUI

/// What the screens of 添加 share. They speak to someone who has never used the app: one thing on a screen, large pictures,
/// and the next step always in sight.
///
/// The grid: four columns with 16 between them, as wide together as the content. Each way in, each photo's card takes two;
/// each of the latest takes one; a day's pictures end where a column ends, and its words begin where the next one begins.
enum AddMetrics {
    static let columns = 4
    static let gutter: CGFloat = 16
    /// How wide so many columns are, of a content this wide.
    static func width(_ count: Int, of content: CGFloat) -> CGFloat {
        let column = (content - gutter * CGFloat(columns - 1)) / CGFloat(columns)
        return column * CGFloat(count) + gutter * CGFloat(max(0, count - 1))
    }
    /// The widest the content gets, centred in the page.
    static let width: CGFloat = 880
    static let margin: CGFloat = 28
    /// From a card's edge to what is in it: 16, and 12 in the low cards and the lines of a list with a picture.
    static let inset: CGFloat = 16
    static let smallInset: CGFloat = 12
    /// From a title to what is under it, wherever a screen has one.
    static let lead: CGFloat = 24
    /// The same under the title row of a page behind it (`ImportTitleRow`), which leaves 16 of it already.
    static let leadInPage = lead - AtlasStyle.Spacing.medium
    /// A line of a list with a picture, 60 by 44: as much above and below it as before it.
    static let line: CGFloat = 68
    static let thumbnail = CGSize(width: 60, height: 44)
    /// Where the words of such a line begin.
    static let words: CGFloat = smallInset + thumbnail.width + 12
    /// A page lower than this is the smallest window's: the pictures give way, so both ways in stay in view.
    static let low: CGFloat = 660
    /// What a checklist lies on, as deep as the picture beside it.
    static let ground = AtlasStyle.Palette.adaptive(dark: 0x31443B, light: 0xCFE0CF)
    static let sheet = AtlasStyle.Palette.adaptive(dark: 0x2F2F2F, light: 0xFFFFFF)
}

private struct AddIsLowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// The page stands in the smallest window.
    var addIsLow: Bool { get { self[AddIsLowKey.self] } set { self[AddIsLowKey.self] = newValue } }
}

/// One screen: its content in the middle of the page's width (and height, when `centred`), what goes on standing at its foot
/// however long the content is.
struct AddFrame<Content: View, Footer: View>: View {
    var centred = false
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @State private var height: CGFloat = 0
    /// The page's own, not what its foot leaves: the options opening there moved the title and made the pictures smaller.
    @State private var whole: CGFloat = 0
    @State private var hidden = false
    private var hasFooter: Bool { Footer.self != EmptyView.self }
    var body: some View {
        let low = whole > 0 && whole < AddMetrics.low
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: AddMetrics.width, alignment: .leading)
                    .padding(.horizontal, AddMetrics.margin).padding(.vertical, low ? 24 : ImportPageMetrics.top)
                    .frame(maxWidth: .infinity, minHeight: height, alignment: centred ? .center : .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentSize.height - $0.contentOffset.y - $0.containerSize.height > 1 }) { _, more in hidden = more }
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height = $0 }
            if hasFooter {
                footer.frame(maxWidth: AddMetrics.width).padding(.horizontal, AddMetrics.margin).padding(.vertical, 16).frame(maxWidth: .infinity)
                    // More of the list runs under it.
                    .overlay(alignment: .top) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).opacity(hidden ? 1 : 0) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { whole = $0 }
        .environment(\.addIsLow, low)
    }
}
/// The room between a title and what is under it, with notes in it when there are any: a gap kept for notes that are not
/// there pushed the content down, on each page by another amount.
struct AddNotes: Layout {
    var lead = AddMetrics.lead
    var spacing: CGFloat = 0
    /// Under the last of them; a note has 12 of its own.
    var after: CGFloat = 4
    private func heights(_ width: CGFloat?, _ subviews: Subviews) -> [CGFloat] { subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height } }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let shown = heights(proposal.width, subviews).filter { $0 > 0 }
        return CGSize(width: proposal.width ?? AddMetrics.width, height: lead + (shown.isEmpty ? 0 : shown.reduce(0, +) + spacing * CGFloat(shown.count - 1) + after))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY + lead
        for (view, height) in zip(subviews, heights(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
            if height > 0 { y += height + spacing }
        }
    }
}
/// On a centred screen, what is one thing alone: over the two columns in the middle.
struct AddMiddle: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? AddMetrics.width, inner = ProposedViewSize(width: AddMetrics.width(2, of: width), height: nil)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(inner).height }.max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: ProposedViewSize(width: AddMetrics.width(2, of: bounds.width), height: nil)) }
    }
}
extension AddFrame where Footer == EmptyView {
    init(centred: Bool = false, @ViewBuilder content: () -> Content) { self.init(centred: centred, content: content) { EmptyView() } }
}

/// A screen's title with a line under it.
struct AddTitle: View {
    let title: String
    var subtitle: String = ""
    var centred = false
    var body: some View {
        VStack(alignment: centred ? .center : .leading, spacing: 6) {
            Text(title).font(AtlasStyle.Scale.pageTitle).accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty { Text(subtitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft) }
        }
        .monospacedDigit().multilineTextAlignment(centred ? .center : .leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
    }
}

/// The one or two buttons a screen of 添加 ends with, 32 high; every other button there is the app's own pill
/// (`AtlasTintedButtonStyle`, 24 high). Solid blue is what the screen is for.
struct AddActionStyle: ButtonStyle {
    var main = false
    var symbol: String? = nil
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, main: main, symbol: symbol) }
    private struct Pill: View {
        let configuration: ButtonStyleConfiguration
        let main: Bool
        let symbol: String?
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        private var plate: Color {
            let pressed = configuration.isPressed
            return main ? AtlasStyle.Palette.blue.opacity(pressed ? 0.78 : hovered && enabled ? 0.88 : 1)
                : AtlasStyle.Palette.ink.opacity(pressed ? AtlasStyle.Fill.press : hovered ? AtlasStyle.Fill.hover : AtlasStyle.Fill.rest)
        }
        var body: some View {
            HStack(spacing: 5) {
                configuration.label
                if let symbol { AtlasIcon(symbol: symbol, size: 10) }
            }
            .font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(main ? Color.white : AtlasStyle.Palette.ink)
            .padding(.horizontal, 18).frame(height: 32)
            .background(plate, in: .capsule).contentShape(.capsule).opacity(enabled ? 1 : 0.45)
            .atlasToolbarHover { hovered = $0 }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        }
    }
}
extension ButtonStyle where Self == AtlasTintedButtonStyle {
    /// The pill as 添加 and the home page's first steps have it.
    static func addPill(_ role: AtlasTintedButtonStyle.Role = .plain, symbol: String? = nil) -> Self { AtlasTintedButtonStyle(role: role, symbol: symbol, height: 24) }
}

/// A checklist as a sheet of paper lying on green, cut off by the foot of its picture. A long place takes two lines of it.
struct AddSheet: View {
    let title: Text
    let subtitle: String
    let rows: [(name: Text, count: String)]
    /// In a small picture.
    var small = false
    /// Lines with nothing on them: too small to be read, or not known yet.
    static let blankRows: [(name: Text, count: String)] = Array(repeating: (Text(verbatim: " "), ""), count: 4)
    var body: some View {
        AddMetrics.ground.overlay(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                title.font(small ? AtlasStyle.Scale.label : AtlasStyle.Scale.body.weight(.semibold)).lineLimit(small ? 1 : 2).fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(small ? AtlasStyle.Scale.badge.weight(.regular) : AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                    .padding(.top, 2).padding(.bottom, small ? 5 : 8)
                ForEach(rows.indices, id: \.self) { index in
                    Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.09)).frame(height: 1)
                    HStack(spacing: 8) {
                        rows[index].name.lineLimit(1)
                        Spacer(minLength: 0)
                        Text(rows[index].count).foregroundStyle(AtlasStyle.Palette.soft)
                    }
                    .font(small ? AtlasStyle.Scale.badge.weight(.regular) : AtlasStyle.Scale.supporting).padding(.vertical, small ? 4 : 7)
                }
                Spacer(minLength: 0)
            }
            .monospacedDigit().foregroundStyle(AtlasStyle.Palette.ink)
            .padding(.horizontal, small ? 11 : 16).padding(.top, small ? 10 : 14)
            .frame(width: small ? 150 : 250, height: 400, alignment: .top)
            .background(AddMetrics.sheet, in: .rect(topLeadingRadius: AtlasStyle.Radius.card, topTrailingRadius: AtlasStyle.Radius.card))
            .padding(.top, small ? 14 : 22)
        }
        .clipped().accessibilityHidden(true)
    }
}

/// A photo that is not in the library yet (or just came in), filling its frame. One whose file is gone says so with an icon.
struct AddPhoto: View {
    let url: URL
    var pixels = 520
    @State private var image: NSImage?
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        AtlasStyle.Palette.raised
            .overlay { if failed { AtlasIcon(symbol: "photo.badge.exclamationmark", size: 18).foregroundStyle(AtlasStyle.Palette.faint) } }
            .overlay { if let image { Image(nsImage: image).resizable().scaledToFill().allowsHitTesting(false).transition(.opacity) } }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: image != nil)
            .clipped().contentShape(.rect)
            .task(id: url) {
                let found = await OriginalThumbnails.shared.image(url, region: nil, side: pixels)
                if !Task.isCancelled { image = found; failed = found == nil }
            }
            .accessibilityHidden(true)
    }
}

/// A photo on 添加: a file, or a finished photo of the library.
enum AddPicture: Equatable, Hashable, Sendable { case file(URL), work(UUID) }
struct AddPictureView: View {
    let picture: AddPicture?
    var pixels = 520
    var body: some View {
        switch picture {
        case .file(let url): AddPhoto(url: url, pixels: pixels)
        case .work(let id): AtlasStyle.Palette.raised.overlay { StoredPhotoImage(photoID: id, fill: true, targetPixelSize: pixels).allowsHitTesting(false) }.clipped().contentShape(.rect)
        case nil: AtlasStyle.Palette.raised
        }
    }
}

/// Up to five photos of one day, from its beginning to its end.
struct AddMosaic: View {
    let pictures: [AddPicture]
    init(files: [URL]) { pictures = files.map(AddPicture.file) }
    init(pictures: [AddPicture]) { self.pictures = pictures }
    /// Five of them, evenly spread.
    nonisolated static func picks<Photo>(_ files: [Photo], _ most: Int = 5) -> [Photo] {
        guard files.count > most else { return files }
        return (0..<most).map { files[(files.count - 1) * $0 / (most - 1)] }
    }
    var body: some View {
        let shown = Self.picks(pictures)
        HStack(spacing: 4) {
            if let first = shown.first { AddPictureView(picture: first) }
            if shown.count > 1 {
                let rest = Array(shown.dropFirst())
                if rest.count == 1 { AddPictureView(picture: rest[0], pixels: 360) }
                else {
                    HStack(spacing: 4) {
                        ForEach(0..<((rest.count + 1) / 2), id: \.self) { column in
                            VStack(spacing: 4) { ForEach(rest[(column * 2)..<min(rest.count, column * 2 + 2)], id: \.self) { AddPictureView(picture: $0, pixels: 260) } }
                        }
                    }
                }
            }
        }
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.control))
    }
}

/// A line of its own between the ways in and what came in: something under way, or waiting for the person.
struct AddStrip<Leading: View, Actions: View>: View {
    let title: String
    let detail: String
    var waits = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(spacing: 18) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    if waits { Circle().fill(AtlasStyle.Palette.amber).frame(width: 8, height: 8).accessibilityHidden(true) }
                    Text(title).font(AtlasStyle.Scale.cardTitle)
                }
                if !detail.isEmpty { Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2) }
            }
            .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { actions }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain)
    }
}

/// How far a copy or an import has got.
struct AddProgress: View {
    /// 0 to 1.
    let share: Double
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(AtlasStyle.Palette.ink.opacity(0.1))
                .overlay(alignment: .leading) { Capsule().fill(AtlasStyle.Palette.blue).frame(width: max(6, proxy.size.width * min(1, max(0, share)))) }
        }
        .frame(height: 6)
        .accessibilityElement().accessibilityLabel(L("进度")).accessibilityValue(Text(share, format: .percent.precision(.fractionLength(0))))
    }
}

/// Views side by side, each as wide and as tall as the others: as wide as the widest wants to be, when it is asked.
struct AddColumns: Layout {
    var spacing: CGFloat = AddMetrics.gutter
    private func column(_ width: CGFloat, _ count: Int) -> CGFloat { max(0, (width - spacing * CGFloat(max(0, count - 1))) / CGFloat(max(1, count))) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let count = subviews.count
        let width = proposal.width ?? (subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0) * CGFloat(count) + spacing * CGFloat(max(0, count - 1))
        let each = ProposedViewSize(width: column(width, count), height: nil)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(each).height }.max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = column(bounds.width, subviews.count)
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + (width + spacing) * CGFloat(index), y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

/// Inside a card as wide as the content: the first view ends with the `count`th column of the page, the second begins with
/// the next. `inset`: the card's own margin.
struct AddBeside: Layout {
    let count: Int
    let inset: CGFloat
    /// Both from the top, instead of each in the middle of the other's height.
    var top = false
    private func widths(_ width: CGFloat) -> (first: CGFloat, second: CGFloat) {
        let first = max(0, AddMetrics.width(count, of: width + inset * 2) - inset)
        return (first, max(0, width - first - AddMetrics.gutter))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? AddMetrics.width - inset * 2, each = widths(width)
        guard subviews.count == 2 else { return .zero }
        return CGSize(width: width, height: max(subviews[0].sizeThatFits(ProposedViewSize(width: each.first, height: nil)).height, subviews[1].sizeThatFits(ProposedViewSize(width: each.second, height: nil)).height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let each = widths(bounds.width)
        let y = top ? bounds.minY : bounds.midY, anchor: UnitPoint = top ? .topLeading : .leading
        subviews[0].place(at: CGPoint(x: bounds.minX, y: y), anchor: anchor, proposal: ProposedViewSize(width: each.first, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.minX + each.first + AddMetrics.gutter, y: y), anchor: anchor, proposal: ProposedViewSize(width: each.second, height: nil))
    }
}

/// A page of 添加 that is opened from another: its way back is in the toolbar, and Esc does the same.
struct AddBehind: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
            .onKeyPress(.escape) { guard model.organizeBackTitle != nil else { return .ignored }; model.leaveOrganizePage(); return .handled }
    }
}
/// A page made for a column beside a list, held to the width of the other pages of 添加 and centred.
struct AddHeld: ViewModifier {
    @State private var inset = AddMetrics.margin
    func body(content: Content) -> some View {
        content.environment(\.atlasPageInset, inset)
            .onGeometryChange(for: CGFloat.self) { max(AddMetrics.margin, (($0.size.width - AddMetrics.width) / 2).rounded()) } action: { inset = $0 }
    }
}

/// A list of 添加 and of the pages behind it: its lines in one card, a hairline between two of them from where their words
/// begin, none under the last. Each is made as it scrolls in, for there may be thousands.
struct AddRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    /// Where the words begin: at the card's margin, or after the picture (`AddMetrics.words`).
    var words = AddMetrics.inset
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { item in
                row(item).overlay(alignment: .bottom) {
                    if item.id != items.last?.id { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.leading, words).padding(.trailing, AddMetrics.inset) }
                }
            }
        }
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
}
extension ButtonStyle where Self == AtlasButtonStyle {
    /// A line of such a list that opens something: its plate has the card's own corners, or it would look out of them on
    /// the first and the last.
    static var addRow: Self { AtlasButtonStyle(kind: .row, radius: AtlasStyle.Radius.card) }
}
/// A line with a picture: what it is over a line about it, and what stands at its end.
struct AddRow<Picture: View, Title: View, Trailing: View>: View {
    let detail: String
    @ViewBuilder var picture: Picture
    @ViewBuilder var title: Title
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            picture.frame(width: AddMetrics.thumbnail.width, height: AddMetrics.thumbnail.height).clipShape(.rect(cornerRadius: AtlasStyle.Radius.thumbnail))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { title }.font(AtlasStyle.Scale.body.weight(.semibold))
                if !detail.isEmpty { Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .foregroundStyle(AtlasStyle.Palette.ink).monospacedDigit()
        .padding(.leading, AddMetrics.smallInset).padding(.trailing, AddMetrics.inset).frame(height: AddMetrics.line).contentShape(.rect)
    }
}
/// An outing: its day in the first column of the page, where it was and what is on its checklist from the second.
struct AddOutingRow<Trailing: View>: View {
    let date: String
    let place: String
    let detail: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        AddBeside(count: 1, inset: AddMetrics.inset) {
            VStack(alignment: .leading, spacing: 2) {
                Text(OutingText.full(date)).font(AtlasStyle.Scale.body.weight(.semibold)).lineLimit(1)
                Text(OutingText.weekdayAlone(date)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    AtlasTypesetting.text(locationNameParts(place).primary).font(AtlasStyle.Scale.body.weight(.semibold)).lineLimit(1)
                    Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
        }
        .monospacedDigit().padding(.horizontal, AddMetrics.inset).padding(.vertical, 12)
    }
}

/// 更多选项 as one card: a question in the first column, what its answer means and the control from the second, where the
/// day and the place of an outing stand above it.
struct AddOptionCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }.background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
}
struct AddOptionRow<Detail: View, Control: View>: View {
    let title: String
    /// Not the card's first: a hairline over it.
    var ruled = true
    @ViewBuilder var detail: Detail
    @ViewBuilder var control: Control
    var body: some View {
        AddBeside(count: 1, inset: AddMetrics.inset) {
            Text(title).font(AtlasStyle.Scale.body).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                detail.font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).frame(maxWidth: .infinity, alignment: .leading)
                control
            }
        }
        .monospacedDigit().padding(.horizontal, AddMetrics.inset).padding(.vertical, 8).frame(minHeight: 48)
        .overlay(alignment: .top) { if ruled { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, AddMetrics.inset) } }
        .accessibilityElement(children: .contain)
    }
}
