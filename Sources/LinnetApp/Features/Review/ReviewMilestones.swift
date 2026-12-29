import CoreText
import LinnetCore
import SwiftUI

/// The figures of a milestone as outlines, set a little closer than type is: they are a window as well as a number.
@MainActor enum ReviewFigures {
    static let tight = 0.045
    private static let font = NSFont.systemFont(ofSize: 1000, weight: .heavy)
    private static let glyphs: [(path: CGPath, advance: Double)] = (0...9).map { digit in
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(digit)", attributes: [.font: font])), run = (CTLineGetGlyphRuns(line) as! [CTRun])[0]
        var glyph = CGGlyph(); CTRunGetGlyphs(run, CFRange(location: 0, length: 1), &glyph)
        let own = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
        return (CTFontCreatePathForGlyph(own, glyph, nil) ?? CGMutablePath(), CTLineGetTypographicBounds(line, nil, nil, nil) / 1000 - tight)
    }
    static func advance(_ digit: Int) -> Double { glyphs[digit].advance }
    static func width(_ n: Int) -> Double { digits(n).reduce(0) { $0 + advance($1) } }
    static func digits(_ n: Int) -> [Int] { String(n).compactMap(\.wholeNumberValue) }
    /// One figure on the baseline at `p`.
    static func figure(_ digit: Int, size: CGFloat, at p: CGPoint) -> Path { Path(glyphs[digit].path).applying(CGAffineTransform(a: size / 1000, b: 0, c: 0, d: -size / 1000, tx: p.x, ty: p.y)) }
    static func path(_ n: Int, size: CGFloat, at p: CGPoint) -> Path {
        var x = p.x, path = Path(); for d in digits(n) { path.addPath(figure(d, size: size, at: CGPoint(x: x, y: p.y))); x += advance(d) * size }
        return path
    }
}

/// 里程碑: the number rolls up to the milestone in white; the photo shows through its strokes in its own colours while all round it is the
/// year's; then one passes through the number into the whole photo.
@MainActor final class ReviewMilestonesModel: ObservableObject {
    struct Item { let milestone: YearReview.Milestone; let picture: ReviewContent.Picture?; let name: String }
    struct Placed { var box: CGRect; var right: CGFloat? ; var isNarrow: Bool }
    static let stay = 4500.0, turn = 5000.0, hold = 1150.0, look = 2250.0, dive = 1050.0

    let content: ReviewContent, items: [Item]
    private(set) var grid = ReviewGrid(CGSize(width: 1280, height: 800))
    /// The large figures: their size and baseline; and the small ones they end as.
    private(set) var size: CGFloat = 400, base: CGFloat = 500, small: CGFloat = 196, smallBase: CGFloat = 544
    @Published private(set) var photos: [Int: (own: CGImage, toned: CGImage, bird: CGRect?)] = [:] { didSet { place() } }
    private(set) var placed: [Int: Placed] = [:]
    private var throughs: [Int: CGPoint] = [:]
    /// From which to which, and how far, in milliseconds; a large number is at rest.
    /// `short`: the one before had not come to its photo yet; `rolls`: the number its figures had come to, from which they go on.
    struct Moment: Equatable { var from: Int?; var to: Int; var t: Double; var short = false; var rolls: Double? }
    var moment: Moment { didSet { picture.send(); let now = Self.told(moment); if now != told { told = now } } }
    /// The same for the words, which move only as the old ones go and as the new ones land.
    private(set) var told = Moment(from: nil, to: 0, t: 1e9) { didSet { text.send() } }
    private static func told(_ m: Moment) -> Moment { var m = m; if m.t >= 170, m.t < look + dive * 0.6 { m.t = 170 } else if m.t > turn - 600 { m.t = 1e9 }; return m }
    private(set) var lit: [Int: CGFloat] = [:] { didSet { if lit != oldValue { text.send() } } }
    @Published var wordsAside = false
    /// Said when the picture has moved, and when the words have changed: what follows the one is not made again for the other.
    let picture = ReviewSignal(), text = ReviewSignal()
    let runner = ReviewRunner()
    private var firstFrom: Int

    init?(_ content: ReviewContent) {
        let list = content.review.milestones; guard !list.isEmpty else { return nil }
        self.content = content
        items = list.map { Item(milestone: $0, picture: content.picture($0.taxonID, on: $0.date), name: content.name($0.taxonID)) }
        firstFrom = content.review.lifeCount - content.review.totals.new
        let first = max(0, list.count - 3); if first > 0 { firstFrom = list[first - 1].count }
        moment = Moment(from: nil, to: list.count - 1, t: 1e9); layout(grid); rest()
    }
    /// The photos are read before the page is turned to.
    func load() async {
        for (i, item) in items.enumerated().reversed() where photos[i] == nil {
            guard let picture = item.picture, let photo = await content.load(picture, pixels: 2400) else { continue }
            let image = photo.image, palette = content.palette
            if let toned = await Task.detached(priority: .userInitiated, operation: { Self.toned(image, palette) }).value { photos[i] = (image, toned, photo.bird) }
        }
    }
    /// The photo in the year's four tones, by its light and dark alone.
    nonisolated static func toned(_ photo: CGImage, _ palette: ReviewPalette) -> CGImage? {
        let scale = min(1, 1400 / CGFloat(max(photo.width, photo.height))), w = Int(CGFloat(photo.width) * scale), h = Int(CGFloat(photo.height) * scale)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let data = context.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return nil }
        context.interpolationQuality = .high; context.draw(photo, in: CGRect(x: 0, y: 0, width: w, height: h))
        let tones = palette.tones, table = (0..<256).map { v -> (UInt8, UInt8, UInt8) in let at = min(2.999, Double(v) / 255 * 3), k = Int(at), c = ReviewPalette.blend(tones[k], tones[k + 1], at - Double(k)); return (UInt8(c >> 16 & 255), UInt8(c >> 8 & 255), UInt8(c & 255)) }
        for i in 0..<w * h { let v = (Int(data[i * 4]) * 77 + Int(data[i * 4 + 1]) * 151 + Int(data[i * 4 + 2]) * 28) >> 8, c = table[min(255, v)]; data[i * 4] = c.0; data[i * 4 + 1] = c.1; data[i * 4 + 2] = c.2 }
        return context.makeImage()
    }

    func layout(_ grid: ReviewGrid) {
        self.grid = grid
        let top = grid.top + grid.pick(44, 56, 72), foot = grid.foot - grid.pick(96, 104, 136), wide = items.map { ReviewFigures.width($0.milestone.count) }.max()!
        size = min((foot - top) / 0.705, (grid.width - 2 * grid.margin) / wide); base = (top + foot + size * 0.705) / 2
        small = min(grid.pick(152, 196, 264), grid.span(8) / wide); smallBase = grid.foot - grid.pick(84, 96, 132)
        throughs = [:]; place()
    }
    func left(_ i: Int) -> CGFloat { (grid.width - ReviewFigures.width(items[i].milestone.count) * size) / 2 }
    /// The photo placed by its bird: small birds are brought nearer, as far as the photo's own pixels allow, and the words go where the bird is not.
    private func place() {
        for (i, photo) in photos {
            let W = grid.width, H = grid.height, ar = CGFloat(photo.own.width) / CGFloat(photo.own.height), pixels = CGFloat(photo.own.width), b = photo.bird ?? CGRect(x: 0.3, y: 0.25, width: 0.4, height: 0.5), cover = max(W, H * ar)
            let edge = b.minX < 0.012 || b.maxX > 0.988 || b.minY < 0.012 || b.maxY > 0.985; var pw = cover
            if photo.bird != nil { pw = cover * max(1, min(2.4, pixels / cover, 0.52 * H / (b.height * cover / ar), 0.52 * W / (b.width * cover))) }
            if !edge, b.height * pw / ar > 0.86 * H { pw = max(H * ar, 0.86 * H / b.height * ar) }
            let ph = pw / ar, x = pw < W ? W - pw : min(0, max(W - pw, 0.62 * W - b.midX * pw)), y = min(0, max(H - ph, max(0.42 * H - b.midY * ph, edge ? -1e9 : 0.075 * H - b.minY * ph)))
            let wide = ReviewFigures.width(items[i].milestone.count) * small + grid.pick(38, 49, 62), y0 = smallBase - 0.72 * small
            func over(_ at: CGFloat) -> CGFloat {
                guard photo.bird != nil else { return 0 }
                let across = max(0, min(at + wide, x + b.maxX * pw) - max(at, x + b.minX * pw)) / wide, down = max(0, min(grid.foot, y + b.maxY * ph) - max(y0, y + b.minY * ph)) / (grid.foot - y0)
                return across * down
            }
            let l = over(grid.margin), r = over(W - grid.margin - wide)
            placed[i] = Placed(box: CGRect(x: x, y: y, width: pw, height: ph), right: pw >= W - 1 && l > 0.25 && r < 0.3 && r < l - 0.2 ? W - grid.margin : nil, isNarrow: pw < W - 1)
        }
    }
    /// A point well inside a stroke, near the middle: that is where one passes through.
    func through(_ i: Int) -> CGPoint {
        if let known = throughs[i] { return known }
        let q = 4.0, w = Int(grid.width / q), h = Int(grid.height / q)
        guard let map = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return CGPoint(x: grid.width / 2, y: grid.height / 2) }
        map.translateBy(x: 0, y: Double(h)); map.scaleBy(x: 1 / q, y: -1 / q); map.setFillColor(gray: 1, alpha: 1)
        map.addPath(ReviewFigures.path(items[i].milestone.count, size: size, at: CGPoint(x: left(i), y: base)).cgPath); map.fillPath()
        let raw = map.data!.bindMemory(to: UInt8.self, capacity: w * h); var d = (0..<w * h).map { raw[$0] > 127 ? Float(1e6) : 0 }
        for y in 1..<h { for x in 1..<(w - 1) { let k = y * w + x; d[k] = min(d[k], d[k - 1] + 1, d[k - w] + 1, min(d[k - w - 1], d[k - w + 1]) + 1.41) } }
        for y in stride(from: h - 2, through: 0, by: -1) { for x in stride(from: w - 2, to: 0, by: -1) { let k = y * w + x; d[k] = min(d[k], d[k + 1] + 1, d[k + w] + 1, min(d[k + w + 1], d[k + w - 1]) + 1.41) } }
        var best = (s: -1e9, x: w / 2, y: h / 2)
        for y in 0..<h { for x in 0..<w where d[y * w + x] > 0 { let s = Double(d[y * w + x]) - hypot(Double(x) - Double(w) * 0.52, Double(y) - Double(h) * 0.42) * 0.05; if s > best.s { best = (s, x, y) } } }
        let p = CGPoint(x: Double(best.x) * q, y: Double(best.y) * q); throughs[i] = p; return p
    }

    // MARK: Moving

    /// By itself it goes through the last three only.
    func tour(at t: Double) -> Bool {
        let n = items.count, first = max(0, n - 3), k = min(n - 1, first + Int(t / Self.stay)), u = t - Double(k - first) * Self.stay
        isTouring = true; moment = Moment(from: k > first ? k - 1 : nil, to: k, t: u)
        var bars: [Int: CGFloat] = [:]
        for i in first...k { bars[i] = i < k ? 1 : CGFloat(k == n - 1 ? ReviewMotion.out(u / 900) : min(1, u / Self.stay)) }
        lit = bars
        return t < Double(n - 1 - first) * Self.stay + Self.turn
    }
    /// Left half way it ends as if it had been seen through.
    private var isTouring = false
    func rest() { runner.stop(); if isTouring { isTouring = false; moment.to = items.count - 1 }; moment = Moment(from: nil, to: moment.to, t: 1e9); lit = [moment.to: 1] }
    func go(_ k: Int) {
        let a = moment.to; guard a != k || runner.isRunning else { return }
        wordsAside = false; isTouring = false
        if a == k { rest(); return }
        let short = runner.isRunning && moment.t < Self.look + Self.dive * 0.7, rolls = runner.isRunning && moment.t < Self.hold ? count(moment) : nil
        moment = Moment(from: a, to: k, t: 0, short: short, rolls: rolls)
        runner.run({ [weak self] (t: Double) -> Bool in
            guard let self else { return false }
            moment = Moment(from: a, to: k, t: t, short: short, rolls: rolls); lit = [k: ReviewMotion.out(t / 500)]; return t < Self.turn
        }, end: { [weak self] in guard let self else { return }; moment.to = k; rest() })
    }
    /// What the figures show.
    func count(_ m: Moment) -> Double { ReviewMotion.mix(m.rolls ?? Double(m.from.map { items[$0].milestone.count } ?? firstFrom), Double(items[m.to].milestone.count), ReviewMotion.glide((m.t - 60) / Self.hold)) }
    func putAway() { wordsAside = false }
}

struct ReviewMilestonesPage: View {
    @ObservedObject var model: ReviewMilestonesModel
    let wordsGone: Bool
    private var palette: ReviewPalette { model.content.palette }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ReviewPart(model.picture) { pictures(model.moment) }
            ReviewPart(model.picture) { let m = model.moment; Canvas(opaque: false) { c, _ in MainActor.assumeIsolated { counter(c, m); feathers(c, m) } } }.allowsHitTesting(false).opacity(wordsGone ? 0 : 1)
            Color.clear.contentShape(.rect).onTapGesture { if model.runner.isRunning { model.rest() } else if model.photos[model.moment.to] != nil { model.wordsAside.toggle() } }
            ZStack(alignment: .topLeading) { ReviewPart(model.text) { page(model.told) }; ReviewPart(model.text) { choices(model.told.to) } }
            .opacity(wordsGone || model.wordsAside ? 0 : 1).allowsHitTesting(!model.wordsAside)
        }
        .animation(.easeOut(duration: 0.35), value: model.wordsAside)
        .frame(width: model.grid.width, height: model.grid.height, alignment: .topLeading).clipped()
    }
    private func gone(_ t: Double, _ last: Double, after: Double = 0) -> Double { 1 - ReviewMotion.smooth((t - after) / last) }
    private func pictures(_ m: ReviewMilestonesModel.Moment) -> some View {
        ZStack(alignment: .topLeading) {
            still
            if let from = m.from, m.t < 940 { scene(from).opacity(gone(m.t, 420, after: 520)) }
            scene(m.to).scaleEffect(near).opacity(ReviewMotion.smooth((m.t - 160) / 760))
            if let from = m.from, m.t < 420, !m.short { whole(from).opacity(gone(m.t, 420)) }
            window(m.to, m.t)
            shade(m)
        }
    }
    private func page(_ m: ReviewMilestonesModel.Moment) -> some View {
        let grid = model.grid, land: Double = m.t > 1e8 ? 1e9 : m.t - ReviewMilestonesModel.look - ReviewMilestonesModel.dive * 0.7
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ReviewLine(text: L("里程碑"), size: grid.titleSize, weight: .semibold, x: grid.margin, y: grid.titleLine)
            if let from = m.from, m.t < 170, !m.short { words(from, 1e9).opacity(gone(m.t, 170)) }
            words(m.to, land)
        }
    }
    @ViewBuilder private func choices(_ to: Int) -> some View {
        let grid = model.grid, count = model.items.count, columns = count <= 4 ? min(3, 12 / count) : count <= 6 ? 2 : 1
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if count > 1 {
                ForEach(Array(model.items.prefix(12).enumerated()), id: \.offset) { i, item in
                    ReviewChoice(grid: grid, title: L("\(item.milestone.count.grouped) 种"), note: ReviewText.day(item.milestone.date), lit: model.lit[i] ?? 0, on: i == to, x: grid.x(i * columns), width: grid.span(columns)) { model.go(i) }
                }
            }
        }
    }
    /// The photo comes a little nearer as one looks.
    private var near: CGFloat { let t = model.moment.t; return t > 1e8 ? 1 : 1 + 0.10 * (1 - ReviewMotion.out((t - 160) / 4300, 2.2)) }

    private var still: some View {
        RadialGradient(colors: [ReviewPalette.blend(palette.grounds[0], palette.feathers[3], 0.18), palette.grounds[0], palette.grounds[1], ReviewPalette.blend(palette.grounds[1], palette.deep, 0.3)].map { Color(review: $0) },
                       center: UnitPoint(x: 0.62, y: 0.34), startRadius: 0, endRadius: max(model.grid.width, model.grid.height) * 1.05)
    }
    @ViewBuilder private func photo(_ i: Int, _ image: CGImage) -> some View {
        if let placed = model.placed[i] {
            ZStack(alignment: .topLeading) {
                Color.clear
                if placed.isNarrow {
                    Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: model.grid.width, height: model.grid.height).blur(radius: 50, opaque: true).clipped()
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: placed.box.width, height: placed.box.height)
                        .mask { LinearGradient(stops: ReviewShade.stops(0, from: 0, to: 1, between: 0, and: min(1, model.grid.width * 0.2 / placed.box.width)), startPoint: .leading, endPoint: .trailing) }.offset(x: placed.box.minX, y: placed.box.minY)
                } else { Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: placed.box.width, height: placed.box.height).offset(x: placed.box.minX, y: placed.box.minY) }
            }
            .frame(width: model.grid.width, height: model.grid.height, alignment: .topLeading).clipped()
        }
    }
    /// All in the year's colours, darkened a little.
    @ViewBuilder private func scene(_ i: Int) -> some View {
        if let shot = model.photos[i] { ZStack { photo(i, shot.toned); Color(review: palette.deep, 0.44) } } else { still }
    }
    @ViewBuilder private func whole(_ i: Int) -> some View { if let shot = model.photos[i] { photo(i, shot.own) } else { feather(i, 1e9) } }

    /// The photo in its own colours, seen through the figures, which one then goes through.
    @ViewBuilder private func window(_ i: Int, _ t: Double) -> some View {
        if let shot = model.photos[i] {
            let M = ReviewMilestonesModel.self, open = ReviewMotion.smooth((t - M.hold) / 520), dive = ReviewMotion.clamp((t - M.look) / M.dive)
            if open > 0 {
                if dive >= 1 { photo(i, shot.own).scaleEffect(near) } else {
                    let e = pow(dive, 1.55), c = model.through(i), scale = exp(e * log(8.5)), to = CGPoint(x: c.x + (model.grid.width / 2 - c.x) * e, y: c.y + (model.grid.height / 2 - c.y) * e)
                    let figures = ReviewFigures.path(model.items[i].milestone.count, size: model.size, at: CGPoint(x: model.left(i), y: model.base)).applying(CGAffineTransform(translationX: to.x, y: to.y).scaledBy(x: scale, y: scale).translatedBy(x: -c.x, y: -c.y))
                    photo(i, shot.own).scaleEffect(near).mask { ZStack { Color.white.opacity(ReviewMotion.smooth((dive - 0.42) / 0.58)); figures.fill(.white) } }.opacity(open)
                }
            }
        } else { feather(i, t) }
    }
    /// Without a photo, one large feather of the year comes down behind the number.
    private func feather(_ i: Int, _ t: Double) -> some View {
        let grid = model.grid, h = grid.height * 1.02, w = h * 320 / 900, e = ReviewMotion.out((t - 1050) / 1700, 4)
        return ReviewQuill(palette: palette, color: i).frame(width: w, height: h).shadow(color: Color(review: palette.deep, 0.56), radius: 15, y: 14).rotationEffect(.degrees(24))
            .offset(x: grid.width * 0.68 - w / 2, y: -grid.height * 0.075).offset(y: (1 - e) * grid.height * -0.07).rotationEffect(.degrees((1 - e) * -7)).opacity(ReviewMotion.smooth((t - 1050) / 560)).allowsHitTesting(false)
    }
    private func shade(_ m: ReviewMilestonesModel.Moment) -> some View {
        let right = model.placed[m.to]?.right != nil, land = m.t - ReviewMilestonesModel.look - ReviewMilestonesModel.dive * 0.7, up = max(0.55 * ReviewMotion.smooth(m.t / 500), ReviewMotion.smooth(land / 600))
        return ZStack {
            LinearGradient(stops: ReviewShade.stops(palette.deep, from: 0, to: 0.93, between: 0.3, and: 1), startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: ReviewShade.stops(palette.deep, from: 0.62, to: 0, between: 0, and: 0.75), startPoint: right ? .trailing : .leading, endPoint: right ? .leading : .trailing)
        }
        .opacity(model.wordsAside ? 0 : up).allowsHitTesting(false)
    }

    /// The number as a counter: each figure is a wheel, and a higher one moves only while the one below goes from nine to nought.
    private func counter(_ c: GraphicsContext, _ m: ReviewMilestonesModel.Moment) {
        guard m.t < 1e8 else { return }
        let M = ReviewMilestonesModel.self, hasPhoto = model.photos[m.to] != nil, size = model.size
        let v = model.count(m), start = m.rolls != nil ? 1 : ReviewMotion.smooth((m.from == nil ? m.t : m.t - 130) / 220)
        var c = c
        if hasPhoto {
            let open = ReviewMotion.smooth((m.t - M.hold) / 520), dive = ReviewMotion.clamp((m.t - M.look) / M.dive)
            c.opacity = start * ReviewMotion.mix(1, 0.17 * (1 - ReviewMotion.smooth(dive / 0.45)), open)
            if dive > 0 { let e = pow(dive, 1.55), p = model.through(m.to), s = exp(e * log(8.5)); c.translateBy(x: p.x + (model.grid.width / 2 - p.x) * e, y: p.y + (model.grid.height / 2 - p.y) * e); c.scaleBy(x: s, y: s); c.translateBy(x: -p.x, y: -p.y) }
        } else {
            // The white number itself goes to its place at the foot.
            let e = ReviewMotion.glide((m.t - M.look + 420) / 1100); if e >= 1 { return }
            let s = ReviewMotion.mix(1, model.small / size, e), x = model.left(m.to), ink = 0.03 * model.small
            c.opacity = start; c.translateBy(x: ReviewMotion.mix(x, model.grid.margin - ink, e), y: ReviewMotion.mix(model.base, model.smallBase, e)); c.scaleBy(x: s, y: s); c.translateBy(x: -x, y: -model.base)
        }
        guard c.opacity > 0.004 else { return }
        var columns: [(digit: Int, part: Double, width: Double, opacity: Double)] = [], carry = v - v.rounded(.down)
        for p in 0..<5 {
            let power = Int(pow(10, Double(p))), n = Int(v) / power, d = n % 10, f = p == 0 ? carry : (Int(v) / (power / 10) % 10 == 9 ? carry : 0); carry = f
            let blank = n == 0 && p > 0, e = ReviewMotion.smooth(f)
            if blank, e <= 0 { continue }
            columns.append((d, e, blank ? ReviewFigures.advance(1) * e : ReviewMotion.mix(ReviewFigures.advance(d), ReviewFigures.advance((d + 1) % 10), e), blank ? e : 1))
        }
        columns.reverse()
        var x = (model.grid.width - columns.reduce(0) { $0 + $1.width } * size) / 2; let top = model.base - 0.8555 * size
        for column in columns {
            var g = c; g.opacity *= column.opacity
            if column.part > 0 {
                let box = CGRect(x: x - 0.06 * size, y: top, width: (column.width + 0.12) * size, height: size)
                g.clipToLayer { layer in layer.fill(Path(box), with: .linearGradient(Gradient(stops: [.init(color: .clear, location: 0.06), .init(color: .white, location: 0.12), .init(color: .white, location: 0.88), .init(color: .clear, location: 0.95)]), startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + size))) }
                g.fill(ReviewFigures.figure((column.digit + 1) % 10, size: size, at: CGPoint(x: x, y: model.base + (1 - column.part) * size)), with: .color(.white))
            }
            g.fill(ReviewFigures.figure(column.digit, size: size, at: CGPoint(x: x, y: model.base - column.part * size)), with: .color(.white))
            x += column.width * size
        }
    }
    private func feathers(_ c: GraphicsContext, _ m: ReviewMilestonesModel.Moment) {
        let M = ReviewMilestonesModel.self, W = model.grid.width, H = model.grid.height
        guard m.t > M.hold, m.t < M.turn else { return }
        for i in 0..<22 {
            let r = ReviewMotion.random(i + m.to * 40), r2 = ReviewMotion.random(i + m.to * 40 + 300), t = m.t - M.hold - r2 * 650; if t < 0 { continue }
            let y = -50 + t * H * (0.00026 + 0.00016 * r) + sin(t * 0.0032 + r * 9) * 9, x = W * (0.04 + 0.92 * ReviewMotion.random(i * 5 + m.to * 11)) + sin(t * 0.0021 + r2 * 7) * W * 0.026
            let opacity = ReviewMotion.smooth(t / 300) * (1 - ReviewMotion.smooth((m.t - M.turn + 1500) / 1100)), turn = sin(t * 0.0021 + r2 * 7 + 1.2) * 0.75 + (r - 0.5) * 1.6
            ReviewPlume.falling(c, at: CGPoint(x: x, y: y), turn: turn, size: (0.55 + 0.75 * r2) * W / 1280, opacity: opacity * 0.95, color: palette.feather(i), palette: palette)
        }
    }
    private func words(_ i: Int, _ land: Double) -> some View {
        let grid = model.grid, item = model.items[i], m = item.milestone, small = model.small, number = m.count.grouped, track = -0.045 * small
        let ink = ReviewInk.edges(number, size: small, weight: .heavy, tracking: track), unit = grid.pick(25.5, 34, 43), hasPhoto = model.photos[i] != nil
        let detail = [ReviewText.day(m.date), m.place.map { locationNameParts($0).primary }, m.previous.flatMap { p in m.days.map { L("距第 \(p) 种 \(ReviewText.while_($0))") } }].compactMap { $0 }.joined(separator: " · ")
        let widest = max(ink.width + unit * 1.3, ReviewInk.edges(detail, size: grid.noteSize, weight: .regular).width, ReviewInk.edges(item.name, size: unit, weight: .semibold).width), x = model.placed[i]?.right.map { max(grid.margin, $0 - widest) } ?? grid.margin
        func rise(_ k: Int) -> (CGFloat, Double) {
            if land > 1e8 { return (0, 1) }
            if k == 0, !hasPhoto { return (0, land + ReviewMilestonesModel.look + ReviewMilestonesModel.dive * 0.7 >= ReviewMilestonesModel.look + 680 ? 1 : 0) }
            let s = (land - (k == 0 ? 0 : 140 + Double(k) * 100)) / 760; return ((1 - ReviewMotion.out(s, 3.4)) * (k == 0 ? 30 : 16), ReviewMotion.smooth(s * 1.3))
        }
        return ZStack(alignment: .topLeading) {
            Color.clear
            Group {
                ReviewLine(text: number, size: small, weight: .heavy, tracking: track, x: x, y: model.smallBase)
                ReviewLine(text: L("种"), size: unit, weight: .semibold, x: x + ink.width + grid.pick(8, 10, 14), y: model.smallBase)
            }.offset(y: rise(0).0).opacity(rise(0).1)
            ReviewLine(text: item.name, styled: AtlasTypesetting.text(item.name), size: unit, weight: .semibold, x: x, y: grid.foot - grid.pick(28, 30, 40), limit: grid.span(7)).offset(y: rise(1).0).opacity(rise(1).1)
            ReviewLine(text: detail, styled: AtlasTypesetting.text(detail), size: grid.noteSize, color: .white.opacity(0.85), x: x, y: grid.foot - grid.pick(2, 0, 2), limit: grid.span(8)).offset(y: rise(2).0).opacity(rise(2).1)
        }
        .allowsHitTesting(false)
    }
}

/// One large feather, drawn barb by barb.
struct ReviewQuill: View {
    let palette: ReviewPalette
    let color: Int
    var body: some View { Canvas { c, size in Self.draw(c, size: size, palette: palette, color: color) } }
    static func draw(_ context: GraphicsContext, size: CGSize, palette: ReviewPalette, color index: Int) {
        var g = context; g.scaleBy(x: size.width / 320, y: size.height / 900)
        let dark = Color(review: palette.deep), light = Color(review: palette.quill), color = palette.feather(index), S = 840.0, END = 0.82, slant = 0.135
        func y(_ t: Double) -> Double { 30 + t * S }
        func sx(_ t: Double) -> Double { 168 + sin(t * 2.5 + 0.2) * 22 - 14 }
        func bulge(_ t: Double, _ a: Double, _ b: Double) -> Double { pow(max(0, sin(min(1, pow(max(0, t), a)) * .pi)), b) }
        func wl(_ t: Double) -> Double { bulge(t, 0.62, 0.80) * 56 * (1 - 0.12 * t) + 0.6 }
        func wr(_ t: Double) -> Double { bulge(t, 0.70, 0.82) * 104 * (1 - 0.1 * t) + 0.6 }
        let cuts: [Int: [(Double, Double)]] = [-1: [(0.30, 0.016)], 1: [(0.205, 0.02), (0.47, 0.026)]]
        func shut(_ side: Int, _ t: Double) -> Double { for (a, b) in cuts[side]! { let d = t - a; if abs(d) < 0.05 { return (d > 0 ? 1 : -1) * b * 0.5 * pow(1 - abs(d) / 0.05, 1.6) } }; return 0 }
        var body = Path(), pale = Path(), shade = Path()
        for side in [-1, 1] {
            for i in 0..<420 {
                let t = 0.02 + Double(i) / 420 * (END + slant * 0.5), ta = t - slant * (1 - 0.35 * t); if ta < -0.05 { continue }
                let t1 = max(0.0005, ta + shut(side, ta)), w = (side < 0 ? wl(min(END, t1)) : wr(min(END, t1))) * (1 - 0.035 * ReviewMotion.random(i + side * 7)), x0 = sx(t), x1 = sx(t1) + Double(side) * w, k = ReviewMotion.random(i * 3 + side * 5)
                let a = CGPoint(x: x0, y: y(t)), m = CGPoint(x: x0 + (x1 - x0) * 0.42, y: y(t) - (y(t) - y(t1)) * 0.24), b = CGPoint(x: x1, y: y(t1))
                body.move(to: a); body.addQuadCurve(to: b, control: m)
                if k > 0.72 { pale.move(to: a); pale.addQuadCurve(to: b, control: m) } else if k > 0.4 { shade.move(to: a); shade.addQuadCurve(to: b, control: m) }
            }
            for i in 0..<44 {
                let t = 0.80 + Double(i) / 44 * 0.1, r = ReviewMotion.random(i + side * 31), r2 = ReviewMotion.random(i * 7 + side), s = Double(side); var down = Path(); down.move(to: CGPoint(x: sx(t), y: y(t)))
                down.addCurve(to: CGPoint(x: sx(t) + s * (30 + 34 * r), y: y(t) - 14 + 30 * r2), control1: CGPoint(x: sx(t) + s * (8 + 10 * r), y: y(t) - 6 - 12 * r2), control2: CGPoint(x: sx(t) + s * (20 + 20 * r), y: y(t) - 2 + 10 * r2))
                g.stroke(down, with: .color((r > 0.5 ? light : color).opacity(0.3 + 0.3 * r2)), lineWidth: 1.2)
            }
        }
        g.stroke(body, with: .color(color), style: StrokeStyle(lineWidth: 3.4, lineCap: .round)); g.stroke(shade, with: .color(dark.opacity(0.2)), lineWidth: 1.2); g.stroke(pale, with: .color(light.opacity(0.15)), lineWidth: 1.2)
        var vane = Path(); for i in 0...50 { let t = Double(i) / 50 * END, p = CGPoint(x: sx(t) - wl(t), y: y(t)); if i == 0 { vane.move(to: p) } else { vane.addLine(to: p) } }; for i in (0...50).reversed() { let t = Double(i) / 50 * END; vane.addLine(to: CGPoint(x: sx(t) + wr(t), y: y(t))) }; vane.closeSubpath()
        g.fill(vane, with: .linearGradient(Gradient(stops: [.init(color: dark.opacity(0.52), location: 0), .init(color: dark.opacity(0.16), location: 0.22), .init(color: dark.opacity(0), location: 0.5), .init(color: light.opacity(0.18), location: 1)]), startPoint: CGPoint(x: 160, y: 30), endPoint: CGPoint(x: 160, y: y(END))))
        var shaft = Path(); for i in 0...40 { let t = 0.015 + Double(i) / 40, w = 0.7 + t * 4.2, p = CGPoint(x: sx(t) - w / 2, y: y(t)); if i == 0 { shaft.move(to: p) } else { shaft.addLine(to: p) } }; for i in (0...40).reversed() { let t = 0.015 + Double(i) / 40, w = 0.7 + t * 4.2; shaft.addLine(to: CGPoint(x: sx(t) + w / 2, y: y(t))) }; shaft.closeSubpath()
        g.fill(shaft, with: .color(light))
    }
}
