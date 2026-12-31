import CoreGraphics
import QuartzCore

/// The grid of a species' page: columns 20 apart and 40 from the edges, the cover on the middle four, the
/// text on three or more at each side of it, and every line of text on a line of the page.
struct SpeciesPageGeometry: Equatable {
    static let gutter: CGFloat = 20, margin: CGFloat = 40
    let page: CGSize
    /// Room above, and the columns at each side of the middle four.
    let roomy: Bool
    let sides: Int
    let column: CGFloat
    /// The margin, wider than `margin` where the window is too low for a cover as wide as the columns would be.
    let side: CGFloat
    let top: CGFloat

    init(page: CGSize) {
        self.page = page; roomy = page.height > 700
        let rest: CGFloat = roomy ? 370 : 310, gutter = Self.gutter
        var sides = 3, side = Self.margin, column: CGFloat = 0
        while true {
            side = Self.margin; column = (page.width - 2 * side - CGFloat(3 + 2 * sides) * gutter) / CGFloat(4 + 2 * sides)
            let most = max(20, (page.height - rest - 3 * gutter) / 4)
            if column > most + 0.1 { column = most; side = (page.width - CGFloat(4 + 2 * sides) * column - CGFloat(3 + 2 * sides) * gutter) / 2 }
            if side < Self.margin + column + gutter || sides > 9 { break }
            sides += 1
        }
        self.sides = sides; self.side = side; self.column = max(20, column)
        // Height left over goes above and below alike.
        top = (roomy ? 60 : 36) + max(0, ((page.height - rest - 4 * self.column - 3 * gutter) / 2).rounded(.down))
    }
    /// A column and its gutter.
    var module: CGFloat { column + Self.gutter }
    var cover: CGFloat { 4 * column + 3 * Self.gutter }
    var middle: CGFloat { page.width / 2 }
    /// The foot of the strokes under the cover.
    var strokes: CGFloat { top + cover + 36 }
    /// The line the date, the bird's name and the number of sightings stand on, and the five below it: two, then three after a gap.
    var head: CGFloat { strokes + (roomy ? 72 : 60) }
    var lines: [CGFloat] { (roomy ? [36, 60, 108, 132, 156] : [36, 60, 96, 120, 144]).map { head + $0 } }
    /// How wide the text at each side is.
    var text: CGFloat { CGFloat(sides) * module - Self.gutter }

    // MARK: The row of covers

    /// How deep the eye is, and how the others lean: 74 degrees, further away, the first with its outer edge a column from the middle one,
    /// each after it half a column further.
    private var depth: CGFloat { 1240 * cover / 452 }
    private static let lean = CGFloat.pi * 74 / 180
    private var away: CGFloat { 250 * cover / 452 }
    /// How many places from the middle a cover can be and still be on the page.
    var reach: CGFloat { 3 + (page.width / 2 - cover / 2) / (module / 2) }

    /// Where a cover is, `k` places from the middle: the earlier ones (k > 0) at the left.
    private func pose(_ k: CGFloat) -> (x: CGFloat, z: CGFloat, turn: CGFloat, lean: CGFloat) {
        let q = abs(k), sign: CGFloat = k < 0 ? -1 : 1, half = cover / 2
        let edge = depth / (depth + away - half * sin(Self.lean)), first = (half + module) / edge - half * cos(Self.lean), more = module / 2 / edge
        let t = min(1, q), u = t * t * (3 - 2 * t)
        // On the way two of them move further apart, so that halfway they stand edge to edge like the pages of a book. There the one in front changes: while they
        // still lay over each other, a broad strip of the picture jumped.
        let apart = max(0, half * cos(Self.lean / 2) - first / 2 - 0.5) * 4 * u * (1 - u)
        return (-sign * (first * u + apart + (q > 1 ? (q - 1) * more : 0)), -away * u, sign * Self.lean * u, u)
    }
    /// Which cover lies over which: the nearer to the middle, the higher. What belongs to a cover lies just under it, and over the next.
    func height(_ k: CGFloat) -> Double { 1000 - Double(abs(k)) * 8 }
    /// 0 flat in the middle, 1 leaning.
    func leaning(_ k: CGFloat) -> CGFloat { pose(k).lean }
    /// For a view as large as the cover, lying where the middle one does. `lift`: under the pointer a leaning one turns a little this way, 0 to 1.
    func transform(_ k: CGFloat, lift: CGFloat = 0) -> CATransform3D {
        var p = pose(k); let half = cover / 2
        p.turn *= 1 - 0.1 * lift
        var t = CATransform3DIdentity; t.m34 = -1 / depth
        t = CATransform3DTranslate(t, p.x, 0, p.z); t = CATransform3DRotate(t, p.turn, 0, 1, 0)
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-half, -half, 0), t), CATransform3DMakeTranslation(half, half, 0))
    }
    /// From where to where a cover is on the page, and its height at both ends.
    func span(_ k: CGFloat) -> ClosedRange<CGFloat> {
        let p = pose(k), half = cover / 2
        let ends = [-half, half].map { x -> CGFloat in (p.x + x * cos(p.turn)) / (1 - (p.z - x * sin(p.turn)) / depth) + middle }
        return min(ends[0], ends[1])...max(ends[0], ends[1])
    }
    /// The cover under a point, the ones nearer the middle lying over the others: how many places from the middle, of those there are.
    func cover(at x: CGFloat, position: CGFloat, count: Int) -> Int? {
        let near = (0..<count).filter { abs(position - CGFloat($0)) <= reach }.sorted { abs(position - CGFloat($0)) < abs(position - CGFloat($1)) }
        return near.first { span(position - CGFloat($0)).contains(x) }
    }

    // MARK: Behind the middle one

    /// How far the day's other photos stand out over the top of the middle one, the nearest first: a hint while the pointer is on the picture, further out
    /// (`open`) once it is on them, so that each can be pointed at.
    func peeps(open: Bool) -> [CGFloat] {
        guard open else { return roomy ? [14, 25, 33] : [10, 18, 24] }
        let most = min(78, top - 8); return [0.4, 0.73, 1].map { (most * $0).rounded() }
    }
    /// How much narrower than the middle one each of them is, at each side.
    var narrower: [CGFloat] { peeps(open: false) }
    /// Which of `count` photos is under a point `up` over the top of the middle one.
    func peep(at x: CGFloat, up: CGFloat, count: Int) -> Int? {
        let ups = peeps(open: true)
        let there = min(count, ups.count)
        // The last has a little room over it: it rises when it is pointed at.
        return up <= 0 ? nil : (0..<there).first { up <= ups[$0] + ($0 == there - 1 ? 6 : 0) && abs(x - middle) <= cover / 2 - narrower[$0] }
    }

    // MARK: The strokes

    /// How far apart the strokes are: 7, or closer where they would be wider than the cover, always on whole pixels.
    static func step(count: Int, room: CGFloat, scale: CGFloat) -> CGFloat { strokes(count: count, room: room, scale: scale).step }
    /// `step`: from one day to the next. `every`: with so many days that their strokes would touch, only every second, third … has one, and those
    /// stand on whole pixels.
    static func strokes(count: Int, room: CGFloat, scale: CGFloat) -> (step: CGFloat, every: Int) {
        guard count > 1 else { return (7, 1) }
        let most = min(7, (room - 4) / CGFloat(count - 1))
        if most * scale >= 2 { return ((most * scale).rounded(.down) / scale, 1) }
        let every = Int((4 / most).rounded(.up))
        return ((most * CGFloat(every) * scale).rounded(.down) / scale / CGFloat(every), every)
    }
    /// How wide a stroke is: 2, or less where they stand so close that they would run into one bar.
    static func stroke(step: CGFloat, scale: CGFloat) -> CGFloat { min(2, max(1 / scale, (step * scale / 2).rounded(.down) / scale)) }
}
