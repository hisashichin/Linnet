import CoreGraphics
import Foundation
import LinnetCore

/// One upright strip of the home page's cover: an outing of the year with a finished photo, and the photo that stands for it.
struct HomeStrip: Identifiable, Equatable, Sendable {
    let photo: Photo
    var taxon: Taxon?
    /// Nil for a day with photos that belong to no outing, or to one of several.
    let outing: OutingKey?
    let taken: String
    /// How the photo ranks among the year's: featured, then stars, as the works are browsed.
    let rank: Int
    var id: UUID { photo.id }
    static func == (a: HomeStrip, b: HomeStrip) -> Bool { a.photo.id == b.photo.id && a.photo.metadata.revision == b.photo.metadata.revision && a.taxon?.id == b.taxon?.id && a.outing == b.outing }
}

enum HomeStrips {
    /// Seconds a photo stays before the next one opens.
    static let interval = 7.0
    /// So many photos take their turn in a day.
    static let size = 5

    static func taken(_ photo: Photo) -> String? { photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal }
    /// A member's finished photos of the day a photo was taken on.
    static func sameDay(_ taken: String, person: UUID?) -> PhotoBrowseFilter {
        var filter = PhotoBrowseFilter(); filter.mediaRole = .personal; filter.personID = person
        filter.searchWords = [PhotoSearchWord(text: "", dayPatterns: [taken.prefix(10) + "%"])]
        return filter
    }
    /// Earliest first, as the strips stand.
    static func inTime(_ photos: [Photo]) -> [Photo] { photos.sorted { (taken($0) ?? "", $0.fields.subsecond ?? "", $0.id.uuidString) < (taken($1) ?? "", $1.fields.subsecond ?? "", $1.id.uuidString) } }

    /// A strip for every outing with a finished photo, earliest first. `photos` come best first; an outing shows the best of a named
    /// species before one of none. With fewer than five of them the next best photos, one of each species, have strips of their own.
    static func made(photos: [Photo], names: [UUID: Taxon], outings: [Outing], links: [UUID: Set<OutingKey>]) -> [HomeStrip] {
        let days = Dictionary(grouping: outings, by: \.date), index = OutingIndex(outings), known = Dictionary(outings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var all: [HomeStrip] = [], places: [String] = [], best: [String: Int] = [:]
        for (rank, photo) in photos.enumerated() {
            guard let taken = taken(photo), taken.count >= 10 else { continue }
            let day = String(taken.prefix(10)), linked = Set((links[photo.id] ?? []).compactMap { index[$0] }).compactMap { known[$0] }
            let there = days[day] ?? [], among = there + linked.filter { a in !there.contains { $0.id == a.id } }
            let outing = among.isEmpty ? nil : OutingsModel.outing(of: photo, in: among, links: links).outing
            let place = outing.map { "\($0.id.date)|\($0.id.place)|\($0.id.checklist)" } ?? "day|" + day
            all.append(HomeStrip(photo: photo, taxon: names[photo.id], outing: outing?.id, taken: taken, rank: rank)); places.append(place)
            if let at = best[place] { if all[at].taxon == nil, names[photo.id] != nil { best[place] = all.count - 1 } } else { best[place] = all.count - 1 }
        }
        var chosen = Set(best.values)
        if chosen.count < size {
            var species = Set(chosen.compactMap { all[$0].taxon?.id })
            for at in all.indices where chosen.count < size && !chosen.contains(at) { if let taxon = all[at].taxon, species.insert(taxon.id).inserted { chosen.insert(at) } }
        }
        return chosen.map { all[$0] }.sorted { ($0.taken, $0.rank) < ($1.taken, $1.rank) }
    }

    /// Today's photos in the order they open: the latest of the year, then from the year's beginning on; from the best thirty, one of
    /// each species, the next ones tomorrow. With the year in review, which opens first and stands last, one fewer and only the walk.
    static func today(_ strips: [HomeStrip], day: Int, review: Bool) -> [Int] {
        guard let last = strips.indices.last else { return [] }
        var species = Set<UUID>(), named: [Int] = [], rest: [Int] = []
        if !review, let taxon = strips[last].taxon { species.insert(taxon.id) }
        for at in strips.indices.sorted(by: { strips[$0].rank < strips[$1].rank }).prefix(30) where review || at != last {
            if let taxon = strips[at].taxon { if species.insert(taxon.id).inserted { named.append(at) } } else { rest.append(at) }
        }
        let wanted = size - 1, pool = named.count >= wanted ? named : named + rest.prefix(wanted - named.count)
        let start = pool.count > wanted ? day * wanted % pool.count : 0
        let walk = (0..<min(wanted, pool.count)).map { pool[(start + $0) % pool.count] }.sorted()
        return review ? walk : [last] + walk
    }
    /// Days since 1970 on the local calendar, so the set changes at local midnight.
    static func dayNumber(_ date: Date = Date()) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: Date(timeIntervalSince1970: 0)), to: calendar.startOfDay(for: date)).day ?? 0
    }
    /// The one after `open` when nobody touches the cover. `review` is where the year in review stands, after the last strip.
    static func next(after open: Int, in today: [Int], review: Int?) -> Int? {
        let round = review.map { [$0] + today } ?? today
        guard round.count > 1 else { return nil }
        // One that was opened by hand: on from there, to the right.
        guard let at = round.firstIndex(of: open) else { return today.sorted().first { $0 > open } ?? round[0] }
        return round[(at + 1) % round.count]
    }
}

/// How wide the strips stand at any moment. Each is some way open (0 closed, 1 open) and the pointer may rest on one; what is closed
/// shares what is left. The year in review, when there is one, is the last of them.
struct HomeStripLayout: Equatable, Sendable {
    let size: CGSize
    /// Each photo's width by its height.
    let ratios: [CGFloat]
    let hasReview: Bool

    var count: Int { ratios.count + (hasReview ? 1 : 0) }
    /// The line between two: none where the strips are hardly wider than it.
    var gap: CGFloat { let pitch = size.width / CGFloat(max(1, count)); return pitch < 4 ? 0 : count > 40 ? 1 : 2 }
    private var room: CGFloat { size.width - gap * CGFloat(max(0, count - 1)) }
    static let reviewClosed: CGFloat = 26
    var reviewOpen: CGFloat { ratios.isEmpty ? size.width : min(room * 0.55, size.height * 1.5).rounded() }

    /// A photo as wide as it is at this height, so that all of it shows; never most of the cover, and with few strips never narrower than they.
    func open(_ i: Int) -> CGFloat {
        if i >= ratios.count { return reviewOpen }
        let free = room - (hasReview ? Self.reviewClosed : 0), n = CGFloat(ratios.count)
        guard n > 1 else { return free }
        return max(min(free * 0.74, size.height * ratios[i]), min(free * 0.74, free / n * 1.25)).rounded()
    }
    /// The closed ones' width while `i` is open.
    func closed(_ i: Int) -> CGFloat {
        let others = ratios.count - (i < ratios.count ? 1 : 0)
        guard others > 0 else { return 0 }
        return max(0, room - open(i) - (hasReview && i < ratios.count ? Self.reviewClosed : 0)) / CGFloat(others)
    }
    /// Wide enough closed to show some of the photo, out of focus, rather than its colours alone.
    var showsClosed: Bool { closed(ratios.count - 1) >= 56 }
    /// How wide `i` is under the pointer while `main` is open.
    private func pointed(_ i: Int, main: Int) -> CGFloat { i < ratios.count ? max(min(max(78, closed(main) * 1.5), size.height * ratios[i]), closed(main) * 1.25) : 72 }

    struct Span: Equatable, Sendable { var x, width: CGFloat; var end: CGFloat { x + width } }
    /// `open` adds up to 1. `point`, 0 to 1, is how far each has grown under the pointer; `main` is the open one, on whose two sides the strips
    /// make room for one another.
    func spans(open: [Double], point: [Double] = [], main: Int = 0) -> [Span] {
        let n = count, photos = ratios.count
        guard n > 0, open.count == n else { return [] }
        var widths = [CGFloat](repeating: 0, count: n), left = room, weight: CGFloat = 0
        if hasReview { widths[photos] = Self.reviewClosed + (reviewOpen - Self.reviewClosed) * open[photos]; left -= widths[photos] }
        for i in 0..<photos where open[i] > 0 { left -= self.open(i) * open[i]; weight -= open[i] }
        weight += CGFloat(photos)
        let thin = weight > 0.0001 ? max(0, left / weight) : 0
        for i in 0..<photos { widths[i] = thin * (1 - open[i]) + (open[i] > 0 ? self.open(i) * open[i] : 0) }
        if photos == 1, !hasReview { widths[0] = room }
        if !point.isEmpty, widths.indices.contains(main) { make(&widths, open, point, main, 0..<main); make(&widths, open, point, main, (main + 1)..<n) }
        var x: CGFloat = 0
        return widths.map { w in defer { x += w + gap }; return Span(x: x, width: w) }
    }
    /// Only what is pointed at grows. The others on its side give way evenly, to four tenths of their width at most, and where they are too few the
    /// open photo gives a little of its edge. So the two ends of a side stay where they are, and the strip that answers is always under the pointer.
    private func make(_ widths: inout [CGFloat], _ open: [Double], _ point: [Double], _ main: Int, _ side: Range<Int>) {
        var wants: CGFloat = 0, has: CGFloat = 0
        for i in side { wants += grows(i, widths[i], open, point, main); has += gives(i, widths[i], open, point) }
        guard wants > 0.001 else { return }
        let theirs = min(wants, has * 0.6), its = min(wants - theirs, widths[main] * 0.25), part = (theirs + its) / wants
        for i in side { let w = widths[i]; widths[i] += grows(i, w, open, point, main) * part - (has > 0 ? gives(i, w, open, point) * theirs / has : 0) }
        widths[main] -= its
    }
    private func grows(_ i: Int, _ width: CGFloat, _ open: [Double], _ point: [Double], _ main: Int) -> CGFloat { point[i] > 0 ? max(0, pointed(i, main: main) - width) * point[i] * (1 - open[i]) : 0 }
    private func gives(_ i: Int, _ width: CGFloat, _ open: [Double], _ point: [Double]) -> CGFloat { i < ratios.count ? width * (1 - open[i]) * (1 - point[i]) : 0 }

    /// The strip that answers a pointer at `x`; `now` is the one that does already. Narrow strips are told apart by where they stand when nothing is
    /// pointed at: the grown one then goes along with the pointer. Wide ones by what is seen: it keeps answering until the pointer has left it.
    func strip(at x: CGFloat, open: [Double], main: Int, now: Int? = nil) -> Int? {
        guard x >= 0, x <= size.width else { return nil }
        let held = now.flatMap { showsClosed && $0 != main && open.indices.contains($0) ? $0 : nil }
        let spans = held.map { spans(open: open, point: only($0), main: main) } ?? spans(open: open)
        return spans.indices.min { a, b in off(spans[a], x) < off(spans[b], x) }
    }
    private func off(_ span: Span, _ x: CGFloat) -> CGFloat { max(span.x - x, x - span.end, 0) }
    func only(_ i: Int) -> [Double] { (0..<count).map { $0 == i ? 1 : 0 } }
}
