import NatureAtlasCore
import AppKit
import SwiftUI

/// The stretch of time the growth curve shows. A missing end is the first record, or today: a range up to today stays
/// up to today as days pass.
struct GrowthRange: Equatable {
    var start: Date?
    var end: Date?
}

/// The life list's time from its first record to today, and the places a range can stand on: its two ends and the
/// first of each month.
struct GrowthTimeline: Equatable {
    let first: Date
    let today: Date
    static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.locale = Locale(identifier: "en_US_POSIX"); return c }()

    private static func month(_ date: Date) -> Date { calendar.dateInterval(of: .month, for: date)?.start ?? date }
    private static func adding(_ months: Int, to date: Date) -> Date { calendar.date(byAdding: .month, value: months, to: date) ?? date }
    private static func isJanuary(_ date: Date) -> Bool { calendar.component(.month, from: date) == 1 }
    /// Whether a place on the line is the start of a year, where it holds on a little.
    static func startsYear(_ date: Date?) -> Bool { date.map { isJanuary($0) && month($0) == $0 } ?? false }

    /// "2026-12-24" as that day's start. A date formatter took most of a tenth of a millisecond for each, and a page of six
    /// hundred species stopped for 45 ms whenever it was read again: at the very moment the curve was let go of.
    static func day(_ text: String) -> Date? {
        let parts = text.prefix(10).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2], (1...12).contains(month), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)), calendar.component(.day, from: date) == day else { return nil }
        return date
    }

    /// Today by its day, not the moment, so the range stays equal to itself and the chart is not drawn again for nothing.
    init(dates: [Date], now: Date = Date()) {
        let day = Self.calendar.startOfDay(for: now)
        self.init(first: dates.first ?? day, today: max(day, dates.last ?? day))
    }
    init(first: Date, today: Date) { self.first = first; self.today = today }

    /// Records of less than a year are read whole: there is no stretch to choose.
    var isChoosable: Bool { today.timeIntervalSince(first) > 365 * 86_400 }
    func dates(_ range: GrowthRange) -> ClosedRange<Date> {
        let start = min(max(range.start ?? first, first), Self.adding(-1, to: today))
        let end = min(max(range.end ?? today, Self.adding(1, to: start)), today)
        return max(start, first)...max(end, max(start, first))
    }
    func fraction(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(first) / max(1, today.timeIntervalSince(first))) }
    func date(at fraction: CGFloat) -> Date { first.addingTimeInterval(today.timeIntervalSince(first) * Double(min(1, max(0, fraction)))) }

    /// The place nearest a point of a line `width` long: an end, else the first of a month. January holds on over about
    /// twice a month's length, but never so far that the months beside it cannot be reached.
    func snapped(_ fraction: CGFloat, width: CGFloat, holding: Bool = true) -> Date {
        let at = date(at: fraction), points = width / CGFloat(max(1, today.timeIntervalSince(first)))
        func distance(_ date: Date) -> CGFloat { abs(CGFloat(date.timeIntervalSince(at))) * points }
        if distance(first) <= 4 { return first }
        if distance(today) <= 4 { return today }
        let before = Self.month(at), after = Self.adding(1, to: before)
        let length = CGFloat(after.timeIntervalSince(before)) * points
        let hold = min(14, length * 1.25, max(5, length * 0.9))
        let year = Self.calendar.dateInterval(of: .year, for: at)
        if let near = [year?.start, year?.end].compactMap({ $0 }).min(by: { distance($0) < distance($1) }), holding, near > first, near < today, distance(near) <= hold { return near }
        let nearest = distance(before) <= distance(after) ? before : after
        return nearest <= first ? first : nearest >= today ? today : nearest
    }

    private func normalized(start: Date, end: Date) -> GrowthRange { GrowthRange(start: start <= first ? nil : start, end: end >= today ? nil : end) }
    /// At least a month stays between the two ends.
    func moving(_ range: GrowthRange, startTo date: Date) -> GrowthRange {
        let end = dates(range).upperBound
        return normalized(start: min(date, Self.month(Self.adding(-1, to: end))), end: end)
    }
    func moving(_ range: GrowthRange, endTo date: Date) -> GrowthRange {
        let start = dates(range).lowerBound
        return normalized(start: start, end: max(date, Self.adding(range.start == nil ? 2 : 1, to: Self.month(start))))
    }
    /// The whole stretch, as many months long as it was, stopped by either end of the line.
    func sliding(_ range: GrowthRange, startTo date: Date) -> GrowthRange {
        let shown = dates(range), start = Self.month(shown.lowerBound), last = Self.adding(1, to: Self.month(today))
        let end = range.end == nil ? last : shown.upperBound
        func months(_ a: Date, _ b: Date) -> Int { Self.calendar.dateComponents([.month], from: a, to: b).month ?? 0 }
        let step = min(max(months(start, Self.month(date)), -months(Self.month(first), start)), months(end, last))
        guard step != 0 else { return range }
        return normalized(start: Self.adding(step, to: start), end: Self.adding(step, to: end))
    }
    /// The stretch under a hand that has not let go, between the months: the curve follows this, the words follow the month.
    func following(_ range: GrowthRange, _ grip: GrowthGrip, by shift: CGFloat, to fraction: CGFloat) -> ClosedRange<Date> {
        let shown = dates(range), place = date(at: fraction)
        switch grip {
        case .start: return max(first, min(place, Self.adding(-1, to: shown.upperBound)))...shown.upperBound
        case .end: return shown.lowerBound...min(today, max(place, Self.adding(1, to: shown.lowerBound)))
        case .both:
            let room = (first.timeIntervalSince(shown.lowerBound), today.timeIntervalSince(shown.upperBound))
            let by = min(max(today.timeIntervalSince(first) * Double(shift), room.0), room.1)
            return shown.lowerBound.addingTimeInterval(by)...shown.upperBound.addingTimeInterval(by)
        }
    }
    /// The first of every month between the two ends, or of every quarter, half year or year where months would stand
    /// closer than five points.
    func months(width: CGFloat) -> [Date] {
        let month = 2_629_800 / CGFloat(max(1, today.timeIntervalSince(first))) * width
        let step = [1, 3, 6, 12].first { month * CGFloat($0) >= 5 } ?? 12
        var result: [Date] = [], at = Self.month(first)
        while (Self.calendar.component(.month, from: at) - 1) % step != 0 { at = Self.adding(1, to: at) }
        while at < today { if at > first { result.append(at) }; at = Self.adding(step, to: at) }
        return result
    }
    func stepping(_ range: GrowthRange, end moves: Bool, by months: Int) -> GrowthRange {
        let shown = dates(range)
        if moves {
            let from = range.end ?? Self.adding(1, to: Self.month(today))
            return moving(range, endTo: Self.adding(months, to: from))
        }
        return moving(range, startTo: Self.adding(months, to: Self.month(shown.lowerBound)))
    }

    /// Where to begin before anything was chosen: after the latest gap of more than two years between new species, so
    /// years without records do not take most of the width.
    static func suggested(for days: [Date]) -> GrowthRange {
        let days = days.sorted()
        let after = days.indices.dropFirst().last { adding(24, to: days[$0 - 1]) < days[$0] }.map { days[$0] }
        return GrowthRange(start: after.map(month), end: nil)
    }

    /// Of the first-seen days, one per species: how many lie in the stretch, and how many there are by its end. An end on
    /// 1 January shows up to December, so that day itself is no longer in it.
    func counts(_ days: [Date], in range: GrowthRange) -> (new: Int, total: Int) {
        let shown = dates(range), total = days.filter { range.end == nil ? $0 <= shown.upperBound : $0 < shown.upperBound }.count
        return (total - days.filter { $0 < shown.lowerBound }.count, total)
    }

    static func monthName(_ date: Date) -> String { L("\(calendar.component(.year, from: date))年\(calendar.component(.month, from: date))月") }
    func startName(_ range: GrowthRange) -> String { Self.monthName(dates(range).lowerBound) }
    /// The last month shown: an end on 1 January shows up to December.
    func endName(_ range: GrowthRange) -> String { Self.monthName(range.end == nil ? today : dates(range).upperBound.addingTimeInterval(-1)) }

    /// The curve's dates along its foot: years, half years, quarters, months or days, whichever fits the stretch.
    static func ticks(_ shown: ClosedRange<Date>) -> [(date: Date, label: String)] { ticks(shown, asFor: shown).map { ($0, tickName($0)) } }
    /// The same where the curve is still on its way to a stretch: that stretch says how close they stand.
    static func ticks(_ shown: ClosedRange<Date>, asFor stretch: ClosedRange<Date>) -> [Date] {
        let months = stretch.upperBound.timeIntervalSince(stretch.lowerBound) / 2_629_800
        let step = months > 72 ? 12 : months > 30 ? 6 : months > 13 ? 3 : 1
        let days = months > 4.5 ? [1] : months > 2.2 ? [1, 15] : [1, 8, 15, 22]
        var result: [Date] = [], at = month(shown.lowerBound)
        while (calendar.component(.month, from: at) - 1) % step != 0 { at = adding(1, to: at) }
        while at <= shown.upperBound {
            result += days.map { calendar.date(byAdding: .day, value: $0 - 1, to: at) ?? at }.filter(shown.contains)
            at = adding(step, to: at)
        }
        return result
    }
    static func tickName(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date), number = parts.month ?? 1, day = parts.day ?? 1
        return day > 1 ? L("\(number)月\(day)日") : number == 1 ? L("\(parts.year ?? 0)年") : L("\(number)月")
    }

    /// The numbers beside the curve: round steps from 0 up to its top, five or fewer; those the next milestone's own number
    /// would touch are left out.
    static func heights(to top: Double, goal: Int? = nil, plot: CGFloat = 0) -> [Int] {
        var unit = 1
        while true {
            for step in unit == 1 ? [1, 2, 5] : [unit, unit * 2, unit * 5 / 2, unit * 5] where top / Double(step) < 5 {
                return stride(from: 0, through: Int(top), by: step).filter { value in goal.map { abs(CGFloat(value - $0)) / CGFloat(top) * plot >= 13 } ?? true }
            }
            unit *= 10
        }
    }

    // MARK: Kept per library and member

    static func key(library: UUID?, person: UUID?) -> String { "statistics.growthRange.\(library?.uuidString ?? "").\(person?.uuidString ?? "")" }
    /// "2024-01/-": the month each end stands on, "-" for the first record or today.
    static func encoded(_ range: GrowthRange) -> String {
        func text(_ date: Date?) -> String { date.map { String(format: "%04d-%02d", calendar.component(.year, from: $0), calendar.component(.month, from: $0)) } ?? "-" }
        return text(range.start) + "/" + text(range.end)
    }
    static func decoded(_ text: String?) -> GrowthRange? {
        guard let parts = text?.split(separator: "/"), parts.count == 2 else { return nil }
        func date(_ part: Substring) -> Date? {
            let numbers = part.split(separator: "-").compactMap { Int($0) }
            return numbers.count == 2 && (1...12).contains(numbers[1]) ? calendar.date(from: DateComponents(year: numbers[0], month: numbers[1], day: 1)) : nil
        }
        let start = date(parts[0]), end = date(parts[1])
        guard (start != nil) == (parts[0] != "-"), (end != nil) == (parts[1] != "-") else { return nil }
        if let start, let end, start >= end { return nil }
        return GrowthRange(start: start, end: end)
    }
}

/// What is held on the line under the curve: either end of the stretch, or the stretch itself.
enum GrowthGrip { case start, end, both }

/// What the curve is to show: a stretch of time, how high it reaches, and whether it runs up to today, where the next
/// milestone is drawn.
struct GrowthAim: Equatable {
    /// Whose list it is and how large; another one is not travelled to, it is simply there.
    let key: String
    let shown: ClosedRange<Date>
    let top: Double
    let reachesToday: Bool
    let heights: [Int]
    /// The latest milestone within the stretch, which is named.
    var name: Int? = nil
}

/// Something on its way to where it should be, a part of it with every frame of the screen.
protocol MovingFrame {
    associatedtype Aim
    init(at aim: Aim)
    /// Moves on by some seconds. False once it has arrived, and then it is exactly there.
    mutating func move(to aim: Aim, over seconds: Double) -> Bool
}

/// What the curve shows at this moment on its way to its aim. A stretch dragged by hand used to change month by month,
/// each with an animation of its own chasing the last, and the whole chart swayed. Now it closes a part of the distance
/// that is left with every frame: always moving, never ahead of the hand, and at rest a moment after it.
struct GrowthFrame: MovingFrame, Equatable {
    /// How long until about two thirds of the way is made: the stretch, chosen by the user by hand; its height, a little
    /// behind so that the two do not pull at once; the dates and numbers coming and going.
    static let follow = 0.045, rise = 0.1, fade = 0.09
    private(set) var shown: ClosedRange<Date>
    private(set) var top: Double
    /// How strongly the next milestone's line is drawn, 0 to 1.
    private(set) var goal: Double
    /// How strongly each date at the foot, and each number at the side, is drawn.
    private(set) var dates: [Date: Double]
    private(set) var heights: [Int: Double]
    private(set) var names: [Int: Double]

    init(at aim: GrowthAim) {
        shown = aim.shown; top = aim.top; goal = aim.reachesToday ? 1 : 0
        dates = Dictionary(uniqueKeysWithValues: GrowthTimeline.ticks(aim.shown, asFor: aim.shown).map { ($0, 1) })
        heights = Dictionary(uniqueKeysWithValues: aim.heights.map { ($0, 1) })
        names = aim.name.map { [$0: 1] } ?? [:]
    }

    mutating func move(to aim: GrowthAim, over seconds: Double) -> Bool {
        func part(_ time: Double) -> Double { 1 - exp(-max(0, seconds) / time) }
        func nearer(_ from: Date, _ to: Date) -> Date { from.addingTimeInterval(to.timeIntervalSince(from) * part(Self.follow)) }
        shown = nearer(shown.lowerBound, aim.shown.lowerBound)...nearer(shown.upperBound, aim.shown.upperBound)
        top += (aim.top - top) * part(Self.rise)
        // Only what will still be there on arrival comes in; what is on its way out of sight goes with the rest.
        let from = max(shown.lowerBound, aim.shown.lowerBound), to = min(shown.upperBound, aim.shown.upperBound)
        let step = part(Self.fade)
        let settled = [Self.fade(&dates, to: from <= to ? GrowthTimeline.ticks(from...to, asFor: aim.shown) : [], by: step),
                       Self.fade(&heights, to: aim.heights, by: step), Self.fade(&names, to: aim.name.map { [$0] } ?? [], by: step)]
        goal += ((aim.reachesToday ? 1 : 0) - goal) * step
        let length = aim.shown.upperBound.timeIntervalSince(aim.shown.lowerBound)
        let left = max(abs(shown.lowerBound.timeIntervalSince(aim.shown.lowerBound)), abs(shown.upperBound.timeIntervalSince(aim.shown.upperBound)))
        // A quarter of a point on the widest chart.
        guard left <= length / 6000, abs(top - aim.top) <= aim.top / 1500, abs(goal - (aim.reachesToday ? 1 : 0)) < 0.02, !settled.contains(false) else { return true }
        self = GrowthFrame(at: aim)
        return false
    }
    /// Each towards 1 if it is wanted and 0 if not; gone at the end of that. True when nothing is between the two.
    private static func fade<Key: Hashable>(_ all: inout [Key: Double], to wanted: [Key], by part: Double) -> Bool {
        let wanted = Set(wanted)
        for key in wanted where all[key] == nil { all[key] = 0 }
        for (key, value) in all {
            let next = value + ((wanted.contains(key) ? 1 : 0) - value) * part
            all[key] = next > 0.98 ? 1 : next < 0.02 && !wanted.contains(key) ? nil : next
        }
        return all.allSatisfy { wanted.contains($0.key) && $0.value == 1 }
    }
}

/// How tall the strokes under the curve stand: those by the pointer rise and the ones it left sink back.
struct StrokeFrame: MovingFrame, Equatable {
    struct Aim: Equatable {
        var heights: [Date: CGFloat]
        /// The end in the hand: tall wherever it is, or on a quick drag it would never have time to rise.
        var held: Date? = nil
    }
    /// At rest, and right beside the one pointed at.
    static let rest: CGFloat = 6, beside: CGFloat = 13
    private(set) var heights: [Date: CGFloat]
    private var held: Date?
    init(at aim: Aim) { heights = aim.heights; held = aim.held }
    mutating func move(to aim: Aim, over seconds: Double) -> Bool {
        let part = CGFloat(1 - exp(-max(0, seconds) / 0.05))
        var moving = false
        // Where a quick hand has been is a wave that sinks, not a row of single tall strokes.
        if let held, let next = aim.held, next != held, let height = heights[held] { heights[held] = min(height, Self.beside) }
        held = aim.held
        heights = aim.heights.reduce(into: [:]) { result, stroke in
            let from = stroke.key == aim.held ? stroke.value : heights[stroke.key] ?? Self.rest, next = from + (stroke.value - from) * part
            if abs(next - stroke.value) < 0.15 { result[stroke.key] = stroke.value } else { result[stroke.key] = next; moving = true }
        }
        return moving
    }
}

/// Moves something frame by frame while it is on its way, and does nothing once it has arrived. Only the view that draws
/// it watches this, so the rest of the page is not drawn again.
@MainActor final class FrameMotion<Frame: MovingFrame>: ObservableObject {
    @Published private(set) var frame: Frame?
    private var aim: Frame.Aim?
    private let beat = ScreenBeat()

    /// `still`: at once, for those who asked for less motion, or where there is nothing to travel from.
    func go(to next: Frame.Aim, still: Bool) {
        aim = next
        guard !still, frame != nil else { return arrive() }
        let started = beat.start { [weak self] seconds in
            guard let self, let aim = self.aim, var frame = self.frame else { return false }
            let moving = frame.move(to: aim, over: seconds)
            self.frame = frame
            return moving
        }
        if !started { arrive() }
    }
    private func arrive() { beat.stop(); if let aim { frame = Frame(at: aim) } }
    func stop() { beat.stop() }
}
/// Calls with every frame of the screen, and how long the last one was, until told that is enough.
@MainActor private final class ScreenBeat: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var act: ((Double) -> Bool)?
    /// False without a screen.
    func start(_ act: @escaping (Double) -> Bool) -> Bool {
        self.act = act
        if link != nil { return true }
        guard let link = NSScreen.main?.displayLink(target: self, selector: #selector(tick)) else { return false }
        last = 0; self.link = link
        link.add(to: .main, forMode: .common)
        return true
    }
    func stop() { link?.invalidate(); link = nil; act = nil }
    @objc private func tick(_ link: CADisplayLink) {
        // After a pause it goes on from where it was rather than leaping over the time it missed.
        let seconds = last == 0 ? link.duration : min(0.05, link.targetTimestamp - last)
        last = link.targetTimestamp
        if act?(seconds) != true { stop() }
    }
}

/// The life list climbing species by species, over the stretch chosen on the line below it. Milestones are small dots,
/// the latest one shown named; the next is a faint dashed line while the curve runs up to today. The pointer shows the
/// count on any day, or a milestone's species.
struct GrowthCurve: View {
    struct Mark: Equatable { let count: Int; let date: Date; let name: String }
    /// A milestone on the curve: `at` is how many species there were at the end of its day. A first outing passes several
    /// milestones at once; drawn at their own numbers they hung below the curve, so the last of a day stands for them all.
    struct Dot: Equatable { let mark: Mark; let at: Int }
    nonisolated static func dots(_ marks: [Mark], on days: [(date: Date, count: Int)]) -> [Dot] {
        let counts = Dictionary(days.map { ($0.date, $0.count) }, uniquingKeysWith: { _, b in b })
        return marks.enumerated().compactMap { index, mark in
            marks.dropFirst(index + 1).contains { $0.date == mark.date } ? nil : counts[mark.date].map { Dot(mark: mark, at: $0) }
        }
    }
    /// First-seen days, one per species, in order.
    let dates: [Date]
    let marks: [Mark]
    let next: Int
    /// The height for the curve and the line under it together.
    let height: CGFloat
    let storageKey: String
    static let trackHeight: CGFloat = 30
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var range: GrowthRange?
    /// Where the hand is while it holds the line under the curve, between two months.
    @State private var hand: ClosedRange<Date>?
    /// Kept here but read only by the chart.
    @State private var motion = FrameMotion<GrowthFrame>()
    @State private var width: CGFloat = 0
    private func initial() -> GrowthRange { GrowthTimeline.decoded(UserDefaults.standard.string(forKey: storageKey)) ?? GrowthTimeline.suggested(for: dates) }

    var body: some View {
        let timeline = GrowthTimeline(dates: dates)
        let chosen = timeline.isChoosable ? range ?? initial() : GrowthRange(), shown = timeline.dates(chosen)
        let (new, total) = timeline.counts(dates, in: chosen)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("物种增长")).font(AtlasStyle.Scale.section)
                if !dates.isEmpty {
                    Text(L("\(timeline.startName(chosen)) – \(timeline.endName(chosen)) · 新增 \(new) 种"))
                        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                }
            }
            if dates.isEmpty {
                Text(L("尚无足够的首见日期。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).frame(height: height)
            } else {
                let track = timeline.isChoosable
                let tall = track ? height - Self.trackHeight - 12 : height
                // One point a day.
                let days = dates.enumerated().reduce(into: [GrowthDay]()) { days, next in
                    if days.last?.date == next.element { days[days.count - 1].count = next.offset + 1 } else { days.append(GrowthDay(date: next.element, count: next.offset + 1)) }
                }
                let dots = Self.dots(marks, on: days.map { ($0.date, $0.count) })
                let aim = aim(hand ?? shown, dots: dots, total: total, reachesToday: chosen.end == nil, height: tall)
                GrowthPlot(motion: motion, aim: aim, days: days, dots: dots, next: next, last: timeline.today, total: total)
                    .frame(height: tall)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .onChange(of: aim, initial: true) { old, aim in motion.go(to: aim, still: reduceMotion || old.key != aim.key) }
                    .onDisappear { motion.stop() }
                if track {
                    GrowthRangeLine(timeline: timeline, dates: dates, range: Binding(get: { chosen }, set: { range = $0 }), hand: $hand) {
                        UserDefaults.standard.set(GrowthTimeline.encoded(range ?? chosen), forKey: storageKey)
                    }
                    // Exactly as far as the curve.
                    .frame(width: max(0, GrowthScale.plotWidth(width, count: max(next, dates.count)) - GrowthScale.edge * 2) + GrowthRangeLine.inset * 2, height: Self.trackHeight)
                    .offset(x: GrowthScale.edge - GrowthRangeLine.inset)
                }
            }
        }
        // Another member, or another library: the stretch kept for them.
        .onChange(of: storageKey) { _, _ in range = nil; hand = nil }
    }

    private func aim(_ shown: ClosedRange<Date>, dots: [Dot], total: Int, reachesToday: Bool, height: CGFloat) -> GrowthAim {
        let top = reachesToday ? max(4, Double(max(next, dates.count)) * 1.1) : max(4, Double(total) * 1.15)
        return GrowthAim(key: "\(storageKey) \(dates.count) \(height)", shown: shown, top: top, reachesToday: reachesToday,
                         heights: GrowthTimeline.heights(to: top, goal: reachesToday ? next : nil, plot: height - GrowthScale.foot),
                         name: dots.last { shown.contains($0.mark.date) }?.mark.count)
    }
}

struct GrowthDay: Equatable { let date: Date; var count: Int }

/// Where a day and a count lie in the curve's space: the plot, the dates under it and the numbers to its right.
struct GrowthScale {
    /// The plot's room at either side for a dot on its edge; the dates' height; the numbers' distance from the plot.
    static let edge: CGFloat = 5, foot: CGFloat = 17, gap: CGFloat = 4
    /// The dates' size and the numbers'.
    static let dateSize: CGFloat = 10.5, numberSize: CGFloat = 11
    static func textWidth(_ text: String, _ font: NSFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
    /// The numbers' column is always as wide as the greatest of them, so the plot, and the line under it, keep their length
    /// while a hand is on it.
    static func plotWidth(_ width: CGFloat, count: Int) -> CGFloat { max(1, width - gap - textWidth("\(count)", .systemFont(ofSize: numberSize, weight: .semibold)).rounded(.up)) }

    let plot: CGRect
    let shown: ClosedRange<Date>
    let top: Double
    init(size: CGSize, count: Int, frame: GrowthFrame) {
        plot = CGRect(x: 0, y: 0, width: Self.plotWidth(size.width, count: count), height: max(1, size.height - Self.foot))
        shown = frame.shown; top = frame.top
    }
    private var length: TimeInterval { max(1, shown.upperBound.timeIntervalSince(shown.lowerBound)) }
    func x(_ date: Date) -> CGFloat { Self.edge + (plot.width - Self.edge * 2) * CGFloat(date.timeIntervalSince(shown.lowerBound) / length) }
    func y(_ count: Double) -> CGFloat { plot.height * CGFloat(1 - count / top) }
    func date(atX x: CGFloat) -> Date { shown.lowerBound.addingTimeInterval(length * Double((x - Self.edge) / max(1, plot.width - Self.edge * 2))) }
}

/// The curve itself, as its motion has it at this moment. Drawn here, not by Charts: that built its views for some hundred
/// days anew with every frame, 25 ms each and far more under a hand, where a frame has eight.
private struct GrowthPlot: View {
    @ObservedObject var motion: FrameMotion<GrowthFrame>
    let aim: GrowthAim
    let days: [GrowthDay]
    let dots: [GrowthCurve.Dot]
    let next: Int
    /// Today: the curve runs on to it from the last new species.
    let last: Date
    let total: Int
    /// The dates under the plot may stand out a little to its left.
    private static let margin: CGFloat = 16

    var body: some View {
        let frame = motion.frame ?? GrowthFrame(at: aim), count = max(next, days.last?.count ?? 0)
        GeometryReader { geometry in
            let scale = GrowthScale(size: geometry.size, count: count, frame: frame)
            Canvas { context, _ in
                context.translateBy(x: Self.margin, y: 0)
                draw(&context, frame, scale)
            }
            .padding(.horizontal, -Self.margin)
            GrowthPointer(scale: scale, days: days, dots: dots)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("物种增长，累计 \(total) 种") + (aim.reachesToday ? L("，下一个里程碑 \(next) 种") : ""))
    }

    private func draw(_ context: inout GraphicsContext, _ frame: GrowthFrame, _ scale: GrowthScale) {
        let plot = scale.plot, blue = AtlasStyle.Palette.blue
        func text(_ text: String, _ color: Color, size: CGFloat = GrowthScale.numberSize, weight: Font.Weight = .regular) -> GraphicsContext.ResolvedText {
            context.resolve(Text(verbatim: text).font(.system(size: size, weight: weight)).foregroundStyle(color))
        }
        func line(_ from: CGPoint, _ to: CGPoint) -> Path { Path { $0.move(to: from); $0.addLine(to: to) } }

        // The grid, and what is written beside it.
        for (count, strength) in frame.heights {
            let y = scale.y(Double(count))
            guard y > -1 else { continue }
            context.stroke(line(CGPoint(x: 0, y: y), CGPoint(x: plot.width, y: y)), with: .color(AtlasStyle.Palette.grid.opacity(0.4 * strength)), lineWidth: 0.5)
            context.draw(text("\(count)", AtlasStyle.Palette.soft.opacity(strength)), at: CGPoint(x: plot.width + GrowthScale.gap, y: y), anchor: .leading)
        }
        for (date, strength) in frame.dates {
            let x = scale.x(date)
            if (0...plot.width).contains(x) {
                context.stroke(line(CGPoint(x: x, y: 0), CGPoint(x: x, y: plot.height)), with: .color(AtlasStyle.Palette.grid.opacity(0.4 * strength)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
            }
            // Gone at either side as it slides out; on the right already where it would reach under the numbers, and there
            // within so few points that one at the very end, as every January is, is not left standing half faded.
            let name = GrowthTimeline.tickName(date), right = x + GrowthScale.textWidth(name, .systemFont(ofSize: GrowthScale.dateSize)) / 2 - plot.width
            let seen = strength * Double(min(1, max(0, 1 - max(right / 3, -x / 10))))
            if seen > 0 { context.draw(text(name, AtlasStyle.Palette.soft.opacity(seen), size: GrowthScale.dateSize), at: CGPoint(x: x, y: plot.height + 10.5)) }
        }
        if frame.goal > 0 {
            // The next milestone, said once: its number beside its line.
            let y = scale.y(Double(next))
            if y > -1 {
                context.stroke(line(CGPoint(x: 0, y: y), CGPoint(x: plot.width, y: y)), with: .color(AtlasStyle.Palette.grid.opacity(0.7 * frame.goal)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                context.draw(text("\(next)", AtlasStyle.Palette.ink.opacity(frame.goal), weight: .semibold), at: CGPoint(x: plot.width + GrowthScale.gap, y: y), anchor: .leading)
            }
        }

        // The curve: the days outside the stretch too, so it enters and leaves at its true height.
        var inside = context
        inside.clip(to: Path(plot))
        let from = days.lastIndex { scale.x($0.date) < -2 } ?? 0, to = days.firstIndex { scale.x($0.date) > plot.width + 2 } ?? days.count - 1
        var curve = Path(), height = scale.y(Double(days[from].count))
        curve.move(to: CGPoint(x: scale.x(days[from].date), y: height))
        for day in days[from...max(from, to)].dropFirst() {
            let x = scale.x(day.date)
            curve.addLine(to: CGPoint(x: x, y: height)); height = scale.y(Double(day.count)); curve.addLine(to: CGPoint(x: x, y: height))
        }
        if to == days.count - 1 { curve.addLine(to: CGPoint(x: max(scale.x(last), scale.x(days[to].date)), y: height)) }
        var area = curve
        area.addLine(to: CGPoint(x: area.currentPoint?.x ?? 0, y: plot.height)); area.addLine(to: CGPoint(x: scale.x(days[from].date), y: plot.height)); area.closeSubpath()
        // Faded over what is shown, not over the whole life list, or an early stretch is hardly tinted.
        inside.fill(area, with: .linearGradient(Gradient(colors: [blue.opacity(0.24), blue.opacity(0.02)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: plot.height)))
        inside.stroke(curve, with: .color(blue), lineWidth: 2)
        for dot in dots {
            let at = CGPoint(x: scale.x(dot.mark.date), y: scale.y(Double(dot.at)))
            guard at.x > -5, at.x < plot.width + 5 else { continue }
            inside.fill(Path(ellipseIn: CGRect(x: at.x - 4, y: at.y - 4, width: 8, height: 8)), with: .color(AtlasStyle.Palette.card))
            inside.stroke(Path(ellipseIn: CGRect(x: at.x - 3, y: at.y - 3, width: 6, height: 6)), with: .color(blue), lineWidth: 2)
        }
        for dot in dots {
            if let strength = frame.names[dot.mark.count] { name(dot, strength, context, scale) }
        }
    }

    /// The latest milestone's name beside its dot, never across the curve, another dot or the next milestone's line.
    private func name(_ dot: GrowthCurve.Dot, _ strength: Double, _ context: GraphicsContext, _ scale: GrowthScale) {
        let at = CGPoint(x: scale.x(dot.mark.date), y: scale.y(Double(dot.at)))
        guard (0...scale.plot.width).contains(at.x) else { return }
        let text = context.resolve(Text(L("第 \(dot.mark.count) 种 · \(dot.mark.name)")).font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft))
        var size = text.measure(in: CGSize(width: 1000, height: 100)); size.width += 8
        let place = GrowthNamePlace.place(dot: at, size: size, width: scale.plot.width, line: aim.reachesToday ? scale.y(Double(next)) : nil) { y in
            days.first { scale.y(Double($0.count)) < y }.map { scale.x($0.date) }
        }
        var layer = context
        layer.opacity = strength
        // Above the curve there is only the card, and lines of the grid that would run through the words.
        if place.y < at.y + 5 {
            layer.fill(Path(CGRect(x: place.x - size.width / 2, y: place.y - size.height / 2, width: size.width, height: size.height)), with: .color(AtlasStyle.Palette.card))
        }
        layer.draw(text, at: place)
    }
}

enum GrowthNamePlace {
    /// Above the dot to its left, where the curve is always lower. Where that would lie on the next milestone's line: level
    /// with the dot, as far left as the curve needs; too far for the two to belong together, under the curve to the right;
    /// without the room there either, above that line. `reached`: where the curve first stands above a height.
    static func place(dot: CGPoint, size: CGSize, width: CGFloat, line: CGFloat?, reached: (CGFloat) -> CGFloat?) -> CGPoint {
        let half = size.width / 2
        func left(of end: CGFloat, y: CGFloat) -> CGPoint { CGPoint(x: end - size.width >= 0 ? end - half : min(width - half, dot.x + 8 + half), y: y) }
        guard let line, abs(dot.y - 15 - line) < 13 else { return left(of: dot.x - 4, y: dot.y - 15) }
        let end = min(dot.x - 8, (reached(dot.y + size.height / 2 + 5) ?? dot.x) - 6)
        if dot.x - end <= 70, end - size.width >= 0 { return CGPoint(x: end - half, y: dot.y) }
        if dot.x + 4 + size.width <= width { return CGPoint(x: dot.x + 4 + half, y: dot.y + 15) }
        return left(of: dot.x - 4, y: line - 10)
    }
}

/// What the curve shows under the pointer. It keeps the pointer's place itself, so moving the pointer draws this layer
/// again and never the curve.
private struct GrowthPointer: View {
    let scale: GrowthScale
    let days: [GrowthDay]
    let dots: [GrowthCurve.Dot]
    @State private var pointer: CGPoint?
    private static let day: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()

    var body: some View {
        // Not a stack: the card's own alignment would push the line and the dot beside it out of place.
        GeometryReader { _ in
            if let pointer { card(at: pointer).allowsHitTesting(false) }
        }
        .contentShape(.rect)
        .onContinuousHover { phase in if case .active(let location) = phase { pointer = location } else { pointer = nil } }
    }
    private func place(_ date: Date, _ count: Int) -> CGPoint { CGPoint(x: scale.x(date), y: scale.y(Double(count))) }
    @ViewBuilder private func card(at pointer: CGPoint) -> some View {
        let shown = days.indices.filter { scale.shown.contains(days[$0].date) }, date = scale.date(atX: pointer.x)
        if let hit = dots.first(where: { dot in
            let at = place(dot.mark.date, dot.at)
            return scale.shown.contains(dot.mark.date) && hypot(at.x - pointer.x, at.y - pointer.y) <= 9
        }) {
            // A milestone under the pointer: its dot grows and names the species.
            let at = place(hit.mark.date, hit.at)
            Circle().fill(AtlasStyle.Palette.card).frame(width: 12, height: 12).overlay { Circle().strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2) }
                .position(at)
            StatisticsTooltip(title: L("第 \(hit.mark.count) 种 · \(hit.mark.name)"), lines: [OutingText.full(Self.day.string(from: hit.mark.date))])
                .placed(near: at, in: scale.plot)
        } else if let index = shown.min(by: { abs(days[$0].date.timeIntervalSince(date)) < abs(days[$1].date.timeIntervalSince(date)) }) {
            // Otherwise the nearest first-seen day: a line, the point on the curve, the count then.
            let day = days[index], added = day.count - (index > 0 ? days[index - 1].count : 0), at = place(day.date, day.count)
            Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.25)).frame(width: 1, height: scale.plot.height).position(x: at.x, y: scale.plot.midY)
            Circle().fill(AtlasStyle.Palette.blue).frame(width: 9, height: 9).overlay { Circle().strokeBorder(AtlasStyle.Palette.card, lineWidth: 2) }
                .position(at)
            StatisticsTooltip(title: L("累计 \(day.count) 种"), lines: [L("\(OutingText.full(Self.day.string(from: day.date))) · 当天新增 \(added) 种")])
                .placed(near: at, in: scale.plot)
        }
    }
}

/// The whole life list's time as a row of small strokes, one a month, with a taller and thicker one at each end of the
/// stretch shown. It answers the pointer as the photo page's index does: the stroke pointed at grows, three on each side
/// step down to the rest, and a card says what is there. The ends move from month to month and hold on at each January (a
/// trackpad that can, ticks there); between them the whole stretch is moved; a double click shows everything. Grey while
/// everything shows, and without years, which the curve's own foot names then; blue and with its years once a stretch is
/// chosen or an end is held.
struct GrowthRangeLine: View {
    let timeline: GrowthTimeline
    /// First-seen days, one per species, in order.
    let dates: [Date]
    @Binding var range: GrowthRange
    /// The stretch between two months that is under the hand, for the curve; nothing once let go of.
    @Binding var hand: ClosedRange<Date>?
    /// Let go of: the stretch can be kept.
    let settled: () -> Void
    @State private var width: CGFloat = 0
    @State private var pointer: CGFloat?
    /// What is held, and the range and place it was taken up at.
    @State private var held: (grip: GrowthGrip, range: GrowthRange, at: CGFloat)?
    /// Kept here but read only by the strokes.
    @State private var motion = FrameMotion<StrokeFrame>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let inset: CGFloat = 9
    /// The strokes' foot, and their heights beside `StrokeFrame.rest`: at the two ends, pointed at, and the three beside that.
    private static let foot: CGFloat = 14, end: CGFloat = 14, pointed: CGFloat = 20, steps: [CGFloat] = [StrokeFrame.beside, 10.5, 8.5]
    private var isWhole: Bool { range == GrowthRange() && held == nil }

    private var length: CGFloat { max(1, width - Self.inset * 2) }
    private func x(_ date: Date) -> CGFloat { Self.inset + length * timeline.fraction(date) }

    var body: some View {
        let shown = timeline.dates(range), spot = spot
        ZStack(alignment: .topLeading) {
            strokes(shown, spot: spot?.date)
            years.opacity(isWhole ? 0 : 1)
            handle(.start, at: x(shown.lowerBound))
            handle(.end, at: x(shown.upperBound))
            if let spot {
                StatisticsTooltip(title: spot.title, lines: [spot.detail])
                    // Clear of the curve's dates, which it would cut in half.
                    .placed(above: CGPoint(x: x(spot.date), y: Self.foot - Self.pointed - 12), in: CGRect(x: 0, y: 0, width: width, height: 0))
                    .allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The card only fades in and out; from month to month it is under the pointer at once, as on the photo page's index.
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: spot != nil)
        .contentShape(.rect)
        .onContinuousHover { phase in if case .active(let place) = phase { pointer = place.x } else { pointer = nil } }
        .gesture(drag)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel(L("显示的时间范围")).accessibilityIdentifier("statistics.growthRange")
    }

    private func strokes(_ shown: ClosedRange<Date>, spot: Date?) -> some View {
        let ends = [shown.lowerBound, shown.upperBound], months = timeline.months(width: length)
        let gap = months.count > 1 ? max(1, x(months[1]) - x(months[0])) : 8
        // The two ends and the place pointed at always have a stroke of their own, where only every third or twelfth month has.
        let own = ends + (spot.map { [$0] } ?? []) + [timeline.first, timeline.today]
        let all = Set(months.filter { month in own.allSatisfy { month == $0 || abs(x(month) - x($0)) >= gap * 0.6 } } + own)
        let heights = all.reduce(into: [Date: CGFloat]()) { result, date in
            let away = spot.map { Int((abs(x(date) - x($0)) / gap).rounded()) } ?? .max
            let height = date == spot ? Self.pointed : (1...Self.steps.count).contains(away) ? Self.steps[away - 1] : StrokeFrame.rest
            result[date] = max(height, ends.contains(date) ? Self.end : 0)
        }
        let aim = StrokeFrame.Aim(heights: heights, held: held == nil ? nil : spot)
        return GrowthStrokes(motion: motion, aim: aim, foot: Self.foot, x: x) { date in
            if ends.contains(date) { return isWhole ? .end : .chosenEnd }
            return date == spot ? .pointed : isWhole || !shown.contains(date) ? .rest : .chosen
        }
        .onChange(of: aim, initial: true) { _, aim in motion.go(to: aim, still: reduceMotion) }
        .onDisappear { motion.stop() }
    }

    /// The stroke pointed at, and what its card says: at an end, or outside the stretch, where the stretch would begin or
    /// end and what is new in it; within it, what was new that month. Nothing while the whole stretch is being moved.
    private var spot: (date: Date, title: String, detail: String)? {
        if let held { return held.grip == .both ? nil : spot(range, end: held.grip == .end) }
        guard let pointer, width > 0 else { return nil }
        let fraction = (pointer - Self.inset) / length, grip = grip(at: pointer)
        guard grip == .both else { return spot(moved(range, grip, to: fraction), end: grip == .end) }
        let month = timeline.snapped(fraction, width: length, holding: false)
        let after = GrowthTimeline.calendar.dateInterval(of: .month, for: month)?.end ?? month
        return (month, GrowthTimeline.monthName(month), L("当月新增 \(dates.filter { $0 >= month && $0 < after }.count) 种"))
    }
    private func spot(_ range: GrowthRange, end: Bool) -> (date: Date, title: String, detail: String) {
        let shown = timeline.dates(range)
        return (end ? shown.upperBound : shown.lowerBound,
                end ? range.end == nil ? L("至今") : L("至 \(timeline.endName(range))") : L("自 \(timeline.startName(range)) 起"),
                L("新增 \(timeline.counts(dates, in: range).new) 种"))
    }
    private func moved(_ range: GrowthRange, _ grip: GrowthGrip, to fraction: CGFloat) -> GrowthRange {
        let place = timeline.snapped(fraction, width: length)
        return grip == .end ? timeline.moving(range, endTo: place) : timeline.moving(range, startTo: place)
    }

    /// The years, each under its January.
    private var years: some View {
        Canvas { context, size in
            let c = GrowthTimeline.calendar
            var named = -CGFloat.infinity, year = c.component(.year, from: timeline.first)
            while let january = c.date(from: DateComponents(year: year, month: 1, day: 1)), january <= timeline.today {
                let x = x(january)
                if january >= timeline.first, x - named > 44, x > 14, x < size.width - 14 {
                    named = x
                    context.draw(Text(verbatim: "\(year)").font(AtlasStyle.Scale.label.weight(.regular)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft), at: CGPoint(x: x, y: 25))
                }
                year += 1
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Where an end can be taken up. Its stroke is drawn with the others.
    private func handle(_ grip: GrowthGrip, at x: CGFloat) -> some View {
        let end = grip == .end
        return Color.clear.frame(width: 24, height: 24).contentShape(.rect).pointerStyle(.columnResize)
            .position(x: x, y: Self.foot - 5)
            .accessibilityElement().accessibilityLabel(end ? L("终点") : L("起点"))
            .accessibilityValue(end ? timeline.endName(range) : timeline.startName(range))
            .accessibilityAdjustableAction { direction in
                range = timeline.stepping(range, end: end, by: direction == .increment ? 1 : -1); settled()
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if held == nil { held = (grip(at: value.startLocation.x), range, value.startLocation.x) }
                guard let held else { return }
                let place = (value.location.x - Self.inset) / length, shift = (value.location.x - held.at) / length
                // A press alone does not move the stretch.
                if held.grip == .both, hand == nil, abs(value.translation.width) < 3 { return }
                hand = timeline.following(held.range, held.grip, by: shift, to: place)
                let next = held.grip == .both
                    ? timeline.sliding(held.range, startTo: timeline.snapped(timeline.fraction(timeline.dates(held.range).lowerBound) + shift, width: length))
                    : moved(held.range, held.grip, to: place)
                guard next != range else { return }
                if GrowthTimeline.startsYear(next.start) && next.start != range.start || GrowthTimeline.startsYear(next.end) && next.end != range.end {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                range = next
            }
            .onEnded { value in
                if (NSApp.currentEvent?.clickCount ?? 1) >= 2, abs(value.translation.width) < 3 { range = GrowthRange() }
                held = nil; hand = nil; settled()
                pointer = (0...GrowthCurve.trackHeight).contains(value.location.y) && (0...width).contains(value.location.x) ? value.location.x : nil
            }
    }
    /// The handle near the press; between them, the stretch itself; outside, the nearer handle, which comes to the press.
    private func grip(at place: CGFloat) -> GrowthGrip {
        let shown = timeline.dates(range), a = x(shown.lowerBound), b = x(shown.upperBound)
        if min(abs(place - a), abs(place - b)) <= 12 || place < a || place > b { return abs(place - a) < abs(place - b) ? .start : .end }
        return .both
    }
}

/// The strokes of the line under the curve, drawn in one go.
private struct GrowthStrokes: View {
    enum Look: CaseIterable {
        case rest, chosen, pointed, end, chosenEnd
        var width: CGFloat { self == .end || self == .chosenEnd ? 4 : 2 }
        @MainActor var color: Color {
            switch self {
            case .rest: AtlasStyle.Palette.ink.opacity(0.28)
            case .chosen: AtlasStyle.Palette.blue.opacity(0.75)
            case .pointed: AtlasStyle.Palette.ink
            case .end: AtlasStyle.Palette.faint
            case .chosenEnd: AtlasStyle.Palette.blue
            }
        }
    }
    @ObservedObject var motion: FrameMotion<StrokeFrame>
    let aim: StrokeFrame.Aim
    let foot: CGFloat
    let x: (Date) -> CGFloat
    let look: (Date) -> Look
    /// Room above for the tallest, which stands higher than the line's own space.
    private static let above: CGFloat = 12
    var body: some View {
        let now = motion.frame?.heights ?? aim.heights
        Canvas { context, _ in
            var paths: [Look: Path] = [:]
            for (date, full) in aim.heights {
                let look = look(date), height = date == aim.held ? full : now[date] ?? StrokeFrame.rest
                // On half points, or neighbours would look sharper and softer by turns.
                let left = ((x(date) - look.width / 2) * 2).rounded() / 2
                paths[look, default: Path()].addRoundedRect(in: CGRect(x: left, y: Self.above + foot - height, width: look.width, height: height),
                                                            cornerSize: CGSize(width: look.width / 2, height: look.width / 2))
            }
            for look in Look.allCases { if let path = paths[look] { context.fill(path, with: .color(look.color)) } }
        }
        .padding(.top, -Self.above)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
