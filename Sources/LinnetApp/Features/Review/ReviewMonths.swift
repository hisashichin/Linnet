import LinnetCore
import SwiftUI

/// 每月一张: twelve modules in a row, one for each month, and the photo of the one pointed at above them, with what the month held
/// at the left and the whole year under it. The first time the year goes by: from its first month to the last with a photo, slowly at
/// both ends.
@MainActor final class ReviewMonthsModel: ObservableObject {
    struct Item: Identifiable { let id: Int; let month: YearReview.Month; let picture: ReviewContent.Picture?; let name: String; let feathers: ReviewTail }
    struct Row { let value: Int; let unit: String; let before: Int? }
    let content: ReviewContent
    let items: [Item?], rows: [Row]
    @Published private(set) var grid = ReviewGrid(CGSize(width: 1280, height: 800))
    @Published private(set) var current: Int
    @Published private(set) var photos: [Int: ReviewContent.Loaded] = [:]
    /// The photo over the whole window.
    @Published var isOpen = false
    /// Since the page came, in milliseconds.
    private(set) var time = 1e9 { didSet { text.send() } }
    let text = ReviewSignal()
    let runner = ReviewRunner()
    var hasPhotos: Bool { items.contains { $0?.picture != nil } }

    init(_ content: ReviewContent) {
        let review = content.review; self.content = content
        items = review.months.enumerated().map { i, month in
            guard !month.isEmpty else { return nil }
            let weeks = review.weeks.filter { Int($0.first.dropFirst(5).prefix(2)) == i + 1 }
            return Item(id: i, month: month, picture: month.best.map { .work($0) }, name: month.bestTaxon.map(content.name) ?? "", feathers: ReviewTail(month: i + 1, weeks))
        }
        let t = review.totals, b = review.before
        var rows = [Row(value: t.outings, unit: L("次出行", as: t.outings == 1 ? "one" : nil), before: b?.outings)]
        if let hours = t.hours { rows.append(Row(value: hours, unit: L("小时"), before: b?.hours)) }
        rows.append(Row(value: t.species, unit: L("种"), before: b?.species))
        if t.works > 0 { rows.append(Row(value: t.works, unit: L("张成片"), before: b?.works)) }
        self.rows = rows; current = review.openingMonth
    }
    func layout(_ grid: ReviewGrid) { self.grid = grid }
    func load() async {
        // The one it opens on first, then all of them small, then large.
        let withPhoto = items.compactMap { item in item?.picture.map { (item!.id, $0) } }
        if let first = withPhoto.first(where: { $0.0 == current }), let photo = await content.load(first.1, pixels: 2400) { photos[first.0] = photo }
        for (i, picture) in withPhoto where photos[i] == nil { if let photo = await content.load(picture, pixels: 640) { photos[i] = photo } }
        for (i, picture) in withPhoto where i != current { if let photo = await content.load(picture, pixels: 2400) { photos[i] = photo } }
    }
    func show(_ i: Int) { if !isPassing, items[i] != nil, i != current { current = i } }

    // MARK: The year going by

    /// The months it goes through, those with nothing to show left out, and how far it has come among them: 0 the first, 1 the second.
    private var stops: [Int] = [], passed = 0.0, hasPassed = false
    var isPassing: Bool { !stops.isEmpty }
    /// Slow at both ends, and never so fast that a photo could not be seen: a fifth of a second each at the least.
    private static let starts = 520.0, along = ReviewMotion.Curve(0.33, 0.12, 0.5, 0.98)
    private var lands: Double { Self.starts + min(3200, 500 + 270 * Double(max(0, stops.count - 1))) }
    func tour(at t: Double) -> Bool {
        if !hasPassed {
            hasPassed = true; let last = content.review.openingMonth
            stops = items.compactMap { $0 }.filter { $0.id <= last && ($0.picture == nil || photos[$0.id] != nil) }.map(\.id)
            if stops.count < 2 || stops.last != last { stops = [] }
        }
        guard isPassing else { time = t; return t < 1500 }
        passed = Self.along((t - Self.starts) / (lands - Self.starts)) * Double(stops.count - 1)
        let now = stops[Int(passed.rounded())]; if now != current { current = now }
        time = t; return t < lands + 500
    }
    func rest() { runner.stop(); if isPassing { stops = []; current = content.review.openingMonth }; time = 1e9 }
    /// Where the frame round the small pictures is, in months.
    var frame: Double {
        guard isPassing else { return Double(current) }
        let k = min(stops.count - 2, Int(passed)); return ReviewMotion.mix(Double(stops[k]), Double(stops[k + 1]), passed - Double(k))
    }
    /// The large picture of a month as the year passes: it comes in over the one before, which goes once it is covered.
    func passing(_ i: Int) -> (opacity: Double, nearer: Double) {
        guard let k = stops.firstIndex(of: i) else { return (0, 0) }
        let u = passed - Double(k), come = k == 0 ? 1 : ReviewMotion.smooth((u + 0.7) / 0.4), gone = k == stops.count - 1 ? 0 : ReviewMotion.smooth((u - 0.7) / 0.25)
        return (come * (1 - gone), k == 0 ? 0 : 1 - ReviewMotion.out(u + 1))
    }
    /// A small picture is dim until the year has come to it; those after the last light up as it stops.
    func light(_ i: Int) -> Double {
        guard isPassing else { return 1 }
        return ReviewMotion.mix(0.34, 1, i <= stops.last! ? ReviewMotion.smooth(frame - Double(i) + 1) : ReviewMotion.smooth((time - lands) / 400))
    }
    /// The name and the figures of a month are said where it stops.
    var said: Double { isPassing ? ReviewMotion.out((time - lands + 380) / 400, 2) : come(140, 400) }
    func putAway() { isOpen = false }
    /// How far something has come that starts so long after the page and takes so long.
    func come(_ delay: Double, _ lasts: Double) -> Double { ReviewMotion.out((time - delay) / lasts, 2) }
    /// Where a photo lies so that it fills a box, its bird kept in it; a tall one is shown whole instead.
    static func fill(_ photo: ReviewContent.Loaded, _ box: CGSize, focus: PhotoFocus = .whole) -> CGRect {
        let size = CGSize(width: photo.image.width, height: photo.image.height), bird = photo.bird ?? CGRect(x: 0.4, y: 0.35, width: 0.2, height: 0.2)
        let cut = PhotoSubjectCache.crop(bird, size: size, aspect: box.width / box.height, focus: focus), k = box.width / cut.width
        return CGRect(x: -cut.minX * k, y: -cut.minY * k, width: size.width * k, height: size.height * k)
    }
}

struct ReviewMonthsPage: View {
    @ObservedObject var model: ReviewMonthsModel
    let wordsGone: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: ReviewPalette { model.content.palette }
    private var frame: CGRect { let g = model.grid; return CGRect(x: g.x(3), y: g.top, width: g.span(9), height: g.foot - g.top) }

    var body: some View {
        let grid = model.grid
        ZStack(alignment: .topLeading) {
            palette.ground
            ReviewLightView(content: model.content, picture: model.items[model.current]?.picture ?? model.items.lazy.compactMap { $0?.picture }.first)
            LinearGradient(stops: [.init(color: Color(review: palette.grounds[1], 0.88), location: 0), .init(color: Color(review: palette.grounds[1], 0.77), location: 0.22), .init(color: Color(review: palette.grounds[1], 0), location: 0.48)], startPoint: .leading, endPoint: .trailing)
            Group { ReviewPart(model.text) { words }; ReviewPart(model.text) { table } }.opacity(wordsGone || model.isOpen ? 0 : 1)
            ReviewPart(model.text) { ForEach(model.items.compactMap { $0 }) { cell($0) } }
            // With how far they have risen handed in: a list of the same twelve numbers would not be drawn again.
            ReviewPart(model.text) { let ups = (0..<12).map(rise); ForEach(0..<12, id: \.self) { if model.items[$0] == nil { empty($0, ups[$0]) } } }
            ReviewPart(model.text) { marker }
            if model.isPassing { Color.clear.contentShape(.rect).onTapGesture { model.rest() }.zIndex(4) }
            ReviewPart(model.text) { shots }.zIndex(2)
            if model.isOpen { caption.zIndex(3) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: model.isOpen)
        .frame(width: grid.width, height: grid.height, alignment: .topLeading)
    }

    private var shots: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(model.items.compactMap { $0 }) { item in
                let on = item.id == model.current, passes = model.isPassing, pass = passes ? model.passing(item.id) : (opacity: on ? 1 : 0, nearer: on ? 0 : 1)
                Group {
                    if let photo = model.photos[item.id] { shot(photo) }
                    else if item.picture == nil { feathers(item).background(Color.white.opacity(0.05), in: .rect(cornerRadius: 10)).frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY) }
                }
                .scaleEffect(1 + 0.035 * pass.nearer).animation(reduceMotion || passes ? nil : on ? .timingCurve(0.16, 0.84, 0.3, 1, duration: 1.4) : nil, value: on)
                .opacity(pass.opacity).animation(reduceMotion || passes ? nil : .easeOut(duration: 0.4), value: on).allowsHitTesting(on)
            }
        }
        .opacity(model.come(100, 500))
    }
    private func shot(_ photo: ReviewContent.Loaded) -> some View {
        let grid = model.grid, open = model.isOpen; var box = open ? CGRect(origin: .zero, size: grid.size) : frame, pic: CGRect
        if photo.aspect < 1 {
            let w = min(box.width, box.height * photo.aspect); box = CGRect(x: box.midX - w / 2, y: box.minY, width: w, height: box.height); pic = CGRect(origin: .zero, size: CGSize(width: w, height: w / photo.aspect))
        } else { pic = ReviewMonthsModel.fill(photo, box.size) }
        return Image(decorative: photo.image, scale: 1).resizable().interpolation(.high).frame(width: pic.width, height: pic.height).offset(x: pic.minX, y: pic.minY)
            .frame(width: box.width, height: box.height, alignment: .topLeading).clipShape(.rect(cornerRadius: open ? 0 : 10)).contentShape(.rect)
            .onTapGesture { model.isOpen.toggle() }
            .onHover { ($0 ? NSCursor.pointingHand : NSCursor.arrow).set() }
            .offset(x: box.minX, y: box.minY)
            .animation(reduceMotion ? nil : .timingCurve(0.4, 0, 0.16, 1, duration: 0.6), value: open)
    }
    private func feathers(_ item: ReviewMonthsModel.Item) -> some View {
        Canvas { c, size in
            let k = min(size.width / 268, size.height * 0.96 / 204); var c = c; c.translateBy(x: size.width / 2, y: size.height); c.scaleBy(x: k, y: k)
            item.feathers.draw(c, palette)
        }
        .allowsHitTesting(false)
    }

    private var words: some View {
        let grid = model.grid, item = model.items[model.current], come = model.come(140, 400)
        let note = item.map { m in [m.month.outings > 0 ? ReviewText.outings(m.month.outings) : nil, m.month.species > 0 ? L("\(m.month.species.grouped) 种") : nil].compactMap { $0 }.joined(separator: " · ") } ?? ""
        let named = item.map { !$0.name.isEmpty } ?? false
        return ZStack(alignment: .topLeading) {
            Color.clear
            ReviewLine(text: model.hasPhotos ? L("每月一张") : L("十二个月"), size: grid.titleSize, weight: .semibold, x: grid.margin, y: grid.titleLine).opacity(model.come(40, 350))
            Group {
                ReviewLargeLine(parts: ReviewText.large(month: model.current + 1), size: grid.numberSize, unit: grid.unitSize, x: grid.margin, y: grid.numberLine)
            }.opacity(come)
            Group {
                if named { ReviewLine(text: item!.name, styled: AtlasTypesetting.text(item!.name), size: grid.leadSize, weight: .semibold, x: grid.margin, y: grid.leadLine, limit: grid.span(3)) }
                ReviewLine(text: note, size: grid.noteSize, color: .white.opacity(0.72), x: grid.margin, y: named ? grid.noteLine : grid.leadLine, limit: grid.span(3))
            }.opacity(model.said)
        }
        .allowsHitTesting(false)
    }
    private var table: some View {
        let grid = model.grid, rows = model.rows, height: CGFloat = grid.pick(44, 56, 72), size: CGFloat = grid.pick(24, 28, 36), small: CGFloat = grid.pick(11.5, 12, 14), wide = grid.span(3), last: CGFloat = grid.pick(52, 64, 84)
        return ZStack(alignment: .topLeading) {
            Color.clear
            // The month above changes and these do not: each column says whose figures it has.
            let head = grid.foot - CGFloat(rows.count) * height + 1
            ReviewLine(text: ReviewText.year(model.content.review.year), size: small, color: .white.opacity(0.62), x: grid.margin, y: head)
            if model.content.review.before != nil { ReviewLine(text: ReviewText.beforeTitle(model.content.review), size: small, color: .white.opacity(0.62), x: grid.margin + wide, y: head, trailing: true) }
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                let y = grid.foot - CGFloat(rows.count - 1 - i) * height
                Rectangle().fill(.white.opacity(0.14)).frame(width: wide, height: 1).offset(x: grid.margin, y: y - height + (height - 20) / 2)
                ReviewLine(text: row.value.grouped, size: size, weight: .semibold, tracking: -0.02 * size, x: grid.margin, y: y)
                ReviewLine(text: row.unit, size: grid.pick(12, 13, 16), color: .white.opacity(0.72), x: grid.margin + ReviewInk.edges(row.value.grouped, size: size, weight: .semibold, tracking: -0.02 * size).width + grid.pick(7, 7, 11), y: y)
                if let before = row.before {
                    ReviewLine(text: before.grouped, size: small, color: .white.opacity(0.62), x: grid.margin + wide - last, y: y, trailing: true)
                    ReviewDelta(value: row.value - before, size: grid.pick(12, 13.5, 17), palette: palette).fixedSize()
                        .alignmentGuide(.leading) { $0.width - grid.margin - wide }.alignmentGuide(.top) { $0[.firstTextBaseline] - y }.opacity(model.come(950, 450))
                }
            }
        }
        .opacity(model.come(280, 400)).allowsHitTesting(false)
    }
    private func rise(_ i: Int) -> Double { ReviewMonthsPage.up((model.time - 120 - Double(i) * 35) / 500) }
    private static let up = ReviewMotion.Curve(0.2, 0.65, 0.25, 1)
    private func cell(_ item: ReviewMonthsModel.Item) -> some View {
        let grid = model.grid, side = grid.column, up = rise(item.id)
        return ZStack(alignment: .bottomLeading) {
            if let photo = model.photos[item.id] {
                let pic = ReviewMonthsModel.fill(photo, CGSize(width: side, height: side))
                Image(decorative: photo.image, scale: 1).resizable().interpolation(.high).frame(width: pic.width, height: pic.height).offset(x: pic.minX, y: pic.minY).frame(width: side, height: side, alignment: .topLeading)
            } else { Color.white.opacity(0.05); if item.picture == nil { feathers(item) } }
            Text(ReviewText.month(item.id + 1)).font(.system(size: grid.pick(9.5, 10, 12), weight: .semibold)).foregroundStyle(.white).padding(.horizontal, grid.pick(4, 5, 7)).frame(height: grid.pick(16, 17, 20))
                .background(Color(review: 0x1C1C1C, 0.72), in: .rect(cornerRadius: 3)).padding(3)
        }
        .frame(width: side, height: side).clipShape(.rect(cornerRadius: 6))
        .contentShape(.rect).onHover { if $0 { model.show(item.id) } }.onTapGesture { model.show(item.id) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { if model.isPassing { model.rest() }; model.show(item.id) }
        .offset(x: grid.x(item.id), y: grid.row + (1 - up) * 34).opacity(up * model.light(item.id))
    }
    /// The frame round the month above. It goes along the row with the year; pointed at, it is there at once.
    private var marker: some View {
        let grid = model.grid, at = model.frame, up = rise(Int(at))
        return RoundedRectangle(cornerRadius: 6).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 3).frame(width: grid.column, height: grid.column)
            .offset(x: grid.margin + at * (grid.column + grid.gutter), y: grid.row + (1 - up) * 34).opacity(up).allowsHitTesting(false).accessibilityHidden(true)
    }
    private func empty(_ i: Int, _ up: Double) -> some View {
        let grid = model.grid
        return RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.12), lineWidth: 1).frame(width: grid.column, height: grid.column)
            .overlay(alignment: .bottomLeading) { Text(ReviewText.month(i + 1)).font(.system(size: grid.pick(9.5, 10, 12), weight: .semibold)).foregroundStyle(.white.opacity(0.4)).padding(.horizontal, 8).padding(.bottom, 5) }
            .offset(x: grid.x(i), y: grid.row + (1 - up) * 34).opacity(up).allowsHitTesting(false)
    }
    private var caption: some View {
        let item = model.items[model.current]
        return ReviewCaption(title: item?.name ?? "", note: ReviewText.month(model.current + 1), grid: model.grid) { model.isOpen = false }
    }
}

/// What a photo over the whole window shows, and the way back out of it.
struct ReviewCaption: View {
    let title: String, note: String
    let grid: ReviewGrid
    let close: () -> Void
    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false)
            HStack(spacing: 8) { if !title.isEmpty { AtlasTypesetting.text(title).fontWeight(.semibold) }; Text(note) }
                .font(.system(size: 13)).foregroundStyle(.white).padding(.horizontal, 11).frame(height: 28).background(Color(review: 0x1C1C1C, 0.72), in: .rect(cornerRadius: 6))
                .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).allowsHitTesting(false)
            Button(action: close) { AtlasIcon(symbol: "xmark", size: 15).foregroundStyle(.white).frame(width: 34, height: 34).background(Color(review: 0x1C1C1C, 0.72), in: .circle).contentShape(.circle) }
                .buttonStyle(ReviewPlainStyle()).accessibilityLabel(L("关闭")).padding(20).padding(.top, 40).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .frame(width: grid.width, height: grid.height)
    }
}

/// A small round picture grown to the whole window, and back into its place. The page says whether it is `open`, so that Esc closes it as a
/// click does, and a page one leaves goes with its photo as it stands.
struct ReviewFill: View {
    let content: ReviewContent, picture: ReviewContent.Picture, from: CGRect, title: String, note: String, grid: ReviewGrid, open: Bool
    /// Its photo is here; and it is to go back.
    let ready: () -> Void, close: () -> Void
    @State private var photo: ReviewContent.Loaded?
    var body: some View {
        // Read already it is there from the first moment: a page that fades away must not have it fading in.
        let box = open ? CGRect(origin: .zero, size: grid.size) : from, shown = photo ?? content.loaded[picture]
        ZStack(alignment: .topLeading) {
            Color(review: content.palette.deep, open ? 0.9 : 0)
            if let shown {
                let pic = ReviewMonthsModel.fill(shown, box.size, focus: open ? .whole : .card)
                Image(decorative: shown.image, scale: 1).resizable().interpolation(.high).frame(width: pic.width, height: pic.height).offset(x: pic.minX, y: pic.minY)
                    .frame(width: box.width, height: box.height, alignment: .topLeading).clipShape(.rect(cornerRadius: open ? 0 : from.width / 2)).offset(x: box.minX, y: box.minY)
            }
            if open { ReviewCaption(title: title, note: note, grid: grid, close: close).transition(.opacity) }
        }
        .frame(width: grid.width, height: grid.height, alignment: .topLeading).contentShape(.rect).onTapGesture(perform: close)
        .task {
            photo = content.loaded[picture]; if photo == nil { photo = await content.load(picture, pixels: 640) }
            ready()
            if let large = await content.load(picture, pixels: 2400) { photo = large }
        }
    }
    static let lasts = 0.6
    static var motion: Animation? { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .timingCurve(0.4, 0, 0.16, 1, duration: lasts) }
}
