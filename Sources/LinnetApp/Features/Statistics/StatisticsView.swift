import Charts
import LinnetCore
import SwiftUI

/// The atlas as a whole, for the member shown: how many species, how the list grew, where and in which families.
/// It reads the same records as the atlas, so its numbers match the atlas page; a place or a family opens the atlas
/// with that filter (and the year chosen here) already set.
struct StatisticsView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { StatisticsPage(browser: model.personalLifeDex) }
}

/// The lists unfolded on 统计, kept while the app runs: the page is built anew each time it is opened, and used to
/// come back folded.
@MainActor private enum StatisticsPageMemory {
    static var allRegions = false
    static var allFamilies = false
    static var openCountries: Set<String> = []
}

private struct StatisticsPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var browser: LifeDexBrowserModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    @State private var allRegions = StatisticsPageMemory.allRegions
    @State private var allFamilies = StatisticsPageMemory.allFamilies
    /// Countries whose provinces are unfolded in the full list of places.
    @State private var openCountries: Set<String> = StatisticsPageMemory.openCountries
    @State private var earlierYears = false
    /// The review of the year chosen, once it is worked out.
    @State private var looking: ReviewCover?
    /// The page's height: the chart and the two lists share it so the page fits the window, as the home page does.
    @State private var pageHeight: CGFloat = 800
    /// Where the pointer is over a chart, in the chart's own coordinates. The chart itself never changes with it (a
    /// chart that redraws loses the pointer); the line, the faded months and the card are drawn over it.
    @State private var pointer: CGPoint?

    private var year: String? { model.statisticsYear.map(String.init) }
    /// What the charts are drawn in: a year's own colour, the App's blue for all of them. Buttons and words keep theirs, whose colours mean something.
    private var tint: Color { model.statisticsYear.map { ReviewPalette.of(year: $0).chart } ?? AtlasStyle.Palette.blue }
    private var cards: [LifeDexCardRecord] { browser.counted }
    private func firstYear(_ card: LifeDexCardRecord) -> String? { card.firstDate.map { String($0.prefix(4)) } }
    /// Seen in the year: on an outing that year, or first seen that year.
    private func seen(_ card: LifeDexCardRecord, in year: String) -> Bool {
        browser.sightings(of: card)?.years.contains(year) == true || firstYear(card) == year
    }
    private var scoped: [LifeDexCardRecord] { year.map { y in cards.filter { seen($0, in: y) } } ?? cards }
    private var years: [String] {
        Set(cards.flatMap { (browser.sightings(of: $0)?.years ?? []).union(firstYear($0).map { [$0] } ?? []) }).sorted(by: >)
    }
    private var outingYear: LifeDexOutingYear {
        let all = browser.personID.flatMap { browser.outingYears[$0] } ?? [:]
        if let year { return all[year] ?? LifeDexOutingYear() }
        return all.values.reduce(into: LifeDexOutingYear()) { $0.outings += $1.outings; $0.complete += $1.complete }
    }

    var body: some View {
        page.environment(\.statisticsTint, tint)
            .onChange(of: allRegions) { _, value in StatisticsPageMemory.allRegions = value }
            .onChange(of: allFamilies) { _, value in StatisticsPageMemory.allFamilies = value }
            .onChange(of: openCountries) { _, value in StatisticsPageMemory.openCountries = value }
            // The unfolded lists scroll inside: they come back where they were, for the same year.
            .atlasRemembersScroll(page: "statistics", context: "\(year ?? "all")|\(allRegions)|\(allFamilies)")
    }

    @ViewBuilder private var page: some View {
        Group {
            if browser.loading && cards.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if cards.isEmpty, let error = browser.error {
                BrowseEmptyState(title: L("图鉴暂时无法载入"), symbol: "exclamationmark.triangle", message: error) {
                    Button(L("重试")) { Task { await reload() } }.atlasOperationAction()
                }
            } else if cards.isEmpty, model.isEnrichingAfterImport {
                NamesArrivingView()
            } else if cards.isEmpty {
                NothingYet(title: L("尚无可统计的记录"), symbol: "chart.bar")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: AtlasStyle.Spacing.section) {
                        header
                        growth
                        HStack(alignment: .top, spacing: AtlasStyle.Spacing.section) {
                            // Folded, both lists show as many rows as the window leaves and stand equally tall; unfolded,
                            // they keep that height and scroll inside, so the page stays one screen however long they get.
                            // One that has fewer rows than that ends with its last.
                            let groups = regionGroups, families = familyRows, fit = layout.rows
                            let foldedRegions = regionRows(groups, fitting: fit), foldedFamilies = Array(families.prefix(fit))
                            let height = CGFloat(max(foldedRegions.count, foldedFamilies.count)) * StatisticsBarRow.height
                            let regionTotal = groups.reduce(0) { $0 + 1 + $1.provinces.count }
                            // Unfolding never shows less than before: countries whose provinces were showing start open.
                            // Photos without a position say nothing of where: an empty half page would not either.
                            if !groups.isEmpty || model.usesEBird {
                                breakdown(L("按地区"), folded: foldedRegions, total: regionTotal, expanded: $allRegions, height: height,
                                          top: groups.map(\.country.count).max() ?? 1, identifier: "statistics.regions",
                                          onExpand: { openCountries = Set(foldedRegions.filter(\.indented).compactMap { $0.id.split(separator: "-").first.map(String.init) }) }) { top in
                                    ForEach(groups, id: \.country.id) { group in
                                        let open = openCountries.contains(group.country.id)
                                        StatisticsBarRow(row: group.country, top: top, disclosure: group.provinces.isEmpty ? .empty : open ? .open : .closed) {
                                            withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) {
                                                if open { openCountries.remove(group.country.id) } else { openCountries.insert(group.country.id) }
                                            }
                                        }
                                        AtlasDrawer(open: open) { VStack(spacing: 0) { ForEach(group.provinces) { StatisticsBarRow(row: $0, top: top, disclosure: .empty) } } }
                                    }
                                }
                            }
                            breakdown(L("按科"), folded: foldedFamilies, total: families.count, expanded: $allFamilies, height: height,
                                      top: families.map(\.count).max() ?? 1, identifier: "statistics.families") { top in
                                ForEach(families) { StatisticsBarRow(row: $0, top: top) }
                            }
                        }
                    }
                    .atlasPagePadding().frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
            }
        }
        .accessibilityIdentifier("page.statistics")
        .task(id: "\(model.snapshot?.root.path ?? "")-\(model.archiveDisplayRevision)") { await reload() }
        .onChange(of: model.selectedPersonID) { _, id in browser.personID = id }
        .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.statisticsYear ?? 0)|\(model.archiveDisplayRevision)|\(browser.loading)|\(preference)") { await lookBack() }
        .onChange(of: model.statisticsYear) { _, _ in allRegions = false; allFamilies = false; openCountries = [] }
    }

    private var layout: (chart: CGFloat, rows: Int) { StatisticsLayout.fit(page: pageHeight, allYears: year == nil) }

    // MARK: Top

    /// The years and their numbers, and beside them the review of the year chosen. It begins with the years and ends on the line
    /// the numbers stand on (26 + 24 + 23), not at the foot of their line of text: that hung 7 points lower than what one sees.
    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: AtlasStyle.Spacing.section) { yearPills; metrics }.layoutPriority(1)
            Spacer(minLength: 0)
            // From one year to another it stays, and the next comes over it; it goes only for a year that has none.
            if let looking, let year = model.statisticsYear, canLookBack(on: year) {
                StatisticsReview(cover: looking, year: year).frame(minWidth: 96, idealWidth: 226, maxWidth: 226).frame(height: 73).transition(.opacity)
            }
        }
    }
    private func canLookBack(on year: Int) -> Bool { YearReview.canLookBack(on: year, today: LifeMilestones.day.string(from: Date())) }
    /// Its own small cover, in the colours of that year: the one touch of colour on the page, and it opens like the one on the home page.
    private func lookBack() async {
        guard let year = model.statisticsYear, !browser.loading, canLookBack(on: year) else { looking = nil; return }
        let outings = model.outingsModel
        if outings.outings.isEmpty { await outings.load(model, detail: false) }
        let made = try? await ReviewContent.make(model, outings: outings, browser: browser, year: year, today: LifeMilestones.day.string(from: Date()), preference: preference)
        guard !Task.isCancelled, model.review == nil else { return }
        guard let made else { looking = nil; return }
        guard made.signature != looking?.content.signature || made.review.year != looking?.content.review.year else { return }
        // It stands where the one before stood, and is not told so again: nothing moves.
        let cover = ReviewCover(made, on: .statistics); if let looking { cover.frame = looking.frame }
        withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { looking = cover }
    }

    /// All, then the latest three years; any older ones wait under “更多”.
    private var yearPills: some View {
        let years = years, shown = years.count > 4 ? Array(years.prefix(3)) : years, older = Array(years.dropFirst(shown.count))
        return HStack(spacing: 6) {
            StatisticsYearPill(title: L("全部"), selected: year == nil) { choose(nil) }
            ForEach(shown, id: \.self) { value in StatisticsYearPill(title: value, selected: year == value) { choose(Int(value)) } }
            if !older.isEmpty {
                let picked = year.flatMap { older.contains($0) ? $0 : nil }
                StatisticsYearPill(title: picked ?? L("更多"), symbol: "chevron.down", selected: picked != nil) { earlierYears.toggle() }
                    .atlasFloatingMenu(isPresented: $earlierYears, width: 140) {
                        AtlasMenuList {
                            VStack(spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                                ForEach(older, id: \.self) { value in
                                    AtlasMenuRow(title: value, selected: year == value) { earlierYears = false; choose(Int(value)) }
                                }
                            }
                        }
                        .padding(AtlasPopoverStyle.inset)
                    }
                    .accessibilityIdentifier("statistics.moreYears")
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("statistics.years")
    }
    private func choose(_ value: Int?) {
        withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { model.statisticsYear = value }
    }
    private var metrics: some View {
        let scoped = scoped, outings = outingYear
        return HStack(alignment: .firstTextBaseline, spacing: 22) {
            metric(scoped.count, L("种")).accessibilityIdentifier("statistics.species")
            if let year { metric(cards.filter { firstYear($0) == year }.count, L("种新增")).accessibilityIdentifier("statistics.new") }
            metric(outings.outings, L("次出行", as: outings.outings == 1 ? "one" : nil))
            if model.usesEBird {
                metric(outings.complete, L("份完整清单", as: outings.complete == 1 ? "one" : nil))
                metric(scoped.filter(browser.hasPicture).count, L("种已拍摄"))
                    .help(browser.worksCount(scoped) < scoped.filter(browser.hasPicture).count ? L("其中 \(browser.worksCount(scoped)) 种有成片，其余仅有原片") : "")
            }
        }
    }
    private func metric(_ value: Int, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value.grouped).font(AtlasStyle.Scale.metric).contentTransition(.numericText())
            Text(unit).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
        }.accessibilityElement(children: .combine)
    }
    /// A section's title, and under it, when there is one, a quieter line of what it counts.
    private func sectionTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AtlasStyle.Scale.section)
            if !subtitle.isEmpty { Text(subtitle).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit() }
        }
    }

    // MARK: Growth

    /// All years: the life list climbing species by species. One year: each month's species, and the new ones among them.
    @ViewBuilder private var growth: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let year { monthly(year) } else { cumulative }
        }
        .padding(16).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
    /// The life list climbing species by species, over a stretch of time chosen on the line under it (`GrowthCurve`).
    private var cumulative: some View {
        let dates = cards.compactMap { $0.firstDate.flatMap(GrowthTimeline.day) }.sorted()
        let reached = LifeMilestones.reached(in: cards, personID: browser.numberingPerson?.id)
        let marks = reached.compactMap { m in m.date.flatMap(GrowthTimeline.day).map { GrowthCurve.Mark(count: m.count, date: $0, name: browser.names(m.card.taxon, preference: preference).primary) } }
        return GrowthCurve(dates: dates, marks: marks, next: LifeMilestones.next(after: dates.count), height: layout.chart,
                           storageKey: GrowthTimeline.key(library: model.snapshot?.manifest.libraryID, person: browser.personID))
    }
    /// Each month's species and the new ones among them; under the pointer a month keeps its colour, the others fade,
    /// and its numbers show beside it.
    @ViewBuilder private func monthly(_ year: String) -> some View {
        let months = (1...12).map { month -> (label: String, seen: Int, new: Int) in
            let key = year + String(format: "-%02d", month)
            let seen = cards.filter { browser.sightings(of: $0)?.months.contains(key) == true || $0.firstDate?.hasPrefix(key) == true }.count
            return (L("\(month)月"), seen, cards.filter { $0.firstDate?.hasPrefix(key) == true }.count)
        }
        sectionTitle(L("每月"), "")
        let tallest = max(1, months.map(\.seen).max() ?? 1)
        Chart {
            ForEach(months, id: \.label) { month in
                // One bar a month: the new species are part of those seen, so they fill the bar from its foot.
                BarMark(x: .value(L("月"), month.label), yStart: .value(L("种"), 0), yEnd: .value(L("种"), month.seen), width: .ratio(0.55))
                    .foregroundStyle(tint.opacity(0.32))
                BarMark(x: .value(L("月"), month.label), yStart: .value(L("种"), 0), yEnd: .value(L("种"), month.new), width: .ratio(0.55))
                    .foregroundStyle(tint)
            }
        }
        // Every year tops out a little above its busiest month, as the growth curve does; left alone, Charts rounds up to
        // its next tick (42 became 60) only for some years.
        .chartYScale(domain: 0...max(4, Double(tallest) * 1.15))
        .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(AtlasStyle.Palette.soft) } }
        .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine().foregroundStyle(AtlasStyle.Palette.grid.opacity(0.4)); AxisValueLabel(format: IntegerFormatStyle<Int>.number.grouping(.never)).foregroundStyle(AtlasStyle.Palette.soft) } }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let pointer, let plotAnchor = proxy.plotFrame {
                    // The twelve months stand in equal bands across the plot, so a month's place is its band's middle.
                    let plot = geometry[plotAnchor], band = plot.width / CGFloat(months.count)
                    let index = Int(((pointer.x - plot.minX) / band).rounded(.down))
                    if months.indices.contains(index), months[index].seen > 0 {
                        let month = months[index], top = max(4, Double(tallest) * 1.15)
                        ForEach(months.indices.filter { $0 != index }, id: \.self) { other in
                            // The other months fade under a veil of the card colour; this one keeps its colour and shows its numbers.
                            Rectangle().fill(AtlasStyle.Palette.card.opacity(0.62)).frame(width: band, height: plot.height)
                                .position(x: plot.minX + band * (CGFloat(other) + 0.5), y: plot.midY)
                        }
                        StatisticsTooltip(title: L("\(year)年\(index + 1)月"), lines: [L("观察到 \(month.seen) 种"), L("其中新增 \(month.new) 种")])
                            .placed(above: CGPoint(x: plot.minX + band * (CGFloat(index) + 0.5), y: plot.minY + plot.height * (1 - CGFloat(Double(month.seen) / top))), in: plot)
                    }
                }
            }
            .allowsHitTesting(false)
        }
        .onContinuousHover { phase in if case .active(let location) = phase { pointer = location } else { pointer = nil } }
        .frame(height: layout.chart)
        HStack(spacing: 14) {
            legend(tint.opacity(0.32), L("观察到的物种"))
            legend(tint, L("其中新增"))
        }
    }
    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: AtlasStyle.Radius.mark).fill(color).frame(width: 10, height: 10)
            Text(title).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        }
    }

    // MARK: Places and families

    /// Countries by species, each with all its provinces by species.
    private var regionGroups: [(country: StatisticsRow, provinces: [StatisticsRow])] {
        var counts: [String: Int] = [:]
        for card in scoped { for code in browser.sightings(of: card)?.regions ?? [] { counts[code, default: 0] += 1 } }
        let countries = counts.filter { !$0.key.contains("-") }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        return countries.map { country, count in
            (StatisticsRow(id: country, title: OutingRegions.countryName(country), count: count, indented: false) { open(region: country) },
             counts.filter { $0.key.hasPrefix(country + "-") }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { code, count in
                 StatisticsRow(id: code, title: OutingRegions.provinceName(code), count: count, indented: true) { open(region: code) }
             })
        }
    }
    /// Folded to a number of rows: countries first (only countries when they fill the rows); spare rows then bring in
    /// provinces a round at a time — each country's largest, then each one's second — listed under their country.
    private func regionRows(_ groups: [(country: StatisticsRow, provinces: [StatisticsRow])], fitting limit: Int) -> [StatisticsRow] {
        guard groups.count < limit else { return groups.prefix(limit).map(\.country) }
        var shown = Array(repeating: 0, count: groups.count), spare = limit - groups.count, grew = true
        while spare > 0 && grew {
            grew = false
            for i in groups.indices where spare > 0 && shown[i] < groups[i].provinces.count { shown[i] += 1; spare -= 1; grew = true }
        }
        return groups.indices.flatMap { [groups[$0].country] + groups[$0].provinces.prefix(shown[$0]) }
    }
    private var familyRows: [StatisticsRow] {
        let groups = Dictionary(grouping: scoped.compactMap { card in card.taxon.fields.lineage.family.flatMap { $0.isEmpty ? nil : $0 } }) { $0 }
        return groups.map { ($0.key, $0.value.count) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }.map { family, count in
            StatisticsRow(id: family, title: browser.familyName(family), count: count, indented: false) { open(family: family) }
        }
    }
    /// Folded: the rows that fit. Unfolded: the full list, scrolling inside the same height. `total` counts everything, so
    /// the toggle appears only when something is folded away. Bars are shaded like the outings map: the more species,
    /// the deeper the blue, against the largest in the list.
    private func breakdown<Full: View>(_ title: String, folded: [StatisticsRow], total: Int, expanded: Binding<Bool>, height: CGFloat,
                                       top: Int, identifier: String, onExpand: @escaping () -> Void = {},
                                       @ViewBuilder full: @escaping (Int) -> Full) -> some View {
        let top = max(1, top)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(title).font(AtlasStyle.Scale.section)
                Spacer(minLength: 8)
                if total > folded.count || expanded.wrappedValue {
                    Button(expanded.wrappedValue ? L("收起", as: "less") : L("全部 \(total) 项")) {
                        if !expanded.wrappedValue { onExpand() }
                        // In the same height, the same rows first: faded into each other they dimmed for a moment.
                        expanded.wrappedValue.toggle()
                    }.buttonStyle(AtlasTintedButtonStyle(symbol: expanded.wrappedValue ? "chevron.up" : "chevron.down")).accessibilityIdentifier(identifier + ".toggle")
                }
            }
            // As tall with the button as without, so the two cards begin on one line.
            .frame(height: 22)
            if folded.isEmpty {
                Text(L("尚无可统计的记录。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
            } else {
                Group {
                    if expanded.wrappedValue {
                        AtlasScrollingList { full(top) }
                    } else {
                        VStack(spacing: 0) { ForEach(folded) { StatisticsBarRow(row: $0, top: top) } }.frame(maxHeight: .infinity, alignment: .top)
                    }
                }
                .frame(height: total > folded.count || expanded.wrappedValue ? height : CGFloat(folded.count) * StatisticsBarRow.height)
                .padding(6).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
    }

    // MARK: To the atlas

    /// The atlas with this place (and the year chosen here); other filters and the search are cleared.
    private func open(region: String) { openAtlas { $0.region = region } }
    private func open(family: String) { openAtlas { $0.family = family } }
    private func openAtlas(_ filter: (inout LifeDexBrowsingState) -> Void) {
        model.navigate(to: .species) {
            browser.showAll()
            browser.update(resetPage: true) { $0.year = year; filter(&$0) }
        }
    }
    private func reload() async {
        guard let snapshot = model.snapshot else { return }
        browser.personID = model.selectedPersonID
        do { await browser.load(store: try await model.workspace.library(), root: snapshot.root, people: snapshot.people) }
        catch { browser.fail(error) }
    }
}

extension View {
    /// A chart card beside a point: to its right, or to its left near the right edge; kept inside the plot vertically.
    func placed(near point: CGPoint, in plot: CGRect) -> some View {
        alignmentGuide(.leading) { _ in 0 }
            .modifier(StatisticsTooltipPlacement(point: point, plot: plot))
    }
    /// A chart card centred over a point (the top of a month's bars), kept inside the plot sideways.
    func placed(above point: CGPoint, in plot: CGRect) -> some View { modifier(StatisticsTooltipAbove(point: point, plot: plot)) }
}
private struct StatisticsTooltipAbove: ViewModifier {
    let point: CGPoint
    let plot: CGRect
    @State private var size = CGSize(width: 140, height: 60)
    func body(content: Content) -> some View {
        let x = min(max(point.x, plot.minX + size.width / 2), plot.maxX - size.width / 2)
        // It may rise into the blank band over the plot rather than come down over the bar it describes.
        let y = point.y - 10 - size.height / 2
        return content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .position(x: x, y: y)
    }
}
private struct StatisticsTooltipPlacement: ViewModifier {
    let point: CGPoint
    let plot: CGRect
    @State private var size = CGSize(width: 160, height: 48)
    func body(content: Content) -> some View {
        let right = point.x + 12 + size.width <= plot.maxX
        let x = right ? point.x + 12 + size.width / 2 : point.x - 12 - size.width / 2
        let y = min(max(point.y - size.height / 2 - 8, plot.minY + size.height / 2), plot.maxY - size.height / 2)
        return content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .position(x: x, y: y)
    }
}

/// The small card a chart shows under the pointer: one line in the card-title weight, then quieter lines.
struct StatisticsTooltip: View {
    let title: String
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.ink)
            // By place: by its words, a changed line was another one, and for a moment both stood there.
            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(AtlasStyle.Palette.content, in: .rect(cornerRadius: AtlasStyle.Radius.control))
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.control).strokeBorder(AtlasStyle.Palette.ink.opacity(0.08)) }
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .fixedSize()
    }
}

/// The way into an earlier year's review.
private struct StatisticsReview: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var cover: ReviewCover
    /// The year chosen: until its review is there the one before is still shown, and does not open.
    let year: Int
    var body: some View {
        Button { model.openReview(cover, words: AnyView(Words())) } label: {
            // Another year's comes over the one before, which stays whole under it until then: both fading, the page showed through between
            // the two like a flash. The tail opens again with every year.
            ZStack {
                ReviewCoverArt(cover: cover, opening: model.opening, turn: model.review == nil)
                    .id(cover.content.review.year).zIndex(cover.made).transition(.asymmetric(insertion: .opacity, removal: .modifier(active: Stays(left: 0), identity: Stays(left: 1))))
            }
            .overlay { Words() }
                .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                .atlasPhotoHover(radius: AtlasStyle.Radius.card)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).allowsHitTesting(cover.content.review.year == year)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cover.frame = $0 }
        .accessibilityLabel(L("\(String(cover.content.review.year)) 年") + " " + L("年度回顾")).accessibilityIdentifier("statistics.review")
    }
    /// Whole until the very end of its going.
    private struct Stays: ViewModifier, @preconcurrency Animatable {
        var left: Double
        var animatableData: Double { get { left } set { left = newValue } }
        func body(content: Content) -> some View { content.opacity(left > 0.001 ? 1 : 0) }
    }
    private struct Words: View {
        var body: some View {
            HStack(spacing: 5) { Text(L("查看回顾")); AtlasIcon(symbol: "arrow.right", size: 12) }.font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                .shadow(color: .black.opacity(0.4), radius: 4).padding(.leading, 14).padding(.top, 13).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
private struct StatisticsYearPill: View {
    let title: String
    var symbol: String? = nil
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if let symbol { AtlasIcon(symbol: symbol, size: 10) }
            }
                .font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit()
                .foregroundStyle(selected ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
                .padding(.horizontal, 12).frame(height: 26)
                .background(selected ? AtlasStyle.Palette.selectedFill : AtlasStyle.Palette.ink.opacity(hovered ? AtlasStyle.Fill.hover : AtlasStyle.Fill.rest), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct StatisticsRow: Identifiable {
    let id: String
    let title: String
    let count: Int
    let indented: Bool
    let open: () -> Void
}

/// In the full list of places: a country with provinces has an arrow before its name that unfolds them; other rows keep
/// the arrow's room so the names line up.
enum StatisticsDisclosure { case none, empty, closed, open }

/// What the window leaves for the chart and for each list's rows once the fixed parts (padding, pills, numbers, titles, spacing) are taken: the
/// chart about 40 % (200–360), the lists the rest, at least four rows. The growth curve has the line that chooses its stretch under it, so the
/// two together take a little more (230–400). In a window too low for that and four rows the chart gives way, so that the page is still one
/// screen: in the smallest its last row had been cut by the window's foot.
enum StatisticsLayout {
    static let row: CGFloat = 34, fewest = 4, lowest: CGFloat = 170
    static func fixed(allYears: Bool) -> CGFloat { 48 + (26 + 24) + (30 + 24) + (16 * 2 + 22 + 9) + (allYears ? 20 : 12 + 16) + 24 + (22 + 12 + 12) }
    static func fit(page: CGFloat, allYears: Bool) -> (chart: CGFloat, rows: Int) {
        let rest = max(0, page - fixed(allYears: allYears))
        let wanted = allYears ? min(400, max(230, (rest * 0.46).rounded(.down))) : min(360, max(200, (rest * 0.4).rounded(.down)))
        let chart = max(lowest, min(wanted, (rest - CGFloat(fewest) * row).rounded(.down)))
        let rows = max(fewest, Int((rest - chart) / row))
        // What is too little for another row goes to the chart, so the page ends as far from its foot as the others.
        return (chart + max(0, rest - chart - CGFloat(rows) * row).rounded(.down), rows)
    }
}

/// A place or family with a bar for its species, shaded like the outings map (deeper blue for more species); the most
/// species fill the line. Under the pointer the row lights up, its number turns blue and takes an arrow.
private extension EnvironmentValues { @Entry var statisticsTint: Color = AtlasStyle.Palette.blue }
private struct StatisticsBarRow: View {
    let row: StatisticsRow
    let top: Int
    var disclosure: StatisticsDisclosure = .none
    var toggle: () -> Void = {}
    /// English families have long names ("Ducks, Geese, and Waterfowl"), and "57 species" is wider than "57 种".
    private static var titleWidth: CGFloat { InterfaceLanguage.current == .english ? 186 : 118 }
    private static var countWidth: CGFloat { InterfaceLanguage.current == .english ? 80 : 58 }
    static let height = StatisticsLayout.row  // AtlasScrollingList counts its rows with the same height
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.statisticsTint) private var tint
    @Environment(\.colorScheme) private var scheme
    private var share: Double { Double(row.count) / Double(max(top, 1)) }
    /// The shortest bars are the palest; on the dark card they need more to be seen.
    private var faintest: Double { scheme == .dark ? 0.42 : 0.28 }
    var body: some View {
        HStack(spacing: 0) {
            if disclosure != .none {
                Button(action: toggle) {
                    AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(AtlasStyle.Palette.soft)
                        .rotationEffect(.degrees(disclosure == .open ? 90 : 0))
                        .frame(width: 22, height: 22).atlasHover(radius: AtlasStyle.Radius.thumbnail).frame(height: Self.height).contentShape(.rect)
                }
                .buttonStyle(.plain).opacity(disclosure == .empty ? 0 : 1).disabled(disclosure == .empty)
                .accessibilityLabel(disclosure == .open ? L("收起\(row.title)的省份") : L("展开\(row.title)的省份")).accessibilityIdentifier("statistics.disclosure." + row.id)
            }
            Button(action: row.open) {
                HStack(spacing: 12) {
                    Text(row.title).font(AtlasStyle.Scale.body).foregroundStyle(row.indented ? AtlasStyle.Palette.soft : AtlasStyle.Palette.ink)
                        // A province's name is indented; every bar starts on the same line, so lengths compare.
                        .lineLimit(1).padding(.leading, row.indented ? 14 : 0).frame(width: Self.titleWidth, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(tint.opacity(faintest + (1 - faintest) * share))
                            .frame(width: max(4, proxy.size.width * CGFloat(share)), height: 8)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    HStack(spacing: 3) {
                        Text(L("\(row.count) 种")).monospacedDigit().lineLimit(1)
                        // Its room is kept, so the number stays where it is.
                        AtlasIcon(symbol: "chevron.right", size: 10).opacity(hovered ? 1 : 0)
                    }
                    .font(AtlasStyle.Scale.supporting.weight(hovered ? .semibold : .regular)).foregroundStyle(hovered ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
                    .frame(width: Self.countWidth, alignment: .trailing)
                }
                .padding(.horizontal, 10).frame(height: Self.height).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .atlasHover(radius: AtlasStyle.Radius.thumbnail)
            .onHover { hovered = $0 }
            .accessibilityLabel(row.title + L("，\(row.count) 种")).accessibilityHint(L("前往图鉴")).accessibilityIdentifier("statistics.row." + row.id)
        }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}



