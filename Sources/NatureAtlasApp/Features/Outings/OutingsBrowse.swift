import NatureAtlasCore
import SwiftUI

/// How the outing list is browsed: newest first, by calendar month, or by place on the map.
enum OutingsBrowseMode: String, CaseIterable, Identifiable {
    case list, calendar, map
    var id: String { rawValue }
    var title: String { switch self { case .list: "列表"; case .calendar: "月历"; case .map: "地图" } }
}

/// The left column of 出行: one switch, then the list, the month calendar, or the outings at the place picked on the map.
/// Equal while the names are: it redraws for its own outings model, not each time the page above redraws (the page
/// watches the whole app, and redrawing the list on every change of anything made switching to 出行 take seconds).
struct OutingsSidebar: View, @MainActor Equatable {
    static func == (a: Self, b: Self) -> Bool { a.names == b.names }
    @ObservedObject var outings: OutingsModel
    @Binding var mode: OutingsBrowseMode
    let names: OutingNames
    var open: (Outing) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            AtlasSegmentedControl(items: OutingsBrowseMode.allCases.map { ($0, $0.title) }, selection: $mode, fill: true) { "outings.browse." + $0.rawValue }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
            // The search and the checklist filter, in every mode: the calendar and the map show only what they leave too.
            if outings.narrowed { refineLine }

            // The views cross-fade when the switch changes (the switch animates the change).
            Group {
                switch mode {
                case .list: speciesList
                case .calendar: OutingCalendar(outings: outings, open: open)
                case .map: mapList
                }
            }
            .id(mode).transition(.opacity)
        }
    }

    /// The search and the checklist filter chosen in the toolbar, how many outings that leaves, and the way back to all
    /// (the same note as 图鉴 and 照片).
    private var refineLine: some View {
        HStack(spacing: 0) {
            AtlasRefineNote(words: outings.searchWords, only: outings.onlySpecies == nil ? nil : outings.search.trimmingCharacters(in: .whitespacesAndNewlines),
                            filters: outings.checklistKind == .all ? [] : [outings.checklistKind == .complete ? "完整清单" : "不完整清单"],
                            found: "\(outings.shown.count) 次出行") {
                outings.search = ""; outings.checklistKind = .all
            }
            .accessibilityIdentifier("outings.refine.clear")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 8).frame(minHeight: 30)
    }

    /// Every outing, or those of the chosen kind of checklist that the search finds.
    @ViewBuilder private var speciesList: some View {
        let items = outings.shown
        if outings.narrowed, items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("没有符合的出行。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(20)
                Spacer()
            }
        } else {
            // A new list for each search or filter: kept, it stayed scrolled as far down as the full list had been (to the
            // open outing, say) while the results were a row or two, and showed nothing. A new one starts at its top and
            // then goes to the open outing.
            OutingList(outings: outings, items: items, oldestFirst: outings.oldestFirst, open: open)
                .id(outings.search + "|" + outings.checklistKind.rawValue)
        }
    }

    /// Where the map is and its numbers, then the outings of that level; picking one takes the map to its place.
    private var mapList: some View {
        VStack(spacing: 0) {
            OutingsMapHeader(outings: outings)
            OutingList(outings: outings, items: OutingRegions.outings(outings.shown, in: outings.mapLevel), open: locate)
        }
    }
    private func locate(_ outing: Outing) {
        withAnimation(AtlasStyle.Motion.curve(0.3, reduceMotion: reduceMotion)) { outings.showOnMap(outing) }
    }
}

/// A month of days; days with an outing carry a dot (blue when one of its checklists is complete). Picking a day lists
/// that day's outings below; otherwise the whole month is listed.
struct OutingCalendar: View {
    @ObservedObject var outings: OutingsModel
    var open: (Outing) -> Void
    @State private var month: String?
    @State private var day: String?
    @State private var choosing = false
    @State private var direction = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var thisMonth: String { String(Self.today.prefix(7)) }

    private var shownMonth: String { month ?? String((outings.selected?.date ?? outings.shown.first?.date ?? Self.today).prefix(7)) }
    private static var today: String { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }()

    var body: some View {
        let byDay = Dictionary(grouping: outings.shown) { $0.date }
        let monthItems = outings.shown.filter { $0.date.hasPrefix(shownMonth) }
        let items = day.map { byDay[$0] ?? [] } ?? monthItems
        VStack(spacing: 0) {
            HStack {
                Button { shift(-1) } label: { AtlasIcon(symbol: "chevron.left", size: 13).frame(width: 28, height: 24).atlasHover(radius: 6).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("上个月")
                Spacer()
                // The month name opens a year-and-month chooser; months after this one cannot be picked.
                Button { choosing = true } label: {
                    HStack(spacing: 4) { Text(OutingText.month(shownMonth)).monospacedDigit(); AtlasIcon(symbol: "chevron.down", size: 10) }
                        .font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink)
                        .padding(.horizontal, 8).padding(.vertical, 3).atlasHover(radius: 6).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("选择年月，当前 " + OutingText.month(shownMonth))
                .atlasFloatingMenu(isPresented: $choosing, width: nil) {
                    MonthChooser(shown: shownMonth, latest: thisMonth, months: Set(outings.shown.map { String($0.date.prefix(7)) })) { picked in
                        direction = picked >= shownMonth ? 1 : -1; choosing = false
                        withAnimation(AtlasStyle.Motion.curve(0.2, reduceMotion: reduceMotion)) { month = picked; day = nil }
                    }
                }
                Spacer()
                Button { shift(1) } label: { AtlasIcon(symbol: "chevron.right", size: 13).frame(width: 28, height: 24).atlasHover(radius: 6, enabled: shownMonth < thisMonth).contentShape(.rect) }
                    .buttonStyle(.plain).disabled(shownMonth >= thisMonth).opacity(shownMonth >= thisMonth ? 0.3 : 1).accessibilityLabel("下个月")
            }
            .foregroundStyle(AtlasStyle.Palette.soft).padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { Text($0).font(.system(size: 10.5)).foregroundStyle(AtlasStyle.Palette.faint).frame(height: 18) }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date { dayCell(date, byDay[date] ?? []) } else { Color.clear.frame(height: 34) }
                }
            }
            .padding(.horizontal, 14)
            // A new month slides in from the side it comes from; the old one fades.
            .id(shownMonth)
            .transition(.asymmetric(insertion: .move(edge: direction > 0 ? .trailing : .leading).combined(with: .opacity), removal: .opacity))
            .clipped()
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: day)
            // With a day picked, say which and offer the whole month back; the month itself is already headed in the list.
            if let day {
                HStack {
                    Text(OutingText.full(day)).font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.faint)
                    Spacer()
                    Button("整月") { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { self.day = nil } }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "xmark"))
                }
                .padding(.horizontal, 20).padding(.top, 12).frame(minHeight: 30)
            }
            if items.isEmpty {
                Text(day == nil ? "本月无出行。" : "当天无出行。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 20)
            } else {
                OutingList(outings: outings, items: items, open: open).id((day ?? "") + shownMonth).transition(.opacity)
            }
        }
        .accessibilityIdentifier("outings.calendar")
    }

    /// The month's days as "yyyy-MM-dd", with blanks before the first so weeks start on Monday.
    private var cells: [String?] {
        let parts = shownMonth.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let first = Self.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)),
              let range = Self.calendar.range(of: .day, in: .month, for: first) else { return [] }
        let lead = (Self.calendar.component(.weekday, from: first) - Self.calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + range.map { String(format: "%@-%02d", shownMonth, $0) }
    }

    private func dayCell(_ date: String, _ list: [Outing]) -> some View {
        let picked = day == date, has = !list.isEmpty
        return Button { if has { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { day = picked ? nil : date } } } label: {
            VStack(spacing: 2) {
                Text(OutingText.dayNumber(date)).font(AtlasStyle.Scale.body.weight(has ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(picked ? AtlasStyle.Palette.blue : has ? AtlasStyle.Palette.ink : AtlasStyle.Palette.faint)
                Circle().fill(has ? (list.contains(where: \.isComplete) ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft) : .clear)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity).frame(height: 34)
            .background(picked ? AtlasStyle.Palette.selectedFill : .clear, in: .rect(cornerRadius: AtlasStyle.Radius.control))
            .atlasHover(radius: 7, enabled: has && !picked)
            .contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!has)
        .accessibilityLabel(OutingText.full(date) + (has ? "，\(list.count) 次出行" : ""))
    }

    private func shift(_ offset: Int) {
        let parts = shownMonth.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let first = Self.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)),
              let moved = Self.calendar.date(byAdding: .month, value: offset, to: first) else { return }
        let c = Self.calendar.dateComponents([.year, .month], from: moved)
        let next = String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
        guard next <= thisMonth else { return }
        direction = offset
        withAnimation(AtlasStyle.Motion.curve(0.2, reduceMotion: reduceMotion)) { month = next; day = nil }
    }
}

/// A year with arrows and its twelve months. Months after the latest one are disabled; months with outings carry a dot.
private struct MonthChooser: View {
    let shown: String
    let latest: String
    let months: Set<String>
    var pick: (String) -> Void
    @State private var year: Int

    init(shown: String, latest: String, months: Set<String>, pick: @escaping (String) -> Void) {
        self.shown = shown; self.latest = latest; self.months = months; self.pick = pick
        _year = State(initialValue: Int(shown.prefix(4)) ?? 2026)
    }
    private var latestYear: Int { Int(latest.prefix(4)) ?? year }
    private var earliestYear: Int { months.compactMap { Int($0.prefix(4)) }.min() ?? year }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button { year -= 1 } label: { AtlasIcon(symbol: "chevron.left", size: 13).frame(width: 28, height: 24).atlasHover(radius: 6, enabled: year > earliestYear).contentShape(.rect) }
                    .buttonStyle(.plain).disabled(year <= earliestYear).opacity(year <= earliestYear ? 0.3 : 1).accessibilityLabel("上一年")
                Spacer()
                Text("\(String(year))年").font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit()
                Spacer()
                Button { year += 1 } label: { AtlasIcon(symbol: "chevron.right", size: 13).frame(width: 28, height: 24).atlasHover(radius: 6, enabled: year < latestYear).contentShape(.rect) }
                    .buttonStyle(.plain).disabled(year >= latestYear).opacity(year >= latestYear ? 0.3 : 1).accessibilityLabel("下一年")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(52), spacing: 6), count: 4), spacing: 6) {
                ForEach(1...12, id: \.self) { number in
                    let key = String(format: "%04d-%02d", year, number), future = key > latest, current = key == shown
                    Button { pick(key) } label: {
                        VStack(spacing: 2) {
                            Text("\(number)月").font(AtlasStyle.Scale.body.weight(current ? .semibold : .regular))
                            Circle().fill(months.contains(key) ? (current ? Color.white : AtlasStyle.Palette.blue) : .clear).frame(width: 4, height: 4)
                        }
                        .foregroundStyle(current ? Color.white : future ? AtlasStyle.Palette.faint : AtlasStyle.Palette.ink)
                        .frame(width: 52, height: 36)
                        .background(current ? AtlasStyle.Palette.blue : AtlasStyle.Palette.raised.opacity(future ? 0 : 1), in: .rect(cornerRadius: AtlasControlMetrics.cornerRadius))
                        .atlasHover(radius: AtlasControlMetrics.cornerRadius, enabled: !future && !current)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(future).accessibilityLabel("\(String(year))年\(number)月" + (months.contains(key) ? "，有出行" : ""))
                }
            }
        }
        .padding(14).frame(width: 254)
    }
}
