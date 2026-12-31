import CoreGraphics
import Foundation

/// Where everything stands on the works wall: the days one under another, each with its date and place at the left and its photos in rows
/// at the right. Worked out beforehand and not left to a lazy stack, which only guesses how long what it has not built is: the wall can then
/// make room for the inspector as a whole, and go to any day at once.
struct PhotoWallPlan: Equatable {
    /// The page the wall is on.
    struct Page: Equatable {
        var width: CGFloat
        /// The widest its content may be; see `atlasContentMaxWidth`.
        var limit: CGFloat?
        var inset: CGFloat
        /// The index of days stands in the first 36 points.
        var isIndexed: Bool
        /// The toolbar's small, medium or large.
        var size: Int
    }
    /// A day as it is laid out: how many photos it has, and how many lines are said of it.
    struct Entry: Equatable { let id: String; let count, lines: Int }
    struct Day: Equatable { let entry: Entry; let top, height: CGFloat; var end: CGFloat { top + height } }
    struct Row: Hashable, Identifiable { let day, row: Int; var id: Self { self } }

    static let space: CGFloat = 4, gutter: CGFloat = 20, top: CGFloat = 24, numbers: CGFloat = 30, first: CGFloat = 88, gap: CGFloat = 36, monthGap: CGFloat = 60, foot: CGFloat = 40, line: CGFloat = 24
    /// The strip above a day's photos in which its date and place are said while the inspector is out.
    static let strip: CGFloat = 33

    let columns: Int
    let side: CGFloat
    /// The photos' left edge and width; those of the words beside them; and where the page's own numbers begin.
    let left, width, labelLeft, labelWidth, head: CGFloat
    /// The words at the left have gone and stand over the photos instead.
    let saysAbove: Bool
    let days: [Day]
    let height: CGFloat

    /// `isOpen`: the inspector, `drawer` wide, stands at the page's right. The wall has as many photos in a row as without it. On a wide page it
    /// only steps aside; else the words give up their column, and the photos become a little smaller if that is not enough.
    init(_ page: Page, days entries: [Entry], isOpen: Bool, drawer: CGFloat) {
        let content = page.limit.map { min(page.width, $0) } ?? page.width, sides = max(0, (page.width - content) / 2)
        let leading = page.isIndexed ? max(page.inset, 36 - sides) : page.inset, inner = max(1, content - leading - page.inset)
        // One card of the atlas wide, as on a species' own wall.
        let cards = min(8, max(2, ((inner + Self.gutter) / 190).rounded(.down))), card = (inner - (cards - 1) * Self.gutter) / cards
        let label = max(160, min(card, inner < 700 ? 160 : 220)).rounded()
        let plain = max(1, inner - label - Self.gutter), start = sides + leading
        let edge = page.isIndexed ? max(page.inset, 36) : page.inset, beside = max(1, page.width - drawer - edge - page.inset)
        columns = PhotoTimeline.columns(size: page.size, width: min(plain, beside))
        // How far the photos reach under the inspector and its margin.
        let under = start + inner - (page.width - drawer - page.inset)
        if !isOpen || under <= 0 {
            left = start + label + Self.gutter; width = plain; labelLeft = start; saysAbove = false; head = start
        } else if under <= start - edge {
            left = start + label + Self.gutter - under; width = plain; labelLeft = start - under; saysAbove = false; head = start - under
        } else {
            left = edge; width = min(plain, beside); labelLeft = edge - label - 40; saysAbove = true; head = edge
        }
        labelWidth = label; side = (width - CGFloat(columns - 1) * Self.space) / CGFloat(columns)
        var y = Self.first, made: [Day] = []; made.reserveCapacity(entries.count)
        for entry in entries {
            // A little more between two months.
            if let last = made.last { y = last.end + (last.entry.id.prefix(7) == entry.id.prefix(7) ? Self.gap : Self.monthGap) }
            let rows = (entry.count + columns - 1) / columns, photos = CGFloat(rows) * (side + Self.space) - Self.space
            let day = Day(entry: entry, top: y, height: max(photos, saysAbove ? 0 : CGFloat(entry.lines) * Self.line - 10))
            made.append(day)
        }
        days = made; height = (made.last?.end ?? Self.first) + Self.foot
    }

    func rows(_ day: Int) -> Int { (days[day].entry.count + columns - 1) / columns }
    func rect(_ row: Row) -> CGRect { CGRect(x: left, y: days[row.day].top + CGFloat(row.row) * (side + Self.space), width: width, height: side) }
    /// The `index`th photo of a day.
    func rect(day: Int, photo index: Int) -> CGRect {
        let row = rect(Row(day: day, row: index / columns)); return CGRect(x: row.minX + CGFloat(index % columns) * (side + Self.space), y: row.minY, width: side, height: side)
    }
    /// The days between two heights, with the strip over each.
    func days(from low: CGFloat, to high: CGFloat) -> Range<Int> {
        let start = first { $0.end >= low }, end = first { $0.top - Self.strip > high }
        return start..<max(start, end)
    }
    private func first(_ test: (Day) -> Bool) -> Int {
        var low = 0, high = days.count
        while low < high { let middle = (low + high) / 2; if test(days[middle]) { high = middle } else { low = middle + 1 } }
        return low
    }
    func rows(from low: CGFloat, to high: CGFloat) -> [Row] {
        days(from: low, to: high).flatMap { day -> [Row] in
            let top = days[day].top, pitch = side + Self.space, count = rows(day)
            let from = max(0, Int(((low - top) / pitch).rounded(.down))), to = min(count - 1, Int(((high - top) / pitch).rounded(.down)))
            return from <= to ? (from...to).map { Row(day: day, row: $0) } : []
        }
    }
    /// The photo at a point of the wall: its day and its place in it.
    func photo(at point: CGPoint) -> (day: Int, index: Int)? {
        let day = first { $0.end >= point.y }, x = point.x - left, pitch = side + Self.space
        guard days.indices.contains(day), point.y >= days[day].top, x >= 0, x < width else { return nil }
        let column = Int(x / pitch), row = Int((point.y - days[day].top) / pitch), index = row * columns + column
        guard column < columns, x - CGFloat(column) * pitch <= side, point.y - days[day].top - CGFloat(row) * pitch <= side, index < days[day].entry.count else { return nil }
        return (day, index)
    }
    /// The photo at the upper left of what is seen from `offset` down, of those still partly in view.
    func firstPhoto(from offset: CGFloat) -> (day: Int, index: Int)? {
        guard let day = days.indices[first { $0.end > offset + 1 }...].first(where: { days[$0].entry.count > 0 }) else { return nil }
        let row = min(rows(day) - 1, max(0, Int(((offset + 1 - days[day].top) / (side + Self.space)).rounded(.down)) ))
        let low = days[day].top + CGFloat(row) * (side + Self.space) + side > offset + 1 ? row : min(rows(day) - 1, row + 1)
        return (day, low * columns)
    }
    /// How far down the wall is to be for a day to begin at the top.
    func offset(ofDay day: Int) -> CGFloat { max(0, days[day].top - (saysAbove ? Self.strip : 20)) }
    /// What is kept clear above a photo brought into view: the strip that stays at the top, or a little air.
    var clear: CGFloat { saysAbove ? Self.strip + 1 : 16 }
}
