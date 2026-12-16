import AppKit
import Charts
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

    /// Today by its day, not the moment, so the range stays equal to itself and the chart is not drawn again for nothing.
    init(dates: [Date], now: Date = Date()) {
        let day = Self.calendar.startOfDay(for: now)
        self.init(first: dates.first ?? day, today: max(day, dates.last ?? day))
    }
    init(first: Date, today: Date) { self.first = first; self.today = today }

    /// Records over less than a quarter leave nothing to choose.
    var isChoosable: Bool { today.timeIntervalSince(first) > 90 * 86_400 }
    func dates(_ range: GrowthRange) -> ClosedRange<Date> {
        let start = min(max(range.start ?? first, first), Self.adding(-1, to: today))
        let end = min(max(range.end ?? today, Self.adding(1, to: start)), today)
        return max(start, first)...max(end, max(start, first))
    }
    func fraction(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(first) / max(1, today.timeIntervalSince(first))) }
    func date(at fraction: CGFloat) -> Date { first.addingTimeInterval(today.timeIntervalSince(first) * Double(min(1, max(0, fraction)))) }

    /// The place nearest a point of a line `width` long: an end, else the first of a month. January holds on over about
    /// twice a month's length, but never so far that the months beside it cannot be reached.
    func snapped(_ fraction: CGFloat, width: CGFloat) -> Date {
        let at = date(at: fraction), points = width / CGFloat(max(1, today.timeIntervalSince(first)))
        func distance(_ date: Date) -> CGFloat { abs(CGFloat(date.timeIntervalSince(at))) * points }
        if distance(first) <= 4 { return first }
        if distance(today) <= 4 { return today }
        let before = Self.month(at), after = Self.adding(1, to: before)
        let length = CGFloat(after.timeIntervalSince(before)) * points
        let hold = min(14, length * 1.25, max(5, length * 0.9))
        let year = Self.calendar.dateInterval(of: .year, for: at)
        if let near = [year?.start, year?.end].compactMap({ $0 }).min(by: { distance($0) < distance($1) }), near > first, near < today, distance(near) <= hold { return near }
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

    static func monthName(_ date: Date) -> String { "\(calendar.component(.year, from: date))年\(calendar.component(.month, from: date))月" }
    func startName(_ range: GrowthRange) -> String { Self.monthName(dates(range).lowerBound) }
    /// The last month shown: an end on 1 January shows up to December.
    func endName(_ range: GrowthRange) -> String { Self.monthName(range.end == nil ? today : dates(range).upperBound.addingTimeInterval(-1)) }

    /// The curve's dates along its foot: years, half years, quarters, months or days, whichever fits the stretch.
    static func ticks(_ shown: ClosedRange<Date>) -> [(date: Date, label: String)] {
        let months = shown.upperBound.timeIntervalSince(shown.lowerBound) / 2_629_800
        let step = months > 72 ? 12 : months > 30 ? 6 : months > 13 ? 3 : 1
        let days = months > 4.5 ? [1] : months > 2.2 ? [1, 15] : [1, 8, 15, 22]
        var result: [(Date, String)] = [], at = month(shown.lowerBound)
        while at <= shown.upperBound {
            let number = calendar.component(.month, from: at)
            if (number - 1) % step == 0 {
                for day in days {
                    let date = calendar.date(byAdding: .day, value: day - 1, to: at) ?? at
                    guard shown.contains(date) else { continue }
                    result.append((date, day > 1 ? "\(number)月\(day)日" : number == 1 ? "\(calendar.component(.year, from: at))年" : "\(number)月"))
                }
            }
            at = adding(1, to: at)
        }
        return result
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

/// The life list climbing species by species, over the stretch chosen on the line below it. Milestones are small dots,
/// the latest one shown named; the next is a faint dashed line while the curve runs up to today. The pointer shows the
/// count on any day, or a milestone's species.
struct GrowthCurve: View {
    struct Mark: Equatable { let count: Int; let date: Date; let name: String }
    /// First-seen days, one per species, in order.
    let dates: [Date]
    let marks: [Mark]
    let next: Int
    /// The height for the curve and the line under it together.
    let height: CGFloat
    let storageKey: String
    static let trackHeight: CGFloat = 36
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var range: GrowthRange?
    /// How wide the plot is without its numbers on the right: the line under it runs exactly as far.
    @State private var plotWidth: CGFloat = 0
    /// The plot's room at either side for a dot on its edge.
    private static let edge: CGFloat = 5

    private func initial() -> GrowthRange { GrowthTimeline.decoded(UserDefaults.standard.string(forKey: storageKey)) ?? GrowthTimeline.suggested(for: dates) }

    var body: some View {
        let timeline = GrowthTimeline(dates: dates)
        let chosen = timeline.isChoosable ? range ?? initial() : GrowthRange(), shown = timeline.dates(chosen)
        let total = dates.filter { $0 <= shown.upperBound }.count
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("物种增长").font(AtlasStyle.Scale.section)
                if !dates.isEmpty {
                    Text("\(timeline.startName(chosen)) – \(timeline.endName(chosen)) · 新增 \(total - dates.filter { $0 < shown.lowerBound }.count) 种 · 累计 \(total) 种"
                         + (chosen.end == nil ? " · 下一个里程碑 \(next) 种" : ""))
                        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                }
            }
            if dates.isEmpty {
                Text("尚无足够的首见日期。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).frame(height: height)
            } else {
                let track = timeline.isChoosable
                chart(shown, today: timeline.today, total: total, reachesToday: chosen.end == nil).frame(height: track ? height - Self.trackHeight - 12 : height)
                if track {
                    GrowthRangeLine(timeline: timeline, range: Binding(get: { chosen }, set: { range = $0 })) {
                        UserDefaults.standard.set(GrowthTimeline.encoded(range ?? chosen), forKey: storageKey)
                    }
                    .frame(width: plotWidth > 0 ? plotWidth - Self.edge * 2 + GrowthRangeLine.inset * 2 : nil, height: Self.trackHeight)
                    .offset(x: Self.edge - GrowthRangeLine.inset)
                }
            }
        }
        // Another member, or another library: the stretch kept for them.
        .onChange(of: storageKey) { _, _ in range = nil }
    }

    private func chart(_ shown: ClosedRange<Date>, today last: Date, total: Int, reachesToday: Bool) -> some View {
        // One point a day, the days outside the stretch too: the curve enters and leaves at its true height, and sliding
        // moves one curve instead of swapping points.
        var days: [(date: Date, count: Int)] = []
        for (index, date) in dates.enumerated() {
            if days.last?.date == date { days[days.count - 1].count = index + 1 } else { days.append((date, index + 1)) }
        }
        let points = days.last!.date < last ? days + [(last, dates.count)] : days
        let marks = marks.filter { shown.contains($0.date) }, ticks = GrowthTimeline.ticks(shown)
        let top = reachesToday ? max(4, Double(max(next, dates.count)) * 1.1) : max(4, Double(total) * 1.15)
        return Chart {
            ForEach(points, id: \.date) { point in
                AreaMark(x: .value("日期", point.date), yStart: .value("起点", 0), yEnd: .value("种", point.count), series: .value("系列", "面积"))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(LinearGradient(colors: [AtlasStyle.Palette.blue.opacity(0.24), AtlasStyle.Palette.blue.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    // Faded over what is shown, not over the whole life list, or an early stretch is hardly tinted.
                    .alignsMarkStylesWithPlotArea()
            }
            ForEach(points, id: \.date) { point in
                LineMark(x: .value("日期", point.date), y: .value("种", point.count), series: .value("系列", "折线"))
                    .interpolationMethod(.stepEnd).foregroundStyle(AtlasStyle.Palette.blue).lineStyle(.init(lineWidth: 2))
            }
            if reachesToday {
                RuleMark(y: .value("下一个里程碑", next))
                    .foregroundStyle(AtlasStyle.Palette.faint.opacity(0.7)).lineStyle(.init(lineWidth: 1, dash: [3, 4]))
                    .annotation(position: .top, alignment: .leading) { Text("\(next) 种").font(AtlasStyle.Scale.label.weight(.medium)).foregroundStyle(AtlasStyle.Palette.faint) }
            }
            ForEach(marks, id: \.count) { mark in
                PointMark(x: .value("日期", mark.date), y: .value("种", mark.count))
                    .symbol { Circle().fill(AtlasStyle.Palette.card).frame(width: 8, height: 8).overlay { Circle().strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2) } }
                    .annotation(position: .topLeading, spacing: 6, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                        if mark.count == marks.last?.count {
                            Text("第 \(mark.count) 种 · \(mark.name)").font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft)
                        }
                    }
            }
        }
        .chartXScale(domain: shown, range: .plotDimension(startPadding: Self.edge, endPadding: Self.edge))
        .chartYScale(domain: 0...top)
        .chartPlotStyle { $0.clipped() }
        .chartXAxis {
            AxisMarks(values: ticks.map(\.date)) { value in
                AxisGridLine().foregroundStyle(AtlasStyle.Palette.faint.opacity(0.4))
                AxisValueLabel(collisionResolution: .greedy) {
                    if ticks.indices.contains(value.index) { Text(ticks[value.index].label).foregroundStyle(AtlasStyle.Palette.soft) }
                }
            }
        }
        .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine().foregroundStyle(AtlasStyle.Palette.faint.opacity(0.4)); AxisValueLabel().foregroundStyle(AtlasStyle.Palette.soft) } }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: shown)
        .chartOverlay { proxy in
            GrowthPointer(proxy: proxy, days: days.map { .init(date: $0.date, count: $0.count) }, marks: marks, shown: shown)
                .onChange(of: proxy.plotSize.width, initial: true) { _, width in plotWidth = width }
        }
        .accessibilityLabel("物种增长，累计 \(total) 种" + (reachesToday ? "，下一个里程碑 \(next) 种" : ""))
    }
}

/// What the curve shows under the pointer. It keeps the pointer's place itself, so moving the pointer draws this layer
/// again and never the chart: a chart that is drawn again loses the pointer.
private struct GrowthPointer: View {
    struct Day: Equatable { let date: Date; let count: Int }
    let proxy: ChartProxy
    let days: [Day]
    let marks: [GrowthCurve.Mark]
    let shown: ClosedRange<Date>
    @State private var pointer: CGPoint?
    private static let day: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()

    var body: some View {
        GeometryReader { geometry in
            if let pointer, let anchor = proxy.plotFrame { card(at: pointer, plot: geometry[anchor]).allowsHitTesting(false) }
        }
        .contentShape(.rect)
        .onContinuousHover { phase in if case .active(let location) = phase { pointer = location } else { pointer = nil } }
        .accessibilityHidden(true)
    }
    @ViewBuilder private func card(at pointer: CGPoint, plot: CGRect) -> some View {
        let hit = marks.first { mark in
            guard let x = proxy.position(forX: mark.date), let y = proxy.position(forY: mark.count) else { return false }
            return hypot(plot.minX + x - pointer.x, plot.minY + y - pointer.y) <= 9
        }
        if let hit, let x = proxy.position(forX: hit.date), let y = proxy.position(forY: hit.count) {
            // A milestone under the pointer: its dot grows and names the species.
            let at = CGPoint(x: plot.minX + x, y: plot.minY + y)
            Circle().fill(AtlasStyle.Palette.card).frame(width: 12, height: 12).overlay { Circle().strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2) }
                .position(at)
            StatisticsTooltip(title: "第 \(hit.count) 种 · \(hit.name)", lines: [Self.day.string(from: hit.date)])
                .placed(near: at, in: plot)
        } else if let date: Date = proxy.value(atX: pointer.x - plot.minX),
                  let index = days.indices.filter({ shown.contains(days[$0].date) }).min(by: { abs(days[$0].date.timeIntervalSince(date)) < abs(days[$1].date.timeIntervalSince(date)) }),
                  let x = proxy.position(forX: days[index].date) {
            // Otherwise the nearest first-seen day: a line, the point on the curve, the count then.
            let day = days[index], added = day.count - (index > 0 ? days[index - 1].count : 0)
            let at = CGPoint(x: plot.minX + x, y: plot.minY + (proxy.position(forY: day.count) ?? 0))
            Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.25)).frame(width: 1, height: plot.height).position(x: at.x, y: plot.midY)
            Circle().fill(AtlasStyle.Palette.blue).frame(width: 9, height: 9).overlay { Circle().strokeBorder(AtlasStyle.Palette.card, lineWidth: 2) }
                .position(at)
            StatisticsTooltip(title: "累计 \(day.count) 种", lines: ["\(Self.day.string(from: day.date)) · 当天新增 \(added) 种"])
                .placed(near: at, in: plot)
        }
    }
}

/// A thin line for the whole life list's time, with a round handle at each end of the stretch shown. Handles move from
/// month to month and hold on at each January (a trackpad that can, ticks there); the blue between them moves the whole
/// stretch; a double click shows everything.
struct GrowthRangeLine: View {
    let timeline: GrowthTimeline
    @Binding var range: GrowthRange
    /// Let go of: the stretch can be kept.
    let settled: () -> Void
    private enum Grip { case start, end, both }
    @State private var width: CGFloat = 0
    /// What is held, and the range and place it was taken up at.
    @State private var held: (grip: Grip, range: GrowthRange, at: CGFloat)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let inset: CGFloat = 9
    private static let y: CGFloat = 12

    private var length: CGFloat { max(1, width - Self.inset * 2) }
    private func x(_ date: Date) -> CGFloat { Self.inset + length * timeline.fraction(date) }

    var body: some View {
        let shown = timeline.dates(range), a = x(shown.lowerBound), b = x(shown.upperBound)
        ZStack(alignment: .topLeading) {
            scale
            Capsule().fill(AtlasStyle.Palette.blue).frame(width: max(0, b - a), height: 4).offset(x: a, y: Self.y - 2)
            handle(.start, at: a)
            handle(.end, at: b)
            if let held, held.grip != .both {
                let end = held.grip == .end
                Text(end ? (range.end == nil ? "今天" : timeline.endName(range)) : timeline.startName(range))
                    .font(AtlasStyle.Scale.supporting.weight(.medium)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.content)
                    .padding(.horizontal, 8).frame(height: 20).background(AtlasStyle.Palette.ink, in: .rect(cornerRadius: AtlasStyle.Radius.tag))
                    .fixedSize().position(x: min(max(end ? b : a, 38), width - 38), y: Self.y - 24)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: range)
        .contentShape(.rect)
        .gesture(drag)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("显示的时间范围").accessibilityIdentifier("statistics.growthRange")
    }

    /// The line, a short mark a month (a quarter when months are too close) and a longer one, named, a year.
    private var scale: some View {
        Canvas { context, size in
            let c = GrowthTimeline.calendar, line = CGRect(x: Self.inset, y: Self.y - 2, width: length, height: 4)
            context.fill(Path(roundedRect: line, cornerRadius: 2), with: .color(AtlasStyle.Palette.ink.opacity(0.12)))
            let monthWidth = length * 2_629_800 / CGFloat(max(1, timeline.today.timeIntervalSince(timeline.first)))
            let step = monthWidth >= 5 ? 1 : 3
            var named = -CGFloat.infinity
            var at = c.dateInterval(of: .month, for: timeline.first)?.start ?? timeline.first
            while at <= timeline.today {
                let month = c.component(.month, from: at)
                if at >= timeline.first, (month - 1) % step == 0 {
                    let x = x(at), year = month == 1
                    context.stroke(Path { $0.move(to: CGPoint(x: x, y: 18)); $0.addLine(to: CGPoint(x: x, y: year ? 23 : 20.5)) },
                                   with: .color(year ? AtlasStyle.Palette.soft : AtlasStyle.Palette.faint.opacity(0.6)), lineWidth: 1)
                    if year, x - named > 44, x > 14, x < size.width - 14 {
                        named = x
                        context.draw(Text(verbatim: "\(c.component(.year, from: at))").font(AtlasStyle.Scale.label.weight(.regular)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft),
                                     at: CGPoint(x: x, y: 30))
                    }
                }
                at = c.date(byAdding: .month, value: 1, to: at) ?? .distantFuture
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func handle(_ grip: Grip, at x: CGFloat) -> some View {
        let end = grip == .end, size: CGFloat = held?.grip == grip ? 16 : 14
        return Circle().fill(AtlasStyle.Palette.content).overlay { Circle().strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2) }
            .frame(width: size, height: size)
            .frame(width: 24, height: 24).contentShape(.circle).modifier(ResizePointer())
            .position(x: x, y: Self.y)
            .accessibilityElement().accessibilityLabel(end ? "终点" : "起点")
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
                let fraction = { (x: CGFloat) in (x - Self.inset) / length }
                let next: GrowthRange
                switch held.grip {
                case .start: next = timeline.moving(held.range, startTo: timeline.snapped(fraction(value.location.x), width: length))
                case .end: next = timeline.moving(held.range, endTo: timeline.snapped(fraction(value.location.x), width: length))
                case .both:
                    let from = x(timeline.dates(held.range).lowerBound)
                    next = abs(value.translation.width) < 3 && range == held.range ? range
                        : timeline.sliding(held.range, startTo: timeline.snapped(fraction(from + value.location.x - held.at), width: length))
                }
                guard next != range else { return }
                if GrowthTimeline.startsYear(next.start) && next.start != range.start || GrowthTimeline.startsYear(next.end) && next.end != range.end {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                range = next
            }
            .onEnded { value in
                if (NSApp.currentEvent?.clickCount ?? 1) >= 2, abs(value.translation.width) < 3 { range = GrowthRange() }
                held = nil; settled()
            }
    }
    /// The handle near the press; between them, the stretch itself; outside, the nearer handle, which comes to the press.
    private func grip(at place: CGFloat) -> Grip {
        let shown = timeline.dates(range), a = x(shown.lowerBound), b = x(shown.upperBound)
        if min(abs(place - a), abs(place - b)) <= 12 || place < a || place > b { return abs(place - a) < abs(place - b) ? .start : .end }
        return .both
    }
}

private struct ResizePointer: ViewModifier {
    func body(content: Content) -> some View {
        content.pointerStyle(.columnResize)
    }
}
