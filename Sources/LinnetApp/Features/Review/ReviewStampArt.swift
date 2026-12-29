import LinnetCore
import SwiftUI

/// The pictures one can take away, as a set of commemorative stamps: a perforated sheet of cream paper, the picture inside it, the title,
/// the name and the number in the set printed below, and quiet red all round. Nothing stands near an edge, and no place is named.
/// Measured in units: 1000 × 1500 upright, 1500 × 1000 on its side, two pixels to each in the file.
enum ReviewStamp {
    enum Kind: Int, CaseIterable { case year, places, species, milestone, months, day }
    enum Shape: Hashable { case tall, wide
        var sheet: CGSize { self == .tall ? CGSize(width: 1000, height: 1500) : CGSize(width: 1500, height: 1000) }
        /// The paper, and the picture on it.
        var paper: CGSize { CGSize(width: sheet.width - 2 * ReviewStamp.around, height: sheet.height - 2 * ReviewStamp.around) }
        var art: CGSize { CGSize(width: paper.width - 2 * ReviewStamp.edge, height: paper.height - ReviewStamp.edge - band) }
        var band: CGFloat { self == .tall ? 128 : 118 }
        var pixels: (Int, Int) { (Int(sheet.width) * 2, Int(sheet.height) * 2) }
    }
    static let around: CGFloat = 100, edge: CGFloat = 40, inset: CGFloat = 50
    /// A character that reaches as high and as low as they do, to measure lines by.
    static let glyph = "\u{79CD}"

    /// Half a hole at every step along the four sides, a whole tooth at every corner.
    static func perforated(_ size: CGSize) -> Path {
        let r: CGFloat = 9.3, m: CGFloat = 9, step: CGFloat = 28.5, w = size.width, h = size.height, nx = ((w - 2 * m) / step).rounded(), ny = ((h - 2 * m) / step).rounded(), dx = (w - 2 * m) / nx, dy = (h - 2 * m) / ny
        var p = Path(CGRect(origin: .zero, size: size)), holes = Path()
        for i in 0..<Int(nx) { let x = m + (CGFloat(i) + 0.5) * dx; for y in [0, h] { holes.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) } }
        for i in 0..<Int(ny) { let y = m + (CGFloat(i) + 0.5) * dy; for x in [0, w] { holes.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) } }
        p = Path(p.cgPath.subtracting(holes.cgPath)); return p
    }
    /// The baselines of the two lines printed on the paper: as much paper above them as below.
    @MainActor static func lines(_ shape: Shape) -> (CGFloat, CGFloat) {
        let h = shape.paper.height, a = h - shape.band, b = h - 5, up = ReviewInk.edges(glyph, size: 29, weight: .semibold).top, cap = ReviewInk.edges("H", size: 22, weight: .medium).top, y = (a + b - up - 19 - cap) / 2 + up
        return (y, y + 19 + cap)
    }
}

/// Type on a stamp, set by its strokes: `x` is where they begin, end or have their middle, `y` the baseline or their top or foot.
@MainActor struct ReviewPen {
    let context: GraphicsContext
    enum Side { case left, right, middle }
    enum Stand { case baseline, top, foot }
    func put(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: Font.Weight, tracking: CGFloat = 0, color: Color = .white, side: Side = .left, stand: Stand = .baseline) {
        let ink = ReviewInk.edges(text, size: size, weight: weight.appKit, tracking: tracking)
        let left = side == .right ? x - ink.right : side == .middle ? x - (ink.left + ink.right) / 2 : x - ink.left, base = stand == .top ? y + ink.top : stand == .foot ? y - ink.bottom : y
        let line = context.resolve(AtlasTypesetting.text(text).font(.system(size: size, weight: weight)).tracking(tracking).foregroundStyle(color))
        context.draw(line, at: CGPoint(x: left, y: base - line.firstBaseline(in: CGSize(width: 4000, height: 400))), anchor: .topLeading)
    }
    func ink(_ text: String, _ size: CGFloat, _ weight: Font.Weight, tracking: CGFloat = 0) -> ReviewInk.Edges { ReviewInk.edges(text, size: size, weight: weight.appKit, tracking: tracking) }
}

/// What the stamps are drawn from, read once for all twelve.
@MainActor final class ReviewStampSource {
    let content: ReviewContent, tail: ReviewTail
    let species: ReviewSpeciesModel?, milestones: ReviewMilestonesModel?, months: ReviewMonthsModel, day: ReviewDayModel?, earth: ReviewEarth?
    /// The photo behind the number of species, as light.
    var light: CGImage?, dayLight: CGImage?
    init(_ stage: ReviewStage) {
        content = stage.content; tail = stage.cover.tail; species = stage.species; milestones = stage.milestones; months = stage.months!; day = stage.day; earth = stage.places?.earth
    }
    var kinds: [ReviewStamp.Kind] {
        ReviewStamp.Kind.allCases.filter { switch $0 { case .places: earth != nil; case .species: species != nil; case .milestone: milestones != nil; case .day: day != nil; default: true } }
    }
    func load() async {
        if let picture = species?.resting { light = await content.light(picture) }
        if let day, let picture = day.birds[day.last].picture { dayLight = await content.light(picture) }
    }
    func title(_ kind: ReviewStamp.Kind) -> String {
        switch kind {
        case .year: L("年度回顾")
        case .places: L("去过的地方")
        case .species: L("这一年看到的鸟")
        case .milestone: L("里程碑")
        case .months: months.hasPhotos ? L("每月一张") : L("十二个月")
        case .day: day?.day.isMostSeen == true ? L("看到鸟种最多的一天") : L("新增最多的一天")
        }
    }
    /// As the headline of the page has it, in two lines.
    func headline(_ kind: ReviewStamp.Kind) -> [String] {
        switch kind {
        case .year: [L("年度", as: "stamp"), L("回顾", as: "stamp")]
        case .places: [L("去过的", as: "stamp"), L("地方", as: "stamp")]
        case .species: [L("这一年看到", as: "stamp"), L("的鸟", as: "stamp")]
        case .milestone: [L("里程碑"), milestones.map { L("\($0.items.last!.milestone.count.grouped) 种") } ?? ""]
        case .months: months.hasPhotos ? [L("每月", as: "stamp"), L("一张", as: "stamp")] : [L("十二", as: "stamp"), L("个月", as: "stamp")]
        case .day: day?.day.isMostSeen == true ? [L("看到鸟种", as: "stamp"), L("最多的一天", as: "stamp")] : [L("新增最多", as: "stamp"), L("的一天", as: "stamp")]
        }
    }
    func figure(_ kind: ReviewStamp.Kind) -> String {
        let review = content.review
        return switch kind {
        case .year: L("\(String(review.year)) 年")
        case .places: L("\(review.places.count) 个地点")
        case .species: L("\(review.seen.count.grouped) 种")
        case .milestone: L("\((milestones?.items.last?.milestone.count ?? 0).grouped) 种")
        case .months: L("\(months.items.compactMap { $0 }.count) 个月")
        case .day: day.map { ReviewText.day($0.day.date) } ?? ""
        }
    }

    // MARK: Pictures

    /// The paper with its picture and what is printed on it; the name and the number are laid over it, for the name can be left out.
    func image(_ kind: ReviewStamp.Kind, _ shape: ReviewStamp.Shape, scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: ReviewStampView(source: self, kind: kind, shape: shape)); renderer.scale = scale; return renderer.cgImage
    }
    /// What is written to a file: the stamp on its ground.
    func sheet(_ kind: ReviewStamp.Kind, _ shape: ReviewStamp.Shape, name: String?) -> CGImage? {
        let renderer = ImageRenderer(content: ReviewSheetView(source: self, kind: kind, shape: shape, number: (kinds.firstIndex(of: kind) ?? 0) + 1, of: kinds.count, name: name)); renderer.scale = 2; renderer.isOpaque = true; return renderer.cgImage
    }
}

struct ReviewStampView: View {
    let source: ReviewStampSource, kind: ReviewStamp.Kind, shape: ReviewStamp.Shape
    var body: some View {
        let paper = shape.paper, art = shape.art, palette = source.content.palette
        ZStack(alignment: .topLeading) {
            ReviewStamp.perforated(paper).fill(Color(review: palette.paper))
            ReviewStampPicture(source: source, kind: kind, shape: shape).frame(width: art.width, height: art.height).clipped().offset(x: ReviewStamp.edge, y: ReviewStamp.edge)
            Canvas { c, _ in
                MainActor.assumeIsolated {
                    let pen = ReviewPen(context: c), y = ReviewStamp.lines(shape).0, ink = Color(review: palette.grounds[0])
                    pen.put(source.title(kind), ReviewStamp.edge, y, 29, .semibold, color: ink); pen.put(String(source.content.review.year), paper.width - ReviewStamp.edge, y, 29, .semibold, color: ink, side: .right)
                }
            }
        }
        .frame(width: paper.width, height: paper.height).environment(\.colorScheme, .dark)
    }
}
/// The name and the number in the set, under the title and the year.
struct ReviewStampMarks: View {
    let palette: ReviewPalette, shape: ReviewStamp.Shape, name: String?, number: Int?, of: Int
    var body: some View {
        Canvas { c, size in
            MainActor.assumeIsolated {
                let y = ReviewStamp.lines(shape).1, ink = Color(review: palette.grounds[0], 0.74), k = size.width / shape.paper.width
                var scaled = c; scaled.scaleBy(x: k, y: k); let marks = ReviewPen(context: scaled)
                if let name { marks.put(name, ReviewStamp.edge, y, 22, .medium, color: ink) }
                if let number { marks.put("\(of)-\(number)", shape.paper.width - ReviewStamp.edge, y, 22, .medium, color: ink, side: .right) }
            }
        }
    }
}
struct ReviewSheetGround: View {
    let palette: ReviewPalette
    var body: some View {
        GeometryReader { g in
            EllipticalGradient(stops: [.init(color: Color(review: ReviewPalette.blend(palette.grounds[0], palette.feathers[3], 0.2)), location: 0), .init(color: Color(review: palette.grounds[0]), location: 0.45), .init(color: Color(review: palette.grounds[1]), location: 1)],
                               center: UnitPoint(x: 0.5, y: 0.42), startRadiusFraction: 0, endRadiusFraction: 0.85).frame(width: g.size.width, height: g.size.height)
        }
    }
}
/// Whose stamps they are, in the ground below the paper: the size of a sheet, measured as the stamp is. It takes the year's own two
/// colours, and stands clear of the paper, where the longest title of a language would come close to it.
struct ReviewSheetMaker: View {
    let palette: ReviewPalette, shape: ReviewStamp.Shape
    /// The middle of the mark from the foot of the sheet, and the height of its capital. Half way between the paper and the edge would be
    /// 50; the holes along the paper leave a little more ground above it.
    static let up: CGFloat = 52, cap: CGFloat = 20
    var body: some View {
        GeometryReader { g in
            let k = g.size.width / shape.sheet.width
            LinnetMark(cap: Self.cap * k, color: Color(review: palette.quill), ground: Color(review: palette.grounds[0])).position(x: g.size.width / 2, y: g.size.height - Self.up * k)
        }
    }
}
struct ReviewSheetView: View {
    let source: ReviewStampSource, kind: ReviewStamp.Kind, shape: ReviewStamp.Shape, number: Int, of: Int, name: String?
    var body: some View {
        let sheet = shape.sheet, paper = shape.paper, palette = source.content.palette
        ZStack {
            ReviewSheetGround(palette: palette)
            Rectangle().fill(Color(review: palette.deep)).frame(width: paper.width - 16, height: paper.height - 16).shadow(color: Color(review: palette.deep, 0.5), radius: 28, y: 22).shadow(color: Color(review: palette.deep, 0.35), radius: 4, y: 3)
            ReviewStampView(source: source, kind: kind, shape: shape)
            ReviewStampMarks(palette: palette, shape: shape, name: name, number: number, of: of).frame(width: paper.width, height: paper.height)
            ReviewSheetMaker(palette: palette, shape: shape)
        }
        .frame(width: sheet.width, height: sheet.height)
    }
}

/// The picture inside a stamp.
private struct ReviewStampPicture: View {
    let source: ReviewStampSource, kind: ReviewStamp.Kind, shape: ReviewStamp.Shape
    private var palette: ReviewPalette { source.content.palette }
    private var review: YearReview { source.content.review }
    private var m: CGFloat { ReviewStamp.inset }

    var body: some View {
        let size = shape.art
        ZStack(alignment: .topLeading) {
            switch kind {
            case .year: palette.ground; art { year($0, size) }
            case .places: places(size)
            case .species: light(source.light); art { species($0, size) }
            case .milestone: milestone(size)
            case .months: Color(review: palette.paper); art { months($0, size) }
            case .day: light(source.dayLight); art { day($0, size) }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
    private func art(_ draw: @escaping @MainActor (GraphicsContext) -> Void) -> some View { Canvas(opaque: false) { c, _ in MainActor.assumeIsolated { draw(c) } } }
    private func light(_ image: CGImage?) -> some View {
        ZStack { palette.ground; if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) }; Color(review: ReviewPalette.blend(palette.grounds[1], palette.deep, 0.1), 0.35) }
    }
    /// Two lines at the foot, the same in all of them.
    private func caption(_ pen: ReviewPen, _ size: CGSize, _ a: String, _ b: String) {
        let y = size.height - m - pen.ink(b, 22, .medium).bottom
        pen.put(a, m, y - pen.ink(ReviewStamp.glyph, 22, .medium).top - 20, 38, .semibold); pen.put(b, m, y, 22, .medium, color: .white.opacity(0.86))
    }

    /// The tail and the figures of the year. The year and the row of figures are exactly as wide as each other.
    private func year(_ c: GraphicsContext, _ size: CGSize) {
        let pen = ReviewPen(context: c), W = size.width, H = size.height, t = review.totals, wide = shape == .wide, text = String(review.year)
        var figures = [(t.outings.grouped, L("次出行", as: t.outings == 1 ? "one" : nil)), (t.species.grouped, L("种鸟"))]
        if !review.isFirstYear { figures.append((t.new.grouped, L("种新增"))) }
        if t.places > 0 { figures.append((t.places.grouped, L("个地点"))) }
        if review.isFirstYear, let hours = t.hours { figures.append((hours.grouped, L("小时"))) }
        let one = pen.ink(text, 100, .bold, tracking: -4.5), f = wide ? 190 : (W - 2 * m) / one.width * 100, ink = pen.ink(text, f, .bold, tracking: -0.045 * f)
        pen.put(text, m, m, f, .bold, tracking: -0.045 * f, stand: .top)
        var box: (left: CGFloat, right: CGFloat, top: CGFloat, foot: CGFloat)
        if wide {
            let u = figures.map { pen.ink($0.0, 42, .bold, tracking: -1.2).width }.max()! + 18
            for (i, figure) in figures.enumerated() {
                let y = H - m - pen.ink(ReviewStamp.glyph, 20, .medium).bottom - CGFloat(figures.count - 1 - i) * 57
                pen.put(figure.0, m, y, 42, .bold, tracking: -1.2); pen.put(figure.1, m + u, y, 20, .medium, color: .white.opacity(0.76))
            }
            box = (346, W - m, m, H - m)
        } else {
            let widths = figures.map { max(pen.ink($0.0, 50, .bold, tracking: -1.5).width, pen.ink($0.1, 20, .medium).width) }, gap = (W - 2 * m - widths.reduce(0, +)) / CGFloat(max(1, figures.count - 1))
            let foot = H - m - pen.ink(ReviewStamp.glyph, 20, .medium).bottom, line = foot - pen.ink(ReviewStamp.glyph, 20, .medium).top - 17; var x = m
            for (figure, width) in zip(figures, widths) { pen.put(figure.0, x, line, 50, .bold, tracking: -1.5); pen.put(figure.1, x, foot, 20, .medium, color: .white.opacity(0.76)); x += width + gap }
            box = (m, W - m, m + ink.top + ink.bottom, line - pen.ink("0", 50, .bold).top)
        }
        // The tail is as wide as the year and the figures, with the same room above it as below. On its side it stands on the last line.
        let b = source.tail.bounds, k = min((box.right - box.left) / b.width, (box.foot - box.top) / b.height)
        var t2 = c; t2.translateBy(x: box.right - b.maxX * k - (wide ? 0 : (box.right - box.left - b.width * k) / 2), y: (wide ? box.foot : (box.top + box.foot + b.height * k) / 2) - b.maxY * k); t2.scaleBy(x: k, y: k)
        source.tail.draw(t2, palette)
    }

    /// Where, on the earth itself.
    @ViewBuilder private func places(_ size: CGSize) -> some View {
        let W = size.width, H = size.height, wide = shape == .wide
        RadialGradient(stops: [.init(color: Color(review: ReviewPalette.blend(palette.grounds[0], palette.grounds[1], 0.2)), location: 0), .init(color: Color(review: ReviewPalette.blend(palette.grounds[1], palette.deep, 0.3)), location: 0.68), .init(color: Color(review: palette.deep), location: 1)],
                       center: UnitPoint(x: 0.6, y: 0.5), startRadius: 0, endRadius: max(W, H) * 1.1)
        if let earth = source.earth, let model = Self.globe(review, earth, palette, middle: wide ? CGPoint(x: W * 0.655, y: H * 0.5) : CGPoint(x: W * 0.5, y: (m + 300 + H - m) / 2), room: wide ? CGSize(width: W * 0.46, height: H - 2 * m - 90) : CGSize(width: W - 2 * m - 110, height: H * 0.46)) {
            ReviewGlobe(model: model, moment: model.wholePicture, over: nil)
        }
        art { c in
            let pen = ReviewPen(context: c), n = review.places.count.grouped, f: CGFloat = wide ? 190 : 226, ink = pen.ink(n, f, .bold, tracking: -0.045 * f), y = m + ink.top, regions = Set(review.places.compactMap(\.region))
            pen.put(n, m, y, f, .bold, tracking: -0.045 * f); pen.put(L("个地点"), m + ink.width + 16, y, 30, .semibold)
            pen.put(regions.count > 1 ? L("分布在 \(regions.count) 个地区") : regions.first.map { OutingRegions.name(code: $0) } ?? "", m, y + ink.bottom + 24, 23, .medium, color: .white.opacity(0.84), stand: .top)
        }
    }
    private static func globe(_ review: YearReview, _ earth: ReviewEarth, _ palette: ReviewPalette, middle: CGPoint, room: CGSize) -> ReviewPlacesModel? {
        let model = ReviewPlacesModel(review, earth: earth, palette: palette); model?.stand = (middle, room, 1.2); model?.layout(ReviewGrid(CGSize(width: 1280, height: 800))); return model
    }

    /// As many round pictures as species. The figures fill the width from margin to margin; on its side they stand in the middle.
    private func species(_ c: GraphicsContext, _ size: CGSize) {
        guard let model = source.species else { return }
        let W = size.width, H = size.height, wide = shape == .wide, pen = ReviewPen(context: c), n = model.birds.count
        var places = ReviewNumber.places(model.allLayout, in: wide ? CGRect(x: m, y: m, width: W - 2 * m, height: H - 2 * m - 122) : CGRect(x: m, y: H * 0.45 - 260, width: W - 2 * m, height: 520))
        if wide, let a = places.at.first?.x, let b = places.at.last?.x { let off = ((a + b) / 2 - places.at.reduce(0) { $0 + $1.x } / CGFloat(max(1, n))) / 2; places.at = places.at.map { CGPoint(x: $0.x + off, y: $0.y) } }
        for (bird, p) in zip(model.birds, places.at) {
            let box = CGRect(x: p.x - places.size / 2, y: p.y - places.size / 2, width: places.size, height: places.size)
            if let image = source.content.discs[bird.seen.taxonID] { c.draw(Image(decorative: image, scale: 1).interpolation(.high), in: box) }
            else { c.fill(Path(ellipseIn: box), with: .color(palette.feather(bird.color))); if places.size > 30 { ReviewPlume.draw(c, in: box, palette: palette, flipped: bird.k % 2 == 1) } }
        }
        caption(pen, size, L("\(n.grouped) 种鸟"), review.isFirstYear ? L("图鉴的第一年") : review.totals.new > 0 ? L("其中新增 \(review.totals.new.grouped) 种") : L("没有新增"))
    }

    /// The number as a window onto its bird.
    @ViewBuilder private func milestone(_ size: CGSize) -> some View {
        if let model = source.milestones, let item = model.items.last {
            let W = size.width, H = size.height, wide = shape == .wide, count = item.milestone.count, unit = ReviewFigures.path(count, size: 1000, at: .zero).boundingRect
            let f = min((W - 2 * m) / unit.width, wide ? (H - 2 * m - 122) / unit.height : .infinity) * 1000, cy = wide ? (H - 122) / 2 : H * 0.45
            let figures = ReviewFigures.path(count, size: f, at: CGPoint(x: W / 2 - unit.midX * f / 1000, y: cy - unit.midY * f / 1000))
            if let shot = model.photos[model.items.count - 1] {
                let b = shot.bird ?? CGRect(x: 0.3, y: 0.25, width: 0.4, height: 0.5), ar = CGFloat(shot.own.width) / CGFloat(shot.own.height), cover = max(W, H * ar)
                let pw = max(cover, min(CGFloat(shot.own.width) * 1.25, unit.width * f / 1000 * 1.02 / b.width, max(f * 0.705 * 1.75, H * 0.5) / b.height * ar)), ph = pw / ar
                let x = min(0, max(W - pw, W / 2 - b.midX * pw)), y = min(0, max(H - ph, cy - b.midY * ph))
                Image(decorative: shot.toned, scale: 1).resizable().interpolation(.high).frame(width: pw, height: ph).offset(x: x, y: y)
                Color(review: palette.deep, 0.3)
                Image(decorative: shot.own, scale: 1).resizable().interpolation(.high).frame(width: pw, height: ph).offset(x: x, y: y).frame(width: W, height: H, alignment: .topLeading).clipShape(ReviewWindowFigures(path: figures))
            } else {
                RadialGradient(colors: [ReviewPalette.blend(palette.grounds[0], palette.feathers[3], 0.18), palette.grounds[0], palette.grounds[1], palette.deep].map { Color(review: $0) }, center: UnitPoint(x: 0.62, y: 0.34), startRadius: 0, endRadius: max(W, H) * 1.05)
                ReviewQuill(palette: palette, color: model.items.count - 1).frame(width: H * 320 / 900, height: H).rotationEffect(.degrees(wide ? 14 : 10)).offset(x: W * (wide ? 0.6 : 0.44), y: -H * 0.02)
                figures.fill(.white)
            }
            art { c in caption(ReviewPen(context: c), size, item.name, L("第 \(count.grouped) 种") + " · " + ReviewText.day(item.milestone.date)) }
        }
    }

    /// A small sheet, one picture for every month there is; the paper shows between them.
    private func months(_ c: GraphicsContext, _ size: CGSize) {
        let model = source.months, items = model.items.compactMap { $0 }, W = size.width, H = size.height, g: CGFloat = 9, n = items.count
        guard n > 0 else { return }
        func off(_ r: Int) -> CGFloat { let c = CGFloat(n) / CGFloat(r); return abs(log((W - (c - 1) * g) / c / ((H - CGFloat(r - 1) * g) / CGFloat(r)) / (shape == .wide ? 1.3 : 0.86))) }
        let rows = (1...n).min { off($0) < off($1) }!, height = (H - CGFloat(rows - 1) * g) / CGFloat(rows), least = n / rows, more = n - least * rows; var i = 0
        for r in 0..<rows {
            let columns = least + (r < more ? 1 : 0), width = (W - CGFloat(columns - 1) * g) / CGFloat(columns)
            for q in 0..<columns {
                let item = items[i], box = CGRect(x: CGFloat(q) * (width + g), y: CGFloat(r) * (height + g), width: width, height: height); i += 1
                var cell = c; cell.clip(to: Path(box))
                if let photo = model.photos[item.id] {
                    let bird = photo.bird ?? CGRect(x: 0.4, y: 0.35, width: 0.2, height: 0.2), s = CGSize(width: photo.image.width, height: photo.image.height), cut = PhotoSubjectCache.crop(bird, size: s, aspect: width / height, focus: .card), k = width / cut.width
                    cell.draw(Image(decorative: photo.image, scale: 1).interpolation(.high), in: CGRect(x: box.minX - cut.minX * k, y: box.minY - cut.minY * k, width: s.width * k, height: s.height * k))
                } else {
                    cell.fill(Path(box), with: .color(Color(review: ReviewPalette.blend(palette.grounds[0], palette.grounds[1], 0.55))))
                    let k = min(width / 268, height * 0.96 / 204); var f = cell; f.translateBy(x: box.midX, y: box.maxY); f.scaleBy(x: k, y: k); item.feathers.draw(f, palette)
                }
                if model.photos[item.id] != nil { cell.addFilter(.shadow(color: .black.opacity(0.6), radius: 5)) }
                ReviewPen(context: cell).put(ReviewText.month(item.id + 1), box.minX + 16, box.maxY - 16, 22, .semibold, stand: .foot)
            }
        }
    }

    /// The one day, its birds written all round the photo.
    private func day(_ c: GraphicsContext, _ size: CGSize) {
        guard let model = source.day else { return }
        let pen = ReviewPen(context: c), W = size.width, H = size.height, wide = shape == .wide, f: CGFloat = wide ? 150 : 176, u = f * 0.265, hero = model.birds[model.last], n = model.birds.count
        let at = YearReview.monthDay(Int(model.dayOfYear), year: review.year), parts = ReviewText.large(month: at.month, day: at.day), tops = parts.filter(\.large).map { pen.ink($0.text, f, .bold, tracking: -0.045 * f).top }, y = m + (tops.max() ?? f * 0.7)
        var x = m
        for part in parts {
            let s = part.large ? f : u, w: Font.Weight = part.large ? .bold : .semibold, track = part.large ? -0.045 * f : 0
            pen.put(part.text, x, y, s, w, tracking: track); x += pen.ink(part.text, s, w, tracking: track).width + f * (part.large ? 0.055 : 0.12)
        }
        let lead = model.day.isMostSeen ? L("看到 \(model.day.seen) 种") : L("新增 \(model.day.new) 种"), ink = pen.ink(lead, 30, .semibold); pen.put(lead, m, y + 26, 30, .semibold, stand: .top)
        // The names reach out from the round photo; the whole of it stands in the middle of what is left, and on its side ends at the margin.
        // Long names, as in English, take a smaller type first and then some of the round photo's room.
        let step = 2 * Double.pi / Double(n), most: CGFloat = wide ? 196 : 204
        func type(_ R: CGFloat) -> CGFloat { max(12.5, min(22, step * (R + 26) * 0.62)) }
        func room(_ angle: Double, _ R: CGFloat) -> CGFloat { min((wide ? 330 : W / 2 - 12) / max(0.01, abs(cos(angle))), (wide ? H / 2 - 12 : (H - y - 70) / 2) / max(0.01, abs(sin(angle)))) - R - 26 }
        // A little more than measured: small type is set wider.
        let widths = model.birds.map { pen.ink($0.name, 20, $0.index == hero.index ? .bold : .medium).advance / 20 * 1.08 }
        // Where the first one stands: between two of twelve, as on a clock, unless the longest fit better otherwise.
        var R = most, small = type(most), turn = 0.5
        func fits(_ r: CGFloat, _ size: CGFloat, _ turn: Double) -> Bool { !widths.enumerated().contains { i, width in width * size > room(-Double.pi / 2 + (Double(i) + turn) * step, r) } }
        search: for (r, floor) in [(most, 17.0), (most - 20, 16), (most - 36, 15), (most - 50, 13.5), (most - 58, 12.5)] {
            R = r; small = type(r)
            while true { for t in [0.5, 0, 0.25] where fits(r, small, t) { turn = t; break search }; if small <= floor { break }; small = max(floor, small - 0.5) }
        }
        let names = model.birds.enumerated().map { i, bird -> (angle: Double, text: String, far: CGFloat) in
            var text = bird.name; let weight: Font.Weight = bird.index == hero.index ? .bold : .medium
            let angle = -Double.pi / 2 + (Double(i) + turn) * step
            while text.count > 2, pen.ink(text, small, weight).advance > room(angle, R) { text = String(text.dropLast(text.hasSuffix("…") ? 2 : 1)) + "…" }
            return (angle, text, R + 26 + pen.ink(text, small, weight).width)
        }
        let reach = max(R, names.map { cos($0.angle) * $0.far }.max() ?? R), head = y + 26 + ink.top + ink.bottom, o = CGPoint(x: wide ? W - m - reach : W / 2, y: wide ? H / 2 : (head + H) / 2)
        let halo = Color(review: ReviewPalette.blend(palette.glow, palette.feathers[0], 0.06))
        c.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(stops: [.init(color: halo.opacity(0.85), location: 0), .init(color: halo.opacity(0.6), location: 0.3), .init(color: halo.opacity(0), location: 1)]), center: o, startRadius: R * 0.85, endRadius: R * 2.2))
        let round = CGRect(x: o.x - R, y: o.y - R, width: 2 * R, height: 2 * R); var inside = c; inside.clip(to: Path(ellipseIn: round))
        inside.fill(Path(round), with: .radialGradient(Gradient(colors: [ReviewPalette.blend(palette.grounds[0], palette.feathers[0], 0.42), ReviewPalette.blend(palette.grounds[0], palette.feathers[0], 0.24), palette.grounds[0]].map { Color(review: $0) }), center: CGPoint(x: o.x + R * 0.2, y: o.y - R * 0.3), startRadius: 0, endRadius: R * 1.1))
        if let shot = model.shots[hero.index] { inside.draw(Image(decorative: shot.image, scale: 1).interpolation(.high), in: ReviewGlass.lens(shot, o, R)) }
        else { let h = R * 1.92, w = h * 320 / 900; inside.translateBy(x: o.x, y: o.y); inside.rotate(by: .radians(0.42)); inside.translateBy(x: -w / 2, y: -h / 2); ReviewQuill.draw(inside, size: CGSize(width: w, height: h), palette: palette, color: hero.color) }
        // The names stand round it like rays, each read from its own side; from the top, clockwise.
        for (bird, name) in zip(model.birds, names) {
            let a = name.angle, ca = cos(a), sa = sin(a), me = bird.index == hero.index, left = ca < -1e-6; var p = Path()
            p.move(to: CGPoint(x: o.x + ca * (R + 8), y: o.y + sa * (R + 8))); p.addLine(to: CGPoint(x: o.x + ca * (R + 17), y: o.y + sa * (R + 17)))
            c.stroke(p, with: .color(me ? Color(review: palette.bright) : .white.opacity(0.6)), style: StrokeStyle(lineWidth: me ? 2.6 : 1.4, lineCap: .round))
            var t = c; t.translateBy(x: o.x + ca * (R + 26), y: o.y + sa * (R + 26)); t.rotate(by: .radians(left ? a + .pi : a))
            t.draw(AtlasTypesetting.text(name.text).font(.system(size: small, weight: me ? .bold : .medium)).foregroundStyle(.white.opacity(me ? 1 : 0.82)), at: .zero, anchor: left ? .trailing : .leading)
        }
    }
}
private struct ReviewWindowFigures: Shape { let path: Path; func path(in rect: CGRect) -> Path { path } }
