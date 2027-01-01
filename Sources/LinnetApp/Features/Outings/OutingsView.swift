import LinnetCore
import SwiftUI

struct OutingsView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { OutingsPage(outings: model.outingsModel) }
}

/// By itself, so that photos being added redraw these few words and not the page.
private struct NoOutings: View {
    let error: String?
    @ObservedObject private var copy = PhotoCopyStatus.shared
    var body: some View {
        let adding = copy.isAdding ? copy.days?.count ?? copy.pending?.photoCount : nil
        BrowseEmptyState(title: L("尚无出行"), symbol: "binoculars", message: error ?? adding.map { L("正在添加 \($0) 张照片") } ?? L("由照片或 eBird 清单创建")) { if adding == nil { BeginButtons() } }
    }
}

private struct OutingsPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    @ObservedObject private var unplaced = UnplacedStatus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The mode the right pane shows, kept from the model's own announcements of the change. Read straight from the
    /// model, the pane now and then missed a change made while the page was still being built (just opened, its
    /// outings still being read): the left column showed 地图 and the right still an outing, or the other way round.
    @State private var shownMode = OutingsBrowseMode.list
    /// The outing that was open when the map came over it.
    @State private var behind: Outing.ID?
    /// 列表, 月历 and 地图 are views of this page.
    private var mode: Binding<OutingsBrowseMode> {
        Binding(get: { outings.browsing }, set: { outings.browsing = $0 })
    }
    /// Opening an outing from the map shows its detail in the list view.
    private func open(_ outing: Outing) {
        outings.select(outing.id)
        if outings.browsing == .map { outings.browsing = .list }
    }
    /// A link from another page, followed once there is what it leads to.
    private func take(_ request: OutingRequest?) {
        guard let request, !outings.loading, !outings.outings.isEmpty else { return }
        // Another member's outing (a link from a photo of theirs switches members) waits until their outings are read.
        if let key = request.outing, key.personID != outings.loadedPerson { return }
        model.outingRequest = nil; outings.follow(request)
        if case .desk = request { Task { await outings.continueIdentifying() } }
    }
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic.rawValue
    private var names: OutingNames { OutingNames(preference: SpeciesNamePreference(rawValue: namePreference) ?? .automatic, common: outings.commonNames) }
    /// A link to another member's outing: theirs are still to be read, and the last member's stay off the page meanwhile.
    private var awaitsMember: Bool {
        guard let person = model.outingRequest?.outing?.personID, outings.error == nil else { return false }
        return person == model.selectedPersonID && person != outings.loadedPerson
    }

    var body: some View {
        Group {
            if outings.loading || awaitsMember { ProgressView(L("正在读取出行…")).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if outings.outings.isEmpty, !unplaced.found.groups.isEmpty, outings.error == nil { UnplacedStartView() }
            else if outings.outings.isEmpty {
                NoOutings(error: outings.error)
            } else {
                // The desk takes the whole page: the list of outings is of no use while identifying or picking, and took a
                // third of the window from the photo. The page stays as it was underneath, so coming back finds the list,
                // its width and both scroll positions where they were.
                let desk = outings.showsDesk ? outings.selected : nil
                ZStack {
                    HSplitView {
                        OutingsSidebar(outings: outings, mode: mode, names: names, open: open).equatable()
                            .atlasPane(minWidth: 260, idealWidth: 300, maxWidth: 360)
                        let map = shownMode == .map
                        ZStack {
                            // Under the map the outing stays as it was, as it does under the desk: built anew, it left the
                            // page empty for up to half a second on the way back. Another outing picked on the map lets it go.
                            Group {
                                if !map || behind == outings.selectedID, let outing = outings.selected { OutingDetail(outings: outings, outing: outing, names: names).equatable().id(outing.id) }
                                else if !map { AtlasUnavailable(title: L("选择一次出行"), icon: "binoculars") }
                            }
                            .animation(AtlasStyle.Motion.swap(in: !map, reduceMotion: reduceMotion)) { $0.opacity(map ? 0 : 1) }
                            .allowsHitTesting(!map).accessibilityHidden(map)
                            if map { OutingsMapView(outings: outings, open: open).transition(.atlasSwap(reduceMotion: reduceMotion)) }
                        }
                        .atlasPane(minWidth: 420)
                    }
                    .opacity(desk == nil ? 1 : 0).allowsHitTesting(desk == nil).accessibilityHidden(desk != nil)
                    if let desk {
                        IdentificationDesk(outings: outings, outing: desk, names: names).background(AtlasStyle.Palette.content)
                            .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    }
                }
                // Opening the desk is opening a photo: it comes forward in a quarter second and goes back the same way.
                .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.zoom, reduceMotion: reduceMotion), value: desk != nil)
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .background(AtlasStyle.Palette.content)
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.outings")
        // The list and the open outing come back where they were, for the same outing and the same list / 月历 / 地图.
        .atlasRemembersScroll(page: "outings", context: "\(outings.selectedID.map { "\($0)" } ?? "")|\(outings.browsing)")
        .task(id: "\(model.snapshot?.manifest.libraryID.uuidString ?? "")|\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)|\(model.isBusy)") {
            guard !model.isBusy || model.isEnrichingAfterImport else { return }
            await outings.load(model)
            take(model.outingRequest)
            // Without any outing the page offers to make some of the photos there are.
            if outings.outings.isEmpty { await outings.readUnplaced(model) }
        }
        // What is read already is followed before the page is seen; reading it again takes a second or more. An outing that has just come in
        // waits for that: followed too soon, the link was used up and the last outing stayed open.
        .onAppear { if let request = model.outingRequest, outings.loadedPerson == model.selectedPersonID, outings.has(request) { take(request) } }
        .onReceive(outings.$browsing) { mode in
            guard shownMode != mode else { return }
            behind = mode == .map ? outings.selectedID : nil; shownMode = mode
        }
        .onChange(of: model.outingRequest) { _, request in take(request) }
        .onChange(of: model.originalsRevision) { _, _ in outings.originalsChanged() }
        // What eBird still lacks changes with every bird confirmed: worked out again a moment after, for the filter and the menu.
        .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)|\(outings.originalsSeen)|\(outings.selectedID.map { "\($0)" } ?? "")|\(outings.review?.decidedCount ?? 0)") {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !model.isBusy else { return }
            await outings.readUnplaced(model, writes: false)
        }
        // A search or a checklist filter that leaves the open outing out opens the newest outing still shown instead.
        .onChange(of: outings.search) { _, _ in keepOpenOutingShown() }
        .onChange(of: outings.checklistKind) { _, _ in keepOpenOutingShown() }
        // Processing goes on while another page is open: an outing of a thousand photos takes many minutes, and it
        // steps aside whenever something scrolls. Opening another outing, member or library stops it.
        .onDisappear { outings.leave() }
    }
    private func keepOpenOutingShown() {
        let shown = outings.shown
        if let first = shown.first, outings.selected.map({ !shown.contains($0) }) ?? true { outings.select(first.id) }
    }
}

struct OutingList: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    let items: [Outing]
    /// Months and the outings in them oldest first (the list's order pill); newest first otherwise.
    var oldestFirst = false
    var open: (Outing) -> Void
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic.rawValue
    private var names: OutingNames { OutingNames(preference: SpeciesNamePreference(rawValue: namePreference) ?? .automatic, common: outings.commonNames) }
    /// Hidden until it stands at the open outing: built at its top and moved a moment later, the list showed its top
    /// and then jumped (switching to 列表 or 地图 read as a flash).
    @State private var placed = false
    /// Takes ↑ ↓ once a row is clicked (`atlasListKeys`).
    @FocusState private var keysFocused: Bool
    @State private var places = AtlasListPlaces()
    var body: some View {
        // Months, newest first: a long year reads as a calendar rather than one undivided column.
        let months = Dictionary(grouping: oldestFirst ? Array(items.reversed()) : items) { String($0.date.prefix(7)) }
        let monthKeys = months.keys.sorted(by: oldestFirst ? (<) : (>))
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                ForEach(monthKeys, id: \.self) { month in
                    let list = months[month] ?? []
                    Section {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, outing in
                            // A hairline between rows, from the name onward; none at the month's end or beside the selected row.
                            let next = index + 1 < list.count ? list[index + 1] : nil
                            // Several places on one day read as one day: its date only on the first of them.
                            let firstOfDay = index == 0 || list[index - 1].date != outing.date
                            row(outing, showsDay: firstOfDay).overlay(alignment: .bottom) {
                                if let next, outings.selectedID != outing.id, outings.selectedID != next.id {
                                    Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.leading, 54).padding(.trailing, 10).offset(y: 0.5)
                                }
                            }
                            .id(outing.id)
                            .atlasListPlace(outing.id, in: places, space: "outings.list")
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(OutingText.month(month)).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink)
                            Spacer()
                            Text(L("\(list.listCount) 次")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                        }
                        .padding(.horizontal, 10).padding(.top, 16).padding(.bottom, 8)
                        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.12)).frame(height: 1).padding(.horizontal, 10) }
                        .padding(.bottom, 4).background(AtlasStyle.Palette.content)
                    }
                }
            }.padding(.horizontal, 10).padding(.bottom, 12)
        }
        .atlasListPlaces(places, space: "outings.list")
        .opacity(placed ? 1 : 0)
        // ↑ ↓ open the outing above or below, in the order shown, and keep it in view.
        .atlasListKeys(focused: $keysFocused) { offset in
            // Not from behind the desk, which stands for the outing it was opened on.
            guard !outings.showsDesk else { return false }
            let shown = monthKeys.flatMap { months[$0] ?? [] }
            guard let next = AtlasListKeys.step(shown.map(\.id), from: outings.selectedID, by: offset),
                  let outing = shown.first(where: { $0.id == next }) else { return false }
            if next != outings.selectedID { open(outing) }
            places.reveal(next, with: proxy)
            return true
        }
        // Arriving here (from the map, a link, another view, or a new search: the list is built anew for each) shows the
        // selected outing instead of the top of the list.
        .onAppear {
            guard let id = outings.selectedID, items.contains(where: { $0.id == id }) else { placed = true; return }
            proxy.scrollTo(id, anchor: .center)
            DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center); placed = true }
        }
        }
        .accessibilityIdentifier("outings.list")
    }
    private func row(_ outing: Outing, showsDay: Bool) -> some View {
        Button { open(outing); keysFocused = true } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    if showsDay {
                        Text(OutingText.dayNumber(outing.date)).font(AtlasStyle.Scale.date)
                        Text(OutingText.weekday(outing.date)).font(.system(size: 10.5)).foregroundStyle(AtlasStyle.Palette.soft)
                    }
                }
                .frame(width: 32).foregroundStyle(AtlasStyle.Palette.ink)
                VStack(alignment: .leading, spacing: 5) {
                    // The name takes the room it needs: no blank line under a name without an English part; the hairlines keep rows apart.
                    let place = locationNameParts(outing.placeName)
                    VStack(alignment: .leading, spacing: 1) {
                        if let english = place.secondary {
                            Text(place.primary).font(AtlasStyle.Scale.body.weight(.medium)).typeset(place.primary, region: outing.regionCode).lineLimit(1)
                            Text(english).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).typeset(english, region: outing.regionCode).lineLimit(1)
                        } else {
                            Text(place.primary).font(AtlasStyle.Scale.body.weight(.medium)).typeset(place.primary, region: outing.regionCode).lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    .foregroundStyle(AtlasStyle.Palette.ink).fixedSize(horizontal: false, vertical: true)
                    // Room for the dot, whether it is there or not, so a name breaks where it did when the outing is done.
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 15)
                    .overlay(alignment: .topTrailing) {
                        if outings.unfinished.contains(outing.id) {
                            Circle().fill(AtlasStyle.Palette.amber).frame(width: 7, height: 7).padding(.top, 5)
                                .atlasTooltip(L("鉴定未完成")).accessibilityLabel(L("鉴定未完成")).accessibilityIdentifier("outings.unfinished")
                        }
                    }
                    HStack(spacing: 6) {
                        completeness(outing)
                        let lines = wordings(outing)
                        ViewThatFits(in: .horizontal) { ForEach(lines.indices, id: \.self) { Text.run(lines[$0], separator: " · ").monospacedDigit() } }
                    }.font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).frame(height: 18)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(selected: outings.selectedID == outing.id, kind: .row))
        .accessibilityLabel([OutingText.full(outing.date), compactLocationName(outing.placeName), outing.fromPhotos != nil ? L("由照片创建") : outing.isComplete ? L("完整清单", as: "one") : L("不完整清单", as: "one"), counts(outing), outings.unfinished.contains(outing.id) ? L("鉴定未完成") : nil].compactMap { $0 }.joined(separator: L("，")))
        .accessibilityIdentifier("outings.row." + outing.date + "." + outing.id.place + (outing.id.checklist.isEmpty ? "" : "." + outing.id.checklist))
    }
    /// "08:46 · 3 份清单 · 3 种 · 成片 1", and what was asked for: the birds a search found on it, so the list says why the outing is
    /// here, or with the filter for eBird what it lacks there. The longest wording first, for the row to take the first that fits.
    private func wordings(_ outing: Outing) -> [[Text]] {
        // Two checklists on one day (a morning and an afternoon list at one place) are told apart by their start.
        let start = outings.sharesDay(outing) ? outing.startTime.map { String($0.prefix(5)) } : nil
        let gap = outings.checklistKind == .gaps ? outings.gaps.item(outing.id).map { Text($0.missing.isEmpty ? L("没有清单") : L("缺 \($0.missing.count) 种")).foregroundStyle(AtlasStyle.Palette.ink) } : nil
        // A species page's link asks for one bird, which the line above the list names.
        let found = outings.onlySpecies == nil ? outings.searchedSpecies(outing).prefix(4).map { AtlasTypesetting.text(names.species($0)).foregroundStyle(AtlasStyle.Palette.blue) } : []
        return OutingRowLine.wordings(start: start.map { Text($0) }, lists: listCount(outing).map { Text($0) }, species: Text(L("\(outing.speciesCount) 种")), photos: photoCount(outing).map { Text($0) }, briefPhotos: briefPhotoCount(outing).map { Text($0) },
                                      asked: (gap.map { [$0] } ?? []) + found, more: Text(verbatim: "…").foregroundStyle(AtlasStyle.Palette.blue))
    }
    private func listCount(_ outing: Outing) -> String? { outing.checklists.count > 1 ? L("\(outing.checklists.count) 份清单") : nil }
    private func counts(_ outing: Outing) -> String { [listCount(outing), L("\(outing.speciesCount) 种"), photoCount(outing)].compactMap { $0 }.joined(separator: " · ") }
    /// How many photos an outing has: originals, or finished photos where there are no originals.
    private func photoCount(_ outing: Outing) -> String? {
        if let count = outings.originalCounts[outing.id], count > 0 { return L("原片 \(count)") }
        return outings.workCounts[outing.id].map { L("成片 \($0)") }
    }
    /// "16 finished" for "16 finished photos", in the one language with something to leave out.
    private func briefPhotoCount(_ outing: Outing) -> String? {
        guard InterfaceLanguage.current == .english, outings.originalCounts[outing.id] ?? 0 == 0 else { return nil }
        return outings.workCounts[outing.id].map { L("成片 \($0)", as: "brief") }
    }
    /// eBird's own wording: a complete checklist reports every species identified (All Obs Reported).
    @ViewBuilder private func completeness(_ outing: Outing) -> some View {
        if outing.isComplete {
            AtlasStatusChip(L("完整"), tone: .done).atlasTooltip(L("eBird 完整清单：已报告所有能识别的鸟种"))
        } else if !outing.checklists.isEmpty {
            AtlasStatusChip(L("不完整"), tone: .neutral).atlasTooltip(L("eBird 不完整清单：仅记录部分物种"))
        } else if outing.fromPhotos != nil, model.usesEBird {
            AtlasStatusChip(L("照片"), tone: .neutral).atlasTooltip(L("由照片创建，没有 eBird 清单"))
        }
    }
}

/// The third line of an outing's row, from everything to the least. A narrow column in English has no room for it all: cut at its end,
/// it broke a number in two (702 read as 70…) or the very bird looked for, so whole parts go instead, the photos first, and of several
/// birds the last. Each wording once: every one of them is laid out for every row.
enum OutingRowLine {
    static func wordings<Part>(start: Part?, lists: Part?, species: Part, photos: Part?, briefPhotos: Part? = nil, asked: [Part], more: Part) -> [[Part]] {
        let head = [start, lists].compactMap { $0 } + [species], timed = [start].compactMap { $0 } + [species]
        let fewer = asked.indices.dropFirst().reversed().map { asked[..<$0] + [more] }, least = fewer.last.map { Array($0) } ?? asked
        var lines = [head + [photos].compactMap { $0 } + asked]
        if photos != nil, let briefPhotos { lines.append(head + [briefPhotos] + asked) }
        if photos != nil { lines.append(head + asked) }
        if lists != nil { lines.append(timed + asked) }
        lines += fewer.map { timed + $0 }
        if start != nil { lines.append([species] + least) }
        if !asked.isEmpty { lines.append(least) }
        return lines
    }
}

/// Dates as the app writes them: always with the year, "2026年12月2日", no dashes or
/// slashes, no spaces around 年 月 日. Only a day listed under its own month's title leaves the year to that title.
enum OutingText {
    static func day(_ date: String) -> String { full(date) }
    static func full(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return L("\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日")
    }
    /// "2026年12月2日 14:05".
    static func fullTime(_ date: Date) -> String {
        full(date) + " " + date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
    static func full(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? L("\(parts[0])年\(parts[1])月\(parts[2])日") : date
    }
    static func month(_ month: String) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        return parts.count == 2 ? L("\(parts[0])年\(parts[1])月") : month
    }
    static func dayNumber(_ date: String) -> String { date.split(separator: "-").last.flatMap { Int($0) }.map(String.init) ?? "" }
    static func weekday(_ date: String) -> String {
        guard let day = parser.date(from: date) else { return "" }
        return [L("周日"), L("周一"), L("周二"), L("周三"), L("周四"), L("周五"), L("周六")][gregorian.component(.weekday, from: day) - 1]
    }
    /// On a line of its own: "日曜日" in Japanese, where "日" by itself looks like something left out.
    static func weekdayAlone(_ date: String) -> String { let day = weekday(date); return day.isEmpty ? "" : L("\(day)", as: "weekday") }
    /// "2026年12月2日 · 周三", "Wed, Dec 2, 2026", "2026年12月2日（水）".
    static func dated(_ date: String, _ weekday: String) -> String { InterfaceLanguage.current == .chinese ? date + " · " + weekday : L("\(date) · \(weekday)", as: "weekday") }
    /// Made once: each row of the list asked for a new calendar.
    private static let gregorian = Calendar(identifier: .gregorian)
    private static let parser: DateFormatter = {
        let value = DateFormatter(); value.calendar = Calendar(identifier: .gregorian); value.locale = Locale(identifier: "en_US_POSIX")
        value.timeZone = TimeZone(secondsFromGMT: 0); value.dateFormat = "yyyy-MM-dd"; return value
    }()
    /// Which outing: "2026年12月2日", with its start ("2026年12月2日 17:25") when another was made that day. Said where a
    /// place alone stands for an outing: people go back to the same park.
    static func when(_ outing: Outing, sharesDay: Bool) -> String { when(date: outing.date, start: outing.startTime, sharesDay: sharesDay) }
    static func when(date: String, start: String?, sharesDay: Bool) -> String { full(date) + (sharesDay ? start.map { " " + $0.prefix(5) } ?? "" : "") }
    /// "24 种，已确认 2 种": a species the identifier found stands in these lists before anyone has confirmed a photo of it.
    /// Nothing is added once each has one.
    static func species(_ count: Int, confirmed: Int) -> String { L("\(count) 种") + (confirmed < count ? L(" · 已确认 \(confirmed) 种") : "") }
    static func species(_ rows: [OutingSpeciesRow]) -> String { species(rows.count, confirmed: rows.filter(\.isConfirmed).count) }
    /// As eBird's checklist pages count: the species, then the other names ("Anas sp.", a hybrid) apart.
    static func listed(_ rows: [OutingSpeciesRow]) -> String {
        let others = rows.filter { $0.species?.uncountedAs != nil }.count
        return others == rows.count ? L("\(others) 项不计入种数") : L("\(rows.count - others) 种") + (others > 0 ? L(" · 另有 \(others) 项不计入种数") : "")
    }
    /// How far confirming a species' photos has got, as its card says it; nil once all are.
    static func confirmed(_ decided: Int, of total: Int, short: Bool = false) -> String? {
        if total > 0, decided >= total { return nil }
        return decided == 0 ? L("待确认") : short ? "\(decided) / \(total)" : L("已确认 \(decided) / \(total)")
    }
    static func times(_ times: [String], of lists: Int) -> String? {
        let known = times.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard let first = known.first else { return nil }
        return known.count > 2 ? L("\(first) 等 \(lists) 份") : known.joined(separator: L("、"))
    }
    static func stars(_ minimum: Int) -> String { minimum >= 5 ? "5★" : "≥\(minimum)★" }
    static func time(_ outing: Outing) -> String? {
        let windows = outing.timeWindows; guard let start = windows.map(\.lowerBound).min(), let end = windows.map(\.upperBound).max() else { return nil }
        func clock(_ value: Int) -> String { String(format: "%02d:%02d", value / 60 % 24, value % 60) }
        return end > start ? clock(start) + "–" + clock(end) : clock(start)
    }
}

/// One banner for every outing: date line, place, English name, checklist badge. A photo fills it when there is one;
/// otherwise the same box stays plain, so outings with and without photos read alike. Its height follows the page's
/// width only (`OutingBannerFrame`), so every outing's banner is as tall in one window.
struct OutingBanner: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    let outing: Outing
    let names: OutingNames
    /// Shows what to enter on eBird for an outing without a checklist, and opens eBird.
    let noteOnEBird: () -> Void
    /// Opens 封面和裁切 for the banner, given what it shows by itself.
    let chooseCover: (CoverChoice.Picture?) -> Void
    /// Pictures of this outing whose file cannot be read now: another stands in, and with none the map of the place does.
    @State private var unreadable: Set<String> = []
    @ObservedObject private var contents = PhotoContents.shared
    private var automatic: CoverChoice.Picture? { coverWork.map { .work($0) } ?? cover.map { .original(OriginalNoteKey($0).text) } }

    /// A finished Lightroom work from the most photographed species, unless the person has starred an original.
    private var coverWork: UUID? {
        if outings.photos.contains(where: { (outings.rating(of: $0) ?? 0) > 0 }) { return nil }
        return (outings.review?.rows ?? []).filter { !$0.workIDs.isEmpty }.max(by: { $0.photoCount < $1.photoCount })?.workIDs.first
            // Without originals, the species with the most finished photos; else any of them.
            ?? (outings.photos.isEmpty ? outings.review?.rows.first(where: \.hasOnlyWorks)?.loneWorkIDs.first ?? outings.loneWorks.first?.photoID : nil)
    }
    /// The best-rated original; else the burst whose bird fills the most of the frame; else the first frame.
    private var cover: OriginalPhoto? {
        let photos = outings.photos
        if let best = photos.max(by: { (outings.rating(of: $0) ?? 0) < (outings.rating(of: $1) ?? 0) }), (outings.rating(of: best) ?? 0) > 0 { return best }
        let birds = (outings.review?.rows ?? []).flatMap(\.groups).filter { $0.decision?.taxonID != nil || $0.suggestion != nil }
        if let largest = birds.compactMap({ group in group.coverRegion.map { (group, $0.width * $0.height) } }).max(by: { $0.1 < $1.1 }) { return largest.0.cover }
        return photos.first
    }
    private struct Picture { var photo: OriginalPhoto? = nil; var work: UUID? = nil; var crop: CoverCrop? = nil; var key: String { photo?.id ?? work?.uuidString ?? "" } }
    /// What it can show, best first: the one chosen by hand, a finished photo, an original.
    private var pictures: [Picture] {
        var list: [Picture] = []
        switch outings.covers[OutingsModel.bannerSlot] { case .work(let id, let crop): list.append(Picture(work: id, crop: crop)); case .original(let photo, let crop): list.append(Picture(photo: photo, crop: crop)); case nil: break }
        if let coverWork { list.append(Picture(work: coverWork)) }
        if let cover { list.append(Picture(photo: cover)) }
        return list
    }
    /// The province and city; for an outing without a name of its own they are its title already.
    private var area: String? { outing.fromPhotos?.name.isEmpty == true ? nil : OutingRegions.area(outing.regionCode, outing.fromPhotos?.city) }
    private var meta: String {
        [OutingText.dated(OutingText.full(outing.date), OutingText.weekday(outing.date)), OutingText.time(outing), outing.distanceKilometers.map { L("\(String(format: "%.1f", $0)) 公里") }, area].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let picture = pictures.first { !unreadable.contains($0.key) }, crop = picture?.crop
        let pictured = picture != nil, place = locationNameParts(outing.placeName)
        // Without a photo the banner is a map of the place, under the same darkening and white text.
        // While its photos are being read it waits dark, or every outing opened flashed its map first.
        let waits = outings.awaitsPhotos
        let backdrop = !pictured && !waits ? PlaceBackdrop.of([outing]) : nil, plain = !pictured && backdrop == nil && !waits
        let strong: Color = plain ? AtlasStyle.Palette.ink : .white
        let quiet: Color = plain ? AtlasStyle.Palette.soft : .white.opacity(0.8)
        return OutingBannerFrame { ZStack(alignment: .bottomLeading) {
                Group {
                    if pictured {
                        Group {
                            if let picture, let work = picture.work { StoredPhotoImage(photoID: work, fill: true, targetPixelSize: 2000, focus: .banner, crop: crop, unreadable: { unreadable.insert(picture.key) }, plate: AtlasStyle.Palette.viewer) }
                            else if let picture, let photo = picture.photo {
                                OriginalBannerImage(photoID: photo.id, area: outings.review?.identifications[photo.id]?.region, crop: crop) { part in
                                    guard let url = outings.url(photo) else { return nil }
                                    return await OriginalThumbnails.shared.image(url, region: nil, part: part, side: 2400)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                                } bird: { await outings.bannerSubject(photo) } unreadable: { unreadable.insert(picture.key) }
                            }
                        }
                        .overlay { LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false) }
                    } else if let backdrop {
                        PlaceMapBanner(outing: outing, drawn: backdrop)
                    } else if waits { AtlasStyle.Palette.viewer } else { AtlasStyle.Palette.card }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().contentShape(.rect)
                VStack(alignment: .leading, spacing: 4) {
                    Text(meta).font(AtlasStyle.Scale.body.weight(.medium)).monospacedDigit().foregroundStyle(quiet)
                    Text(place.primary).font(AtlasStyle.Scale.banner).foregroundStyle(strong).placeTypesetting(outing).lineLimit(2).textSelection(.enabled)
                    if let english = place.secondary { Text(english).font(AtlasStyle.Scale.body).foregroundStyle(quiet).typeset(english, region: outing.regionCode).lineLimit(1) }
                }.padding(24)
            }
            }
            .overlay(alignment: .topLeading) { checklistBadge.padding(16) }
            // The other upper corner, as on every picture, as far from the edges and as high.
            .modifier(CoverButtonOverlay(inset: 16, action: pictured ? { chooseCover(automatic) } : nil))
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
            .contextMenu {
                if pictured { Button(L("封面和裁切…")) { chooseCover(automatic) } }
                if let photo = picture?.photo ?? cover { Button(L("在 Finder 中显示")) { outings.reveal(photo) } }
            }
            .onChange(of: contents.disks) { _, _ in unreadable = [] }
    }
    /// The outing's eBird checklist: a click opens it on eBird. Several shown together open from a menu.
    @ViewBuilder private var checklistBadge: some View {
        if outing.checklists.count > 1 { ChecklistsBadge(outing: outing, names: names).id(outing.id) }
        else if let list = outing.checklists.first, let url = URL(string: "https://ebird.org/checklist/" + list.submissionID) {
            Button { NSWorkspace.shared.open(url) } label: {
                HStack(spacing: 4) {
                    Text(outing.isComplete ? L("eBird 完整清单") : L("eBird 不完整清单"))
                    AtlasIcon(symbol: "arrow.up.right", size: 10)
                }
                .font(AtlasStyle.Scale.label)
                .foregroundStyle(outing.isComplete ? Color.white : AtlasStyle.Palette.ink)
                .padding(.horizontal, 10).frame(height: 24)
                .background(outing.isComplete ? AtlasStyle.Palette.blue : AtlasStyle.Palette.raised, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(ChecklistBadgeStyle())
            .accessibilityLabel((outing.isComplete ? L("eBird 完整清单") : L("eBird 不完整清单")) + L("，") + L("在 eBird 打开清单 \(list.submissionID)"))
            .accessibilityIdentifier("outings.checklist.open")
        } else if let made = outing.fromPhotos {
            HStack(spacing: 8) {
                if model.usesEBird {
                    Button(action: noteOnEBird) {
                        HStack(spacing: 4) { Text(L("补记到 eBird")); AtlasIcon(symbol: "arrow.up.right", size: 10) }
                            .font(AtlasStyle.Scale.label).foregroundStyle(Color.white).padding(.horizontal, 10).frame(height: 24)
                            .background(AtlasStyle.Palette.blue, in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(ChecklistBadgeStyle()).accessibilityIdentifier("outings.ebird.note")
                }
                // Without checklists every outing is made from photos: that is not worth saying, only that one has no name yet.
                if model.usesEBird { PhotoOutingBadge(outings: outings, made: made).id(made.id) } else if made.name.isEmpty { AddPlaceBadge(outings: outings, made: made).id(made.id) }
            }
        }
    }

}

/// On the banner of an outing that shows several checklists: each with its start and birds, opened on eBird by a click.
private struct ChecklistsBadge: View {
    let outing: Outing
    let names: OutingNames
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) { Text(L("eBird 清单 \(outing.checklists.count) 份")); AtlasIcon(symbol: "chevron.down", size: 10) }
                .font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.ink).padding(.horizontal, 10).frame(height: 24)
                .background(AtlasStyle.Palette.raised, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(ChecklistBadgeStyle())
        .atlasFloatingMenu(isPresented: $open, width: 260, onPhoto: true) {
            AtlasMenuList {
                VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                    ForEach(outing.checklists) { list in
                        AtlasMenuRow(title: birds(list), fullNameHint: true) {
                            open = false
                            if let url = URL(string: "https://ebird.org/checklist/" + list.submissionID) { NSWorkspace.shared.open(url) }
                        } leading: {
                            Text(list.startTime.map { String($0.prefix(5)) } ?? "—").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).frame(width: 34, alignment: .leading)
                        } trailing: { AtlasIcon(symbol: "arrow.up.right", size: 10).foregroundStyle(AtlasStyle.Palette.soft) }
                        .accessibilityLabel(L("在 eBird 打开清单 \(list.submissionID)") + L("，") + birds(list))
                    }
                }
            }
            .padding(AtlasPopoverStyle.inset).foregroundStyle(AtlasStyle.Palette.ink)
        }
        .atlasTooltip(L("当天同一地点的随手记录，可分别在 eBird 中打开")).accessibilityIdentifier("outings.checklists")
    }
    private func birds(_ list: OutingChecklist) -> String { outing.species.filter { $0.listedOn.contains(list.submissionID) }.map(names.species).joined(separator: L("、")) }
}

/// Equal while its outing and names are: it redraws for its outings model, not each time the page above redraws for any
/// change in the app (all of an outing's cards are laid out at once, so each needless redraw cost about a second).
enum OutingProgress {
    /// Of all the outing's photos, those automatic processing is through with, going on or paused: read, and after that not waiting
    /// for their stars. During a run, those through before it plus the ones it has done.
    static func processed(total: Int, unread: Int, unrated: Int, run: (done: Int, of: Int)?) -> Int {
        guard let run else { return total - (unread > 0 ? unread : unrated) }
        return min(total, max(0, total - run.of + run.done))
    }
}
extension OutingsModel {
    /// Said alike by the steps and the left rail.
    var processedCount: (done: Int, of: Int) {
        let total = photos.count + openWorks.count, run = isProcessing ? work.flatMap { work in work.total.map { (done: work.done, of: $0) } } : nil
        return (OutingProgress.processed(total: total, unread: unreadCount, unrated: starsPending, run: run), total)
    }
}

private struct OutingDetail: View, @MainActor Equatable {
    static func == (a: Self, b: Self) -> Bool { a.outing == b.outing && a.names == b.names }
    @ObservedObject var outings: OutingsModel
    let outing: Outing
    let names: OutingNames
    @AppStorage(SpeciesSecondNamePreference.key) private var secondPreference = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    /// For its two links out (works, 整理); not watched, so nothing elsewhere in the app redraws the outing.
    private var model: AppModel? { outings.app }
    @ObservedObject private var unplaced = UnplacedStatus.shared
    @Environment(\.undoManager) private var undoManager
    @State private var expanded: Set<String> = []
    /// A species just confirmed as a whole, as it stood: its bursts carry their checks at once and keep their order while the
    /// drawer closes, however the outing changes underneath.
    @State private var confirming: OutingSpeciesRow?
    /// Whether there was something to undo before that; the drawer closes with the buttons it had.
    @State private var undoable = false
    /// The opened species whose button was used last: what was done is said there and nowhere else.
    @State private var acted: String?
    /// What to enter on eBird is on show.
    @State private var notesOnEBird = false
    /// What the note on the clocks says while it closes.
    @State private var told: ClockMismatch?
    /// 封面和裁切 for the banner or a species, while it is open.
    @State private var coverSubject: CoverEditor.Subject?
    private var unnamedPhotos: Int { outings.openGroups.reduce(0) { $0 + $1.photos.count } }
    /// Cards per row for the page's width: a count, so resizing the window redraws the outing only when it changes.
    @State private var columns = OutingDetail.lastColumns ?? 2
    /// The count the last outing had: this one starts with it. The split view first gives the page its smallest width for a
    /// moment, which laid out two cards twice as large, and the one under the pointer shrank from that over its own name.
    @MainActor private static var lastColumns: Int?
    /// The page's width as given so far; a reference, so a window being resized redraws nothing until a column fits or falls away.
    private final class Width { var value: CGFloat?, readings = 0 }
    @State private var given = Width()
    /// The page has the width it keeps; until then nothing on it is animated.
    @State private var settled = false
    private func fit(_ width: CGFloat) {
        let count = Self.columns(for: max(320, (width - inset * 2).rounded(.down)))
        if columns != count { columns = count }
        Self.lastColumns = count
    }
    /// Species cards built so far. An outing of 35 species built every card in one go (about 11 ms each), which held the
    /// window for 0.7 s when the page opened; the first two rows come at once and one more each frame after, until all
    /// are there (then all stay built, so scrolling never builds: building cards as they scroll into view made scrolling
    /// stutter).
    @State private var builtCards = 10
    @Environment(\.atlasOpenSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.atlasPageInset) private var inset

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AtlasStyle.Spacing.section) {
                header
                ForEach(outings.missing, id: \.path) { MissingFolderNote(folder: $0) }
                if let error = outings.error { Text(error).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled) }
                if !outings.hasNoPhotos { VStack(alignment: .leading, spacing: 0) { steps; clockNote; eBirdNote } }
                if outings.awaitsPhotos { readingLine } else { if outings.hasNoPhotos, !outings.missing.contains(where: \.holdsOriginals) { photoless }; if originalsNeedShowing { originals } }
                if let review = outings.review {
                    // With a star filter on, only species and sections that still have photos are listed.
                    let filtering = outings.filtering
                    // An outing made from photos has no checklist to be on or off: only what is confirmed and what waits.
                    let made = outing.fromPhotos != nil
                    // What a search names stands first and apart, whichever list it would be in.
                    let sought = outings.searchedRows(review.rows, of: outing), plain = { (rows: [OutingSpeciesRow]) in rows.filter { !sought.contains($0.id) } }
                    let named = review.rows.filter { sought.contains($0.id) }, namedCards = keep(named.filter { $0.status != .listOnly }), namedLines = made || filtering ? [] : named.filter { $0.status == .listOnly }
                    let photoOnly = keep(plain(review.rows(.photoOnly).filter { !$0.openGroups.isEmpty })), listOnly = made ? [] : plain(review.rows(.listOnly))
                    // On another checklist of that day at that place: photographed all the same, and nothing to add on eBird.
                    let nearby = made ? [] : review.missingFromChecklist.filter { $0.openGroups.isEmpty && outings.isListedNearby($0, outing) }, missed = review.missingFromChecklist.filter { row in !nearby.contains(row) }
                    let both = keep(plain(review.rows(.both) + nearby + (made ? review.rows(.photoOnly).filter { $0.openGroups.isEmpty } : [])))
                    // The star filter stands at the right of the first list of species with photos. With none, it has a line of its own over the
                    // photos no species was found for, or to take back what it hides, and is left out when there is nothing to filter.
                    let toNote = outings.checklistKind == .gaps
                    let filterOn = !outings.photos.isEmpty ? (!namedCards.isEmpty ? 0 : !photoOnly.isEmpty ? 1 : !both.isEmpty ? 2 : 3) : -1
                    if !namedCards.isEmpty || !namedLines.isEmpty { matches(namedCards, namedLines, filter: filterOn == 0) }
                    // What the filter for eBird is about stands before the rest, right under the steps when nothing is searched for.
                    if toNote, !filtering, !made, !missed.isEmpty { missing(missed) }
                    // Not before the first of them were looked at: until then nothing is known of any.
                    let looked = !outings.photos.isEmpty && review.pending < outings.photos.count || !outings.openWorks.isEmpty && outings.unreadCount < outings.openWorks.count || review.decidedCount > 0
                    if filterOn == 3, filtering || looked && !(review.undecided.isEmpty && review.notBirds.isEmpty) { HStack { Spacer(); starFilter } }
                    if !photoOnly.isEmpty { section(made ? L("待确认物种") : L("清单外物种"), made ? L("\(photoOnly.count) 种") : OutingText.species(photoOnly), photoOnly, filter: filterOn == 1, built: builtCards - namedCards.count) }
                    if !toNote, !filtering, !made, !missed.isEmpty { missing(missed) }
                    if !both.isEmpty { section(filtering ? L("有 \(outings.filterTitle) 照片的物种") : L("已拍物种"), OutingText.species(both), both, filter: filterOn == 2, built: builtCards - namedCards.count - photoOnly.count) }
                    if !filtering, !listOnly.isEmpty { unphotographed(listOnly, identified: !outings.photos.isEmpty && review.pending < outings.photos.count || !review.loneWorks.isEmpty) }
                    if looked {
                        let undecided = outings.filtered(review.undecided), notBirds = outings.filtered(review.notBirds)
                        if !undecided.isEmpty { groupSection(L("物种未定"), undecided, id: "undecided") }
                        if !notBirds.isEmpty { groupSection(L("疑似非鸟"), notBirds, id: "notbirds", foldsWhenDone: true) }
                    }
                    if filtering, outings.outingGroups.isEmpty { Text(L("本次出行尚无 \(outings.filterTitle) 的照片。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft) }
                }
            }
            .atlasPagePadding().frame(maxWidth: .infinity, alignment: .topLeading)
        }
        // Measure the viewport, not the content: content sized from its own width would feed back into itself.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            given.value = width; given.readings += 1
            // The first is the split view's own; the next is the page's.
            if settled || given.readings > 1 || Self.lastColumns == nil { fit(width) }
        }
        .transaction { if !settled { $0.disablesAnimations = true } }
        .task {
            // Building the page can hold the main thread longer than any one wait: the width counts once two readings agree.
            var seen: CGFloat?, agreed = 0
            while !Task.isCancelled, agreed < 2 {
                try? await Task.sleep(for: .milliseconds(100))
                agreed = given.value != nil && given.value == seen ? agreed + 1 : 0; seen = given.value
            }
            guard !Task.isCancelled else { return }
            if let width = given.value { fit(width) }
            settled = true
        }
        .accessibilityIdentifier("outings.detail")
        // Opened from the filter for eBird, an outing without a checklist shows at once what to enter there, until it is left alone.
        .onChange(of: outings.checklistKind == .gaps && outing.fromPhotos != nil && outings.gaps.item(outing.id) != nil, initial: true) { _, notes in if notes { notesOnEBird = true } else if outings.checklistKind == .gaps { notesOnEBird = false } }
        .sheet(item: $coverSubject) { subject in if let model { CoverEditor(subject: subject).environmentObject(model) } }
        .task(id: outings.review != nil) {
            // The rest of the cards, a row a frame once the first are on screen.
            while !Task.isCancelled, let review = outings.review {
                let total = review.rows(.photoOnly).count + review.rows(.both).count
                guard builtCards < total else { builtCards = .max; return }
                try? await Task.sleep(for: .milliseconds(16))
                builtCards += columns
            }
        }
        .task(id: "\(names.preference.rawValue)|\(outings.review != nil)") { if outings.review != nil { await outings.loadNames(names.preference.language()) } }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            OutingBanner(outings: outings, outing: outing, names: names) {
                notesOnEBird = true
                // With photos still to name the list would be short: it says so first, and eBird is one more click.
                if unnamedPhotos == 0 { NSWorkspace.shared.open(EBirdNote.page) }
            } chooseCover: { automatic in
                let works = Array(outings.review?.workIDs ?? []).sorted { $0.uuidString < $1.uuidString } + (outings.review?.loneWorks.map(\.photoID) ?? [])
                openCover(L("横幅照片"), slot: OutingsModel.bannerSlot, shown: outings.covers[OutingsModel.bannerSlot], shape: 803.0 / 250, works: works, originals: outings.photos, automatic: automatic)
            }
            if outings.hasNoPhotos { eBirdNote }
        }
    }
    /// Under the steps, or under the banner when there are none.
    private var eBirdNote: some View {
        AtlasDrawer(open: notesOnEBird, gap: AtlasStyle.Spacing.section) {
            if let note = EBirdNote(outing, names: names) { EBirdNoteCard(note: note, unnamed: unnamedPhotos) { notesOnEBird = false } }
        }
    }

    /// Its photos and its checklist are hours apart. It closes with what it said while that is put right or left be.
    private var clockNote: some View {
        AtlasDrawer(open: outings.clocks.mismatch != nil, gap: AtlasStyle.Spacing.small) {
            if let found = outings.clocks.mismatch ?? told, let model {
                ClockMismatchNote(found: found, model: model) { shift in
                    Task { await outings.correctClocks(Set(found.cameras.map(\.id)), by: shift, undoManager: undoManager) }
                } ignore: { Task { await outings.ignoreMismatch(of: outing.id, undoManager: undoManager) } }
            }
        }
        .onChange(of: outings.clocks.mismatch, initial: true) { _, found in if let found { told = found } }
    }

    // MARK: Steps — automatic processing → species → picking → works

    /// One step of the four: its short line, the longer one shown on hover, whether it is done, and what can be done now.
    private struct StepLine {
        let title: String
        let text: String
        /// Once done, on a page without room for its numbers.
        var brief: String? = nil
        let detail: String
        let complete: Bool
        /// The outing is done without it (once every photo is identified): offered, but it waits for no one.
        var optional = false
        let action: StepAction?
    }
    private struct StepAction {
        let title: String
        var hint = ""
        var disabled = false
        /// Leads to another page: the desk, 照片 or 整理.
        var leads = false
        /// Waits for the person; pausing what already runs does not.
        var waits = true
        let identifier: String
        let run: () -> Void
    }

    /// The four steps as they stand. The first one's count follows the photo being read or rated (the stored readings it is
    /// otherwise counted from are saved a hundred at a time).
    /// A finished photo without its original is identified like one and counts as one more photo; with no originals at all there
    /// is nothing to pick, and once the photos were looked at nothing to process: those steps are left out.
    private var stepLines: [StepLine] {
        let originals = outings.photos.count, total = originals + outings.loneWorks.count, decided = outings.review?.decidedCount ?? 0
        let (through, readable) = outings.processedCount
        let works = outings.review?.workCount ?? 0, pick = outings.pickProgress
        let open = outings.openGroups
        let processed = readable > 0 && through >= readable && outings.starsPending == 0
        let processing: StepAction? = {
            if outings.modelMessage != nil { return StepAction(title: L("选择模型"), identifier: "outings.process.model") { Task { await outings.chooseModel() } } }
            if outings.isProcessing { return StepAction(title: L("暂停处理"), waits: false, identifier: "outings.process.pause") { outings.pauseProcessing() } }
            if processed { return rescan }
            // Nothing to look at until the folder is back; the note above says what brings it back.
            if outings.missing.contains(where: \.holdsOriginals) { return nil }
            guard readable > 0 else { return nil }
            return StepAction(title: outings.processingPaused || outings.unreadCount < readable ? L("继续处理") : L("开始处理"), disabled: outings.isWorking,
                              identifier: "outings.process.resume") { outings.resumeProcessing() }
        }()
        let species: StepAction? = {
            if !open.isEmpty { return StepAction(title: L("继续鉴定"), leads: true, identifier: "outings.desk.continue") { outings.openDesk(L("待鉴定"), groups: open) } }
            guard let review = outings.review, originals > 0 else { return nil }
            return StepAction(title: L("查看鉴定"), leads: true, identifier: "outings.desk.all") { outings.openDesk(L("待鉴定"), reach: .outing, groups: review.rows.flatMap(\.groups) + review.notBirds) }
        }()
        let picking: StepAction? = originals == 0 ? nil
            : StepAction(title: pick.looked == 0 ? L("开始选片") : pick.looked < pick.total ? L("继续选片") : pick.picked > 0 ? L("查看留用") : L("查看照片"), leads: true, identifier: "outings.pick.all") { outings.startPicking() }
        let workAction = works > 0
            ? StepAction(title: L("查看成片"), leads: true, identifier: "outings.works.show") { Task { await model?.showPhotos((outings.review?.workIDs ?? []).union(outings.loneWorks.map(\.photoID)), title: whose) } }
            : StepAction(title: L("添加成片"), identifier: "outings.works.import") { Task { await model?.chooseWorksToAdd() } }
        let identifying = StepLine(title: L("物种鉴定"), text: L("鉴定 \(decided) / \(total)"), brief: L("已鉴定"), detail: speciesDetail(open: open.reduce(0) { $0 + $1.photos.count }, total: total),
                                   complete: total > 0 && decided >= total, action: species)
        let finished = StepLine(title: L("成片"), text: L("成片 \(works) 张"), detail: worksDetail(works), complete: works > 0, optional: true, action: workAction)
        let automatic = StepLine(title: L("自动处理"), text: processed ? L("自动处理", as: "done") : outings.measuringStars ? L("评星 \(through) / \(readable)") : L("自动处理 \(through) / \(readable)"),
                                 detail: processingDetail, complete: processed, action: processing)
        if originals == 0 { return processed || readable == 0 ? [identifying, finished] : [automatic, identifying, finished] }
        return [
            automatic,
            identifying,
            StepLine(title: L("选片"), text: pick.total > 0 ? L("选片 \(pick.looked) / \(pick.total) 组") : L("选片"), brief: L("已选片"),
                     detail: pick.total > 0 ? L("留用 \(pick.picked) 张 · 已查看 \(pick.looked) / \(pick.total) 组") : noPhotos,
                     complete: pick.total > 0 && pick.looked >= pick.total, optional: true, action: picking),
            finished,
        ]
    }
    /// What the photos page says it shows of this outing alone: "2026年12月2日 · 上野恩賜公園".
    private var whose: String { OutingText.when(outing, sharesDay: outings.sharesDay(outing)) + " · " + shortPlaceName(outing.placeName) }
    private var rescan: StepAction {
        StepAction(title: L("重新扫描"), hint: L("检查新增或删除的原片；已有的鉴定结果和星级不变"), disabled: outings.isWorking, identifier: "outings.process.rescan") { outings.rescan() }
    }

    /// The four steps in one strip on a card (2026-12-12, in place of four cards): a blue tick for each step done, the
    /// step to do now in semibold with its button at the right end (in plain colours once only picking and finished photos
    /// are left: the outing is done), and every step's action, the folder choice and where
    /// the originals come from under "···". A step's longer line ("待鉴定 282 张") shows on hover.
    private var steps: some View {
        let lines = stepLines
        let current = lines.firstIndex { !$0.complete }
        return HStack(spacing: 12) {
            // On a narrow page the steps already done give up their numbers, then all but their tick, and on the narrowest those after the
            // one to do now are left to "···": in English the strip was wider than the page and cut its right side off.
            ViewThatFits(in: .horizontal) {
                stepLabels(lines, current: current, done: .whole)
                stepLabels(lines, current: current, done: .brief)
                stepLabels(lines, current: current, done: .tick)
                stepLabels(lines, current: current, done: .tick, later: false)
            }
            Spacer(minLength: 0)
            if let current, let action = lines[current].action {
                Button(action.title, action: action.run).buttonStyle(AtlasTintedButtonStyle(role: action.waits && !lines[current].optional ? .pending : .plain, symbol: action.leads ? "arrow.right" : nil)).fixedSize()
                    .disabled(action.disabled).atlasTooltip(action.hint).accessibilityIdentifier(action.identifier)
            }
            // Originals put in the folder later are looked for from here when there are none yet.
            // 添加照片… takes finished photos too: beside it 添加成片 would only ask which is which.
            OutingStepsMenu(actions: (lines.compactMap(\.action).filter { $0.identifier != "outings.works.import" } + (outings.photos.isEmpty && outings.originalsRoot != nil ? [rescan] : [])).map { OutingStepsMenuAction(title: $0.title, disabled: $0.disabled, run: $0.run) }, sources: sourceLines, addPhotos: addPhotos, chooseFolders: { Task { await outings.chooseFolders() } },
                            foldersDisabled: outings.isWorking, cameras: outings.clocks.cameras, model: model, made: model?.usesEBird == false ? outing.fromPhotos : nil) { camera, shift in
                Task { await outings.correctClocks([camera.id], by: shift, undoManager: undoManager) }
            }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.steps")
    }
    private enum DoneStep { case whole, brief, tick }
    private func stepLabels(_ lines: [StepLine], current: Int?, done: DoneStep, later: Bool = true) -> some View {
        HStack(spacing: done == .whole ? 22 : done == .brief ? 18 : 14) {
            // A tick without its words after the step to do now would read as that step's own.
            ForEach(Array(lines.enumerated()).filter { ($0.element.complete ? done != .tick || $0.offset < current ?? lines.count : later) || $0.offset == current }, id: \.offset) { index, line in
                HStack(spacing: 5) {
                    if line.complete { AtlasIcon(symbol: "checkmark.circle", size: 15).foregroundStyle(AtlasStyle.Palette.blue) }
                    if !(done == .tick && line.complete) {
                        Text(done == .brief && line.complete ? line.brief ?? line.text : line.text).font(AtlasStyle.Scale.body.weight(index == current && !line.optional ? .semibold : .regular))
                            .foregroundStyle(AtlasStyle.Palette.ink).monospacedDigit().lineLimit(1)
                    }
                }
                .fixedSize().contentShape(.rect)
                .atlasTooltip(done != .whole && line.complete ? line.title + L("：") + line.detail : line.detail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.title + L("，") + line.text + L("，") + line.detail + (line.complete ? L("，已完成") : ""))
            }
        }
    }
    /// Where this outing's originals come from, said in the "···" menu while nothing about them needs attention.
    private var sourceLines: [String] {
        guard !outings.photos.isEmpty else { return [] }
        var lines = [L("原片 \(outings.photos.count) 张 · ") + (outings.outingFolders.isEmpty ? L("自动归入") : L("来自指定文件夹"))]
        if let region = outings.region { lines.append(L("候选按 eBird \(OutingRegions.name(code: region.code))名录排序（\(region.local.count) 种）")) }
        return lines
    }
    /// The originals' own block shows only when there is something to see or do there: folders chosen for this outing, or a
    /// message (model, region list, photos it cannot place).
    private var originalsNeedShowing: Bool {
        !outings.outingFolders.isEmpty || outings.modelMessage != nil && !outings.photos.isEmpty || outings.regionMessage != nil
            || nearbyUnplaced > 0 || byHand > 0
    }
    /// What a step says when the outing has no originals to work on.
    private var noPhotos: String {
        if outings.originalsRoot == nil, outings.outingFolders.isEmpty { return L("尚未设置原片文件夹") }
        if let folder = outings.missing.first(where: \.holdsOriginals) { return folder.title }
        if outings.readingStopped { return L("原片读取未完成") }
        return outings.readingDetail || outings.work != nil ? L("正在读取原片…") : L("原片文件夹中没有本次出行的照片")
    }
    /// The one thing that helps with what is said of the region's list.
    @ViewBuilder private var regionButton: some View {
        switch outings.regionHelp {
        case .none: EmptyView()
        case .key: Button(L("填写密钥")) { openSettings(.outings) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
        case .settings: Button(L("打开设置")) { openSettings(.taxonomy) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
        case .retry: Button(L("重试")) { outings.retryRegion() }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.clockwise"))
        }
    }
    /// How far the reading of the originals has got, once it is known.
    private var readingText: String {
        let count = outings.isProcessing ? 0 : outings.work?.done ?? 0
        return count > 0 ? L("正在读取原片 · 已读取 \(count) 张") : L("正在读取原片…")
    }
    /// What automatic processing is doing, or what it left.
    private var processingDetail: String {
        if outings.photos.isEmpty, outings.openWorks.isEmpty { return noPhotos }
        // The numbers are the card's own; reading the originals takes seconds and needs no button.
        if let work = outings.work { return outings.isProcessing ? work.title.replacingOccurrences(of: "…", with: "") : work.title }
        if outings.modelMessage != nil { return L("尚未安装识鸟模型") }
        if outings.processingPaused { return L("已暂停") }
        let left = outings.unreadCount + outings.starsPending
        if left > 0 { return outings.autoProcess ? L("剩余 \(left) 张待处理") : L("自动处理已关闭") }
        return L("自动评星 \(outings.autoStars.count) 张")
    }
    private func speciesDetail(open: Int, total: Int) -> String {
        if total == 0 { return noPhotos }
        return open > 0 ? L("待鉴定 \(open) 张") : L("已确认 \(outings.review?.confirmedSpeciesCount ?? 0) 种")
    }
    private func worksDetail(_ works: Int) -> String {
        guard works > 0 else { return L("存入成片文件夹的成片将自动归入") }
        let species = outings.review?.rows.filter { !$0.workIDs.isEmpty || !$0.loneWorkIDs.isEmpty }.count ?? 0
        return species > 0 ? L("涵盖 \(species) 种") : L("尚未对应物种")
    }
    // MARK: Originals folder and messages

    /// Photos of either kind that are here because a person said so.
    private var byHand: Int { outings.placedByHand.count + outings.worksByHand.count }
    /// Originals of this day, or the day before or after, that went to no outing: those of other days are not said here.
    private var nearbyUnplaced: Int { unplaced.person == outing.id.personID ? unplaced.found.count(near: outing.date) : 0 }

    /// A chosen folder as a small tag: its name and what it takes; the full path on hover, Finder on click, × to remove.
    private func folderChip(_ folder: OutingFolder) -> some View {
        HStack(spacing: 6) {
            Button { outings.reveal(folder) } label: {
                HStack(spacing: 5) {
                    AtlasIcon(symbol: "folder", size: 12)
                    Text.run([Text((folder.path as NSString).lastPathComponent), Text(folder.onlyOutingDate ? L("仅当天") : L("全部")).foregroundStyle(AtlasStyle.Palette.soft)], separator: " · ")
                        .lineLimit(1).truncationMode(.middle)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help(folder.path + L("（点按在 Finder 中显示）"))
            AtlasCloseButton(title: L("移除 \((folder.path as NSString).lastPathComponent)"), size: 18) { outings.removeFolder(folder) }.disabled(outings.isWorking)
                .atlasTooltip(L("移除此文件夹；全部移除后恢复自动归入")).accessibilityIdentifier("outings.folder.remove")
        }
        .padding(.leading, 8).padding(.trailing, 4).frame(height: 24)
        .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.thumbnail))
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.thumbnail).strokeBorder(AtlasStyle.Palette.ink.opacity(0.1), lineWidth: 0.5) }
        .atlasHover(radius: AtlasStyle.Radius.thumbnail)
    }
    private var chooseFoldersButton: some View {
        Button(L("指定文件夹…")) { Task { await outings.chooseFolders() } }.buttonStyle(AtlasTintedButtonStyle(symbol: "folder.badge.plus"))
            .disabled(outings.isWorking).atlasTooltip(Self.foldersHint).accessibilityIdentifier("outings.folder.choose")
    }
    /// In place of the steps while the outing's photos are read, as tall as they are, so nothing below moves when they come.
    private var readingLine: some View {
        Text(readingText).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
    /// An outing without a photo, whatever its checklist: one strip where the steps come once there are some, as tall as they are, with
    /// the one thing to do there. Looking again and the outing's own folders are in "···", as on theirs.
    private var photoless: some View {
        let noFolder = outings.originalsRoot == nil && outings.outingFolders.isEmpty, stopped = outings.readingStopped, again = rescan
        let reads = outings.readingDetail || outings.work != nil
        // The folder is read for the first time: nobody knows yet whether there are photos of it.
        let unknown = reads && !noFolder && outings.originalCounts.isEmpty
        let says: String = stopped ? L("原片读取未完成") : reads ? readingText : noFolder ? L("尚未设置原片文件夹") : L("本次出行尚无照片")
        let looks: [OutingStepsMenuAction] = stopped || noFolder ? [] : [OutingStepsMenuAction(title: again.title, disabled: again.disabled, run: again.run)]
        let adds: (() -> Void)? = stopped || unknown ? { addPhotos() } : nil
        return HStack(spacing: 8) {
            Text(says)
                .font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
            Spacer(minLength: 8)
            if stopped {
                Button(L("继续读取")) { outings.rescan() }.buttonStyle(AtlasTintedButtonStyle()).fixedSize().disabled(outings.isWorking).accessibilityIdentifier("outings.originals.rescan")
            } else if !unknown {
                if noFolder { Button(L("打开设置")) { openSettings(.people) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).fixedSize() }
                Button(L("添加照片")) { addPhotos() }.buttonStyle(AtlasTintedButtonStyle(role: .main)).fixedSize().disabled(model?.isBusy == true).accessibilityIdentifier("outings.photos.add")
            }
            OutingStepsMenu(actions: looks, sources: [Self.foldersHint], addPhotos: adds, chooseFolders: { Task { await outings.chooseFolders() } }, foldersDisabled: outings.isWorking, cameras: [], model: model) { _, _ in }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.photoless")
    }
    private static var foldersHint: String { L("照片存放在其他位置，或日期、位置无法匹配时使用；指定后仅读取这些文件夹") }
    private func addPhotos() { Task { await model?.choosePhotosToAdd() } }
    /// Where this outing's originals come from, in one line: automatic placement from the originals folder, or the
    /// folders chosen for it. Paths stay out of sight until hovered; the originals folder itself is set in Settings.
    private var originals: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Without a photo the strip above says so.
            if !outings.photos.isEmpty || !outings.outingFolders.isEmpty && !outings.hasNoPhotos { HStack(spacing: 8) {
                if outings.photos.isEmpty {
                    // Only finished photos, and none in the folders chosen for the outing.
                    Text(outings.readingStopped ? L("原片读取未完成") : outings.readingDetail || outings.work != nil ? readingText : L("本次出行尚无原片")).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                    Spacer(minLength: 8)
                    Button(outings.readingStopped ? L("继续读取") : L("重新扫描")) { outings.rescan() }.buttonStyle(AtlasTintedButtonStyle(symbol: outings.readingStopped ? nil : "arrow.clockwise"))
                        .disabled(outings.isWorking).atlasTooltip(L("检查新增或删除的原片；已有的鉴定结果和星级不变")).accessibilityIdentifier("outings.originals.rescan")
                } else {
                    Text(L("原片")).foregroundStyle(AtlasStyle.Palette.soft)
                    Text.run([Text(verbatim: L("\(outings.photos.count) 张")).font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.ink),
                              Text(outings.outingFolders.isEmpty ? L("自动归入") : L("来自指定文件夹"))], separator: " · ").foregroundStyle(AtlasStyle.Palette.soft)
                        .help(outings.outingFolders.isEmpty ? (outings.originalsRoot?.path ?? "") : "")
                    Spacer(minLength: 8)
                }
                chooseFoldersButton
            } }
            if !outings.outingFolders.isEmpty {
                AtlasWrap {
                    ForEach(outings.outingFolders, id: \.path) { folder in folderChip(folder) }
                }
            }
            if let message = outings.modelMessage { HStack { Text(message).foregroundStyle(AtlasStyle.Palette.soft); Button(L("选择模型文件夹")) { Task { await outings.chooseModel() } }.buttonStyle(AtlasTintedButtonStyle(symbol: "folder")) } }
            if let message = outings.regionMessage {
                HStack { Text(message).foregroundStyle(AtlasStyle.Palette.soft); regionButton }
            }
            if nearbyUnplaced > 0 {
                HStack(spacing: 8) {
                    Text(L("前后一天有 \(nearbyUnplaced) 张原片未归入出行")).foregroundStyle(AtlasStyle.Palette.amberText)
                    Button(L("查看")) { model?.openOrganize(.unplacedPhotos) }.buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).accessibilityIdentifier("outings.unplaced.show")
                }
            }
            if byHand > 0 {
                HStack(spacing: 8) {
                    Text(L("其中 \(byHand) 张为手动归入或补充过时间")).foregroundStyle(AtlasStyle.Palette.soft)
                    Button(L("恢复自动归入")) { Task { await outings.forgetPlaces(undoManager: undoManager) } }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.counterclockwise")).accessibilityIdentifier("outings.places.forget")
                }
            }
        }
        .font(AtlasStyle.Scale.supporting)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }

    // MARK: Star filter

    private func keep(_ rows: [OutingSpeciesRow]) -> [OutingSpeciesRow] {
        outings.filtering ? rows.filter { !outings.filtered($0.groups).isEmpty } : rows
    }

    /// -1 is "picked only"; 0 shows everything; 1–5 a minimum number of stars.
    private static var filterChoices: [(value: Int, title: String)] { [(0, L("全部")), (-1, L("已留用")), (1, "≥1★"), (3, "≥3★"), (4, "≥4★"), (5, "5★")] }
    private func isFilter(_ value: Int) -> Bool { value == -1 ? outings.onlyPicked : !outings.onlyPicked && outings.minimumStars == value }
    private func setFilter(_ value: Int) {
        if value == -1 { outings.onlyPicked = true; outings.minimumStars = 0 } else { outings.onlyPicked = false; outings.minimumStars = value }
    }

    /// Stars live in the .xmp beside each RAW; the filter narrows this whole page and the picking queues opened from it.
    /// A small menu at the right of the species' title: "星级：全部", blue while it narrows the page.
    private var starFilter: some View {
        let rated = outings.photos.filter { (outings.rating(of: $0) ?? 0) > 0 }.count
        let picked = outings.photos.filter { outings.flag(of: $0) == .picked }.count
        let title = Self.filterChoices.first { isFilter($0.value) }?.title ?? L("全部")
        return OutingStarFilterMenu(title: title, changed: outings.filtering, note: L("已评 \(rated) 张 · 留用 \(picked) 张"),
                                    choices: Self.filterChoices.map { ($0.title, isFilter($0.value), { [value = $0.value] in setFilter(value) }) })
            .accessibilityIdentifier("outings.stars")
    }

    // MARK: Species

    private func sectionTitle(_ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(AtlasStyle.Scale.section)
            Text(subtitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
        }
    }

    /// The birds the toolbar's search names, first under the steps: cards for those with photos, then the checklist's lines for the others.
    private func matches(_ cards: [OutingSpeciesRow], _ lines: [OutingSpeciesRow], filter: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                sectionTitle(L("匹配的物种"), OutingText.listed(cards + lines))
                if filter { Spacer(minLength: 8); starFilter }
            }
            if !cards.isEmpty { cardRows(cards.prefix(max(0, builtCards))) }
            if !lines.isEmpty { listRows(lines).padding(.top, cards.isEmpty ? -2 : 8) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.matches")
    }

    private func section(_ title: String, _ subtitle: String, _ all: [OutingSpeciesRow], filter: Bool = false, built: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                sectionTitle(title, subtitle)
                if filter { Spacer(minLength: 8); starFilter }
            }
            cardRows(all.prefix(max(0, built)))
        }
    }
    /// As many 160 pt cards as fit, two to five; an opened species shows its bursts across the full width under its row.
    private func cardRows(_ all: ArraySlice<OutingSpeciesRow>) -> some View {
        let rows = Array(all)
        let chunks = stride(from: 0, to: rows.count, by: columns).map { Array(rows[$0..<min($0 + columns, rows.count)]) }
        // The rows' distance is part of each row and drawer: a closed drawer leaves none.
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(chunks, id: \.first!.id) { chunk in
                HStack(alignment: .top, spacing: AtlasStyle.cardGap) {
                    ForEach(chunk) { row in if row.hasOnlyWorks { workCard(row) } else { speciesCard(row) } }
                    ForEach(0..<(columns - chunk.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .padding(.top, chunk.first?.id == rows.first?.id ? 0 : 24)
                ForEach(chunk) { row in AtlasDrawer(open: expanded.contains(row.id), gap: 24) { opened(confirming?.id == row.id ? confirming ?? row : row) } }
            }
        }
    }

    private func name(_ row: OutingSpeciesRow) -> (primary: String, scientific: String) {
        if let species = row.species { return (names.species(species), species.scientificName) }
        if let label = row.label { return (names.label(label), label.scientificName) }
        return (row.decidedTaxon.map { names.taxon($0) } ?? L("未知"), row.decidedTaxon?.scientificName ?? "")
    }
    /// The second name chosen in 设置, from the species' library names (the model's English name for a species the
    /// library does not have yet); nil when it is off, missing or the same as the first.
    private func secondName(_ row: OutingSpeciesRow, primary: String? = nil) -> String? {
        let primary = primary ?? name(row).primary
        if let fields = row.species?.taxon ?? row.decidedTaxon {
            return secondPreference.name(fields, primary: primary) { $0 == .english ? row.label?.englishName : nil }
        }
        guard secondPreference == .english, let english = row.label?.englishName, english != primary else { return nil }
        return english
    }
    /// The line under a name: the second name, then the italic scientific name (quieter when both show) unless turned off.
    private func subline(_ row: OutingSpeciesRow, trailing: String? = nil, names given: (primary: String, scientific: String)? = nil) -> Text? {
        let names = given ?? name(row)
        let second = secondName(row, primary: names.primary), scientific = showScientific ? names.scientific : ""
        var parts: [Text] = []
        if let second { parts.append(AtlasTypesetting.text(second).foregroundColor(AtlasStyle.Palette.soft)) }
        if !scientific.isEmpty { parts.append(AtlasTypesetting.text(scientific).italic().foregroundColor(second == nil ? AtlasStyle.Palette.soft : AtlasStyle.Palette.faint)) }
        if let trailing { parts.append(Text(trailing).foregroundColor(AtlasStyle.Palette.soft)) }
        return parts.isEmpty ? nil : Text.run(parts, separator: "  ")
    }
    private func suggestionText(_ suggestion: BirdCandidate) -> String {
        guard suggestion.score >= 0.05 else { return L("无可靠候选") }
        let title = outings.review?.rows.first { $0.label?.index == suggestion.label.index }.map { name($0).primary } ?? names.label(suggestion.label)
        return "\(title) \(Int((suggestion.score * 100).rounded()))%"
    }
    private func choice(_ row: OutingSpeciesRow) -> OriginalChoice? { row.species?.taxonID.map { .taxon($0) } ?? row.label.map { .label($0) } }
    private func toggle(_ id: String) {
        if expanded.remove(id) == nil { expanded.insert(id) }
    }
    /// Confirms every burst of a species that still waits. They carry their checks from the click on, and once that is saved
    /// they fold away by themselves, as a click on the card's pill folds them: with dozens of species, folding each by hand
    /// doubled the clicks. The outing is read again behind that, which takes about a second.
    private func confirmAll(_ row: OutingSpeciesRow, _ choice: OriginalChoice, title: String) {
        guard !outings.deciding else { return }
        undoable = !outings.undoStack.isEmpty; confirming = row; acted = row.id
        Task {
            await outings.decide(row.openGroups.flatMap(\.photos), choice: choice, title: title) { expanded.remove(row.id) }
            // Not before the drawer is closed: its bursts would change places in sight.
            if !expanded.contains(row.id) { try? await Task.sleep(for: .seconds(AtlasStyle.Motion.unfold + 0.05)) }
            if confirming?.id == row.id { confirming = nil }
        }
    }
    private func firstOpen(_ groups: [OriginalGroup]) -> Int { groups.firstIndex { $0.decision == nil } ?? 0 }
    /// A card's two lines of words. The species has the first to itself; how far confirming it has got ("待确认", "已确认 5 / 8"),
    /// or the circled check the burst thumbnails use for a confirmed burst, ends the second, where the scientific name gives way.
    private func cardWords(_ row: OutingSpeciesRow, _ names: (primary: String, scientific: String), confirmed: (long: String, short: String)?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            CardName(name: AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.cardTitle), full: names.primary)
            // On a narrow card "已确认" goes first, the numbers stay.
            ViewThatFits(in: .horizontal) {
                cardStatus(row, names, confirmed: confirmed?.long, whole: true)
                cardStatus(row, names, confirmed: confirmed?.short, whole: false)
            }
        }
    }
    private func cardStatus(_ row: OutingSpeciesRow, _ names: (primary: String, scientific: String), confirmed: String?, whole: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let line = subline(row, names: names) { line.font(AtlasStyle.Scale.supporting).lineLimit(1).fixedSize(horizontal: whole, vertical: false) }
            Spacer(minLength: 4)
            Group { if let confirmed { Text(confirmed).fixedSize() } else { AtlasIcon(symbol: "checkmark.circle", size: 15).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 } } }
                .font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit()
                .foregroundStyle(confirmed == nil ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
                .accessibilityLabel(row.hasOnlyWorks ? L("已确认") : L("已确认 \(row.namedCount) 张，共 \(row.pictureCount) 张"))
        }
        // As tall with the check as with words, or the lines of neighbouring cards stood 3 points apart.
        .frame(height: 16)
    }
    /// The whole species goes to the desk: it starts on the first burst still to confirm, or in picking once all are confirmed.
    /// The desk's own switch moves between confirming and picking over the same bursts.
    private func openCard(_ row: OutingSpeciesRow, _ title: String, _ groups: [OriginalGroup]) {
        let open = groups.contains { $0.decision == nil }
        // Finished photos are not picked from: with nothing else here, what they were named is looked at.
        let picks = open ? [] : groups.filter { !$0.isWork }
        outings.openDesk(title, namesSpecies: true, groups: picks.isEmpty ? groups : picks, at: open ? firstOpen(groups) : 0, mode: picks.isEmpty ? .identify : .pick)
    }
    static func columns(for width: CGFloat) -> Int { min(5, max(2, Int((width + AtlasStyle.cardGap) / (160 + AtlasStyle.cardGap)))) }
    /// Burst thumbnails: two per species column, with the same gap, so their edges meet the cards' edges.
    private var thumbnailColumns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: AtlasStyle.cardGap, alignment: .top), count: columns * 2) }

    /// One large frame, two more bursts beside it, and how many photos remain — the photos are the card.
    /// Frames are cut around the bird the identifier found, so distant birds still read at card size.
    /// One square photo cut around the bird, with the photo count on it; names, counts and status below.
    private func speciesCard(_ row: OutingSpeciesRow) -> some View {
        let names = name(row), groups = outings.filtered(row.groups)
        let openPhotos = row.openGroups.reduce(0) { $0 + $1.photos.count }, shownPhotos = groups.reduce(0) { $0 + $1.photos.count }
        let rare = row.status == .photoOnly && row.groups.contains(where: { ($0.suggestion?.regionWeight ?? 1) < 1 })
        let fraction = row.pictureCount > 0 ? Double(row.namedCount) / Double(row.pictureCount) : 0
        return VStack(alignment: .leading, spacing: 8) {
            Button { openCard(row, names.primary, groups) } label: {
                Group {
                    // A finished work shows the species best; originals cut around the bird stand in until there is one.
                    if !outings.filtering, let chosen = chosenCover(row) { cover(chosen) }
                    else if !outings.filtering, let work = row.workIDs.first {
                        Color.clear.overlay { StoredPhotoImage(photoID: work, fill: true, targetPixelSize: 1024, focus: .card).allowsHitTesting(false) }.clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    } else if let first = groups.first {
                        OriginalImageView(outings: outings, photo: first.cover, region: first.coverRegion, pixels: 520, radius: AtlasStyle.Radius.card)
                    } else { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).fill(AtlasStyle.Palette.raised) }
                }
                .aspectRatio(1, contentMode: .fit)
                // A species the search found: a blue edge, as a selected photo has.
                .overlay {
                }
                // Confirmation progress sits on the photo's bottom edge, like a video's; once every photo is confirmed
                // it is simply gone, and the text below never has to keep an empty line for it.
                .overlay(alignment: .bottom) {
                    if fraction < 1 {
                        Rectangle().fill(.black.opacity(0.45)).frame(height: 4)
                            // Scaled rather than measured: a GeometryReader on every card made each its own layout pass.
                            .overlay { Rectangle().fill(AtlasStyle.Palette.amber).scaleEffect(x: fraction, y: 1, anchor: .leading) }
                            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: fraction)
                    }
                }
                .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                // No stars here: the best of them all is seldom the photo shown, and on every other photo they are its own.
                .overlay(alignment: .bottomLeading) { AtlasPhotoTag { AtlasPhotoCount(count: row.pictureCount, shown: outings.filtering ? shownPhotos : nil) }.padding(.bottom, fraction < 1 ? 4 : 0) }
            }
            // A floating tooltip under the photo would sit on the name and the bursts button; say it inside the photo instead.
            .buttonStyle(AtlasPhotoButtonStyle(kind: .open))
            .coverButton(opens: (openPhotos > 0 ? L("鉴定") : L("选片"), openPhotos > 0 ? L("打开鉴定台") : L("打开选片台"), { openCard(row, names.primary, groups) })) { chooseCover(row, title: names.primary) }
            // Name and confirmed count; the same progress bar as the step cards (amber until every photo is confirmed);
            // the checklist count and the one action at the bottom.
            cardWords(row, names, confirmed: OutingText.confirmed(row.namedCount, of: row.pictureCount).map { ($0, OutingText.confirmed(row.namedCount, of: row.pictureCount, short: true) ?? $0) })
            // The checklist's count and the one button. The works' count and the best stars were dropped (2026-12-12): the
            // stars are on the photo already, the works in the steps' strip, and with them the button was squeezed to "1…".
            HStack(spacing: 6) {
                listed(row)
                if rare { Text(L("本地罕见")).foregroundStyle(AtlasStyle.Palette.amberText) }
                Spacer(minLength: 4)
                // Every burst of the species, and confirming them all at once, open under the row. Never squeezed: the
                // words on its left give way first.
                Button(L("\(groups.count + named(row).count) 组")) { toggle(row.id) }
                    .buttonStyle(AtlasTintedButtonStyle(symbol: expanded.contains(row.id) ? "chevron.up" : "chevron.down")).fixedSize()
                    .accessibilityLabel(expanded.contains(row.id) ? L("收起全部连拍") : L("展开全部连拍")).accessibilityIdentifier("outings.species." + row.id)
            }
            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button(L("鉴定")) { outings.openDesk(names.primary, namesSpecies: true, groups: groups, at: firstOpen(groups)) }
            if !row.originalGroups.isEmpty { Button(L("选片")) { outings.openDesk(names.primary, namesSpecies: true, groups: groups.filter { !$0.isWork }, mode: .pick) }.accessibilityIdentifier("outings.pick." + row.id) }
            Button(L("封面和裁切…")) { chooseCover(row, title: names.primary) }
            if !row.openGroups.isEmpty, let choice = choice(row) {
                let photos = row.openGroups.flatMap(\.photos)
                Button(L("确认此 \(photos.count) 张均为\(names.primary)")) { confirmAll(row, choice, title: names.primary) }.disabled(outings.deciding)
            }
            if !outings.undoStack.isEmpty { Button(L("撤销上一次鉴定")) { Task { await outings.undoDecision() } }.disabled(outings.deciding) }
            Divider()
            Button(expanded.contains(row.id) ? L("收起全部连拍") : L("展开全部连拍")) { toggle(row.id) }
            if let cover = groups.first?.cover { Button(L("在 Finder 中显示")) { outings.reveal(cover) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("\(names.primary)，清单 \(row.species?.countText ?? L("没有"))，照片 \(row.pictureCount) 张"))
    }

    /// When a species was noted, where an outing shows several checklists: "08:46", "08:51、09:31", or the first of more.
    private func listTimes(_ row: OutingSpeciesRow) -> String? { row.species.flatMap { OutingText.times(outing.times(of: $0), of: $0.listedOn.count) } }
    /// What the checklist says of a species; an outing made from photos has none.
    @ViewBuilder private func listed(_ row: OutingSpeciesRow) -> some View {
        if outing.fromPhotos == nil {
            if row.species == nil, outings.isListedNearby(row, outing) { Text(L("另一份清单")).atlasTooltip(L("记在当天同一地点的另一份清单中")) }
            else {
                let count = row.species.map { $0.isUncounted ? L("清单未计数") : L("清单 \($0.countText) 只") } ?? L("未列入清单")
                if let times = listTimes(row) {
                    // A narrow card writes it as the rows of birds without a photo do, so the last time is not cut.
                    ViewThatFits(in: .horizontal) { Text(count + " · " + times); Text(times + " · " + (row.species?.countText ?? "—")) }.monospacedDigit()
                } else { Text(count).monospacedDigit() }
            }
        }
    }
    /// The picture chosen for this species, while it is still among its own: one named as another bird since is not shown for it.
    private func chosenCover(_ row: OutingSpeciesRow) -> OutingsModel.Cover? {
        guard let chosen = outings.covers[OutingsModel.coverSlot(row)] else { return nil }
        switch chosen {
        case .work(let id, _): return row.workIDs.contains(id) || row.loneWorkIDs.contains(id) || row.groups.contains { $0.photos.contains { $0.workID == id } } ? chosen : nil
        case .original(let photo, _): return row.groups.contains { $0.photos.contains { $0.id == photo.id } } ? chosen : nil
        }
    }
    /// A picture chosen by hand, cut as chosen or around its bird.
    @ViewBuilder private func cover(_ chosen: OutingsModel.Cover) -> some View {
        switch chosen {
        case .work(let id, let crop):
            Color.clear.overlay { StoredPhotoImage(photoID: id, fill: true, targetPixelSize: 1024, focus: .card, crop: crop).allowsHitTesting(false) }.clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        case .original(let photo, let crop):
            OriginalImageView(outings: outings, photo: photo, region: outings.review?.identifications[photo.id]?.region, crop: crop, pixels: 520, radius: AtlasStyle.Radius.card)
        }
    }
    private func chooseCover(_ row: OutingSpeciesRow, title: String) {
        openCover(L("\(title)的封面"), slot: OutingsModel.coverSlot(row), shown: chosenCover(row), works: row.workIDs + row.loneWorkIDs + row.groups.flatMap(\.photos).compactMap(\.workID), originals: row.originalGroups.flatMap(\.photos),
                  automatic: (row.workIDs.first ?? (row.groups.isEmpty ? row.loneWorkIDs.first : nil)).map { .work($0) } ?? row.groups.first.map { group in group.cover.workID.map { .work($0) } ?? .original(OriginalNoteKey(group.cover).text) })
    }
    private func openCover(_ title: String, slot: String, shown: OutingsModel.Cover?, shape: CGFloat = 1, works: [UUID], originals: [OriginalPhoto], automatic: CoverChoice.Picture?) {
        let outing = outing, outings = outings
        let current: CoverChoice? = switch shown { case .work(let id, let crop): CoverChoice(picture: .work(id), crop: crop); case .original(let photo, let crop): CoverChoice(picture: .original(OriginalNoteKey(photo).text), crop: crop); case nil: nil }
        coverSubject = CoverEditor.Subject(title: title, subtitle: L("仅用于本次出行"), shape: shape, previews: [shape > 1.5 ? CGSize(width: 300, height: (300 / shape).rounded()) : CGSize(width: 112, height: 112)],
                                           works: works, originals: originals.compactMap { photo in outings.url(photo).map { CoverEditor.Original(key: OriginalNoteKey(photo).text, url: $0) } },
                                           current: current, isChosen: outings.coverChoices[slot] != nil, automatic: automatic, ownCut: { key in
            guard let photo = originals.first(where: { OriginalNoteKey($0).text == key }), let reading = outings.review?.identifications[photo.id], reading.imageSize.width > 0, reading.imageSize.height > 0 else { return nil }
            let size = CGSize(width: reading.imageSize.width, height: reading.imageSize.height)
            if shape > 1.5 { return await outings.bannerSubject(photo).map { CoverCrop(PhotoSubjectCache.crop($0, size: size, aspect: shape, focus: .banner), in: size).rect } }
            return await outings.cardRegion(photo, area: reading.region).map { CoverCrop(CoverCrop($0.intersection(CGRect(origin: .zero, size: size)), in: size).cut(size, aspect: 1), in: size).rect }
        }) { choice, _ in await outings.setCover(choice, slot: slot, of: outing) }
    }
    /// A species only finished photos show, on the same card: its count says 成片, and a click looks at them large. There is
    /// nothing to confirm or to pick.
    private func workCard(_ row: OutingSpeciesRow) -> some View {
        let names = name(row), view = { view(row) }
        return VStack(alignment: .leading, spacing: 8) {
            Button(action: view) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let chosen = chosenCover(row) { cover(chosen) }
                        else if let first = row.loneWorkIDs.first { StoredPhotoImage(photoID: first, fill: true, targetPixelSize: 1024, focus: .card).allowsHitTesting(false) }
                    }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .overlay(alignment: .bottomLeading) { AtlasPhotoTag { AtlasPhotoCount(count: row.loneWorkIDs.count) } }
            }
            .buttonStyle(AtlasPhotoButtonStyle(kind: .open))
            .coverButton(opens: (L("查看"), L("查看大图"), view)) { chooseCover(row, title: names.primary) }
            cardWords(row, names, confirmed: nil)
            HStack(spacing: 6) {
                listed(row)
                Spacer(minLength: 4)
                Button(L("查看"), action: view).buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).fixedSize()
                    .accessibilityLabel(L("查看大图")).accessibilityIdentifier("outings.works." + row.id)
            }
            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button(L("查看大图"), action: view)
            Button(L("封面和裁切…")) { chooseCover(row, title: names.primary) }
            Button(L("在照片中查看")) { Task { await model?.showPhotos(Set(row.loneWorkIDs), title: names.primary + " · " + whose) } }
            if let first = row.loneWorkIDs.first { Button(L("在 Finder 中显示")) { Task { await model?.revealPhoto(first) } } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("\(names.primary)，成片 \(row.loneWorkIDs.count) 张"))
    }
    /// The species' finished photos, then those of the cards after it: ← → go through all that have no original.
    private func view(_ row: OutingSpeciesRow) {
        guard let first = row.loneWorkIDs.first else { return }
        let ordered = (outings.review?.rows ?? []).flatMap(\.loneWorkIDs)
        Task { await model?.viewPhotos(ordered, at: first) }
    }

    /// The opened species: actions on its bursts and every burst as a thumbnail.
    private func opened(_ row: OutingSpeciesRow) -> some View {
        let names = name(row), closing = confirming?.id == row.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.cardTitle)
                Text(L("\(outings.filtered(row.groups).count + named(row).count) 组 · \(row.pictureCount) 张")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                if !row.openGroups.isEmpty, let choice = choice(row) {
                    let photos = row.openGroups.flatMap(\.photos)
                    Button(L("全部确认为\(names.primary)（\(photos.count) 张）")) { confirmAll(row, choice, title: names.primary) }
                        .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "checkmark.circle"))
                        .disabled(outings.deciding || confirming != nil).accessibilityIdentifier("outings.confirm." + row.id)
                }
                if closing ? undoable : !outings.undoStack.isEmpty { Button(L("撤销上一次")) { acted = row.id; Task { await outings.undoDecision() } }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.uturn.backward")).disabled(outings.deciding) }
                if acted == row.id, !closing, let message = outings.deskMessage { Text(message).foregroundStyle(AtlasStyle.Palette.soft) }
                if acted == row.id, let error = outings.deskError { Text(error).foregroundStyle(AtlasStyle.Palette.red) }
                // No close button: the card's own "N 组" pill folds the row, and a second way only repeated it.
                Spacer(minLength: 0)
            }.font(AtlasStyle.Scale.body)
            groupGrid(outings.filtered(row.groups), title: names.primary, namesSpecies: true, checked: closing, works: named(row))
        }
        .padding(.top, 4).padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
    }

    /// The species' finished photos without an original that have their name: among its bursts each by itself. The star filter is about originals.
    private func named(_ row: OutingSpeciesRow) -> [OutingWork] {
        outings.filtering || row.loneWorkIDs.isEmpty ? [] : outings.loneWorks.filter { row.loneWorkIDs.contains($0.photoID) }
    }
    /// Bursts as captioned thumbnails; `part` shows only those, but a click still opens the desk on all of them. `checked`:
    /// just confirmed, all of them.
    private func groupGrid(_ groups: [OriginalGroup], title: String, namesSpecies: Bool = false, part: Range<Int>? = nil, checked: Bool = false, works: [OutingWork] = []) -> some View {
        LazyVGrid(columns: thumbnailColumns, alignment: .leading, spacing: 20) {
            ForEach(Array(groups.enumerated())[(part ?? 0..<groups.count).clamped(to: 0..<groups.count)], id: \.element.id) { index, group in
                VStack(alignment: .leading, spacing: 6) {
                    Button { outings.openDesk(title, namesSpecies: namesSpecies, groups: groups, at: index) } label: {
                        OriginalImageView(outings: outings, photo: group.cover, region: group.coverRegion, pixels: 300, radius: AtlasStyle.Radius.thumbnail)
                            .aspectRatio(1, contentMode: .fit)
                            .atlasPhotoHover()
                            // Confirmed, how many (beside the file name it cut the name off), and the best stars among them:
                            // here one looks for the burst that has a good one.
                            .overlay(alignment: .bottomLeading) {
                                let confirmed = checked || group.decision != nil, stars = group.photos.compactMap { outings.rating(of: $0) }.max().flatMap { $0 == 0 ? nil : $0 }
                                if confirmed || group.photos.count > 1 || stars != nil {
                                    AtlasPhotoTag(on: AtlasStyle.Radius.thumbnail) {
                                        if confirmed { AtlasIcon(symbol: "checkmark.circle", size: 12) }
                                        if group.photos.count > 1 { AtlasPhotoCount(count: group.photos.count, pictured: false) }
                                        StarMark(value: stars)
                                    }
                                }
                            }
                    }.buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel(L("鉴定 \(group.cover.stem)") + (group.photos.count > 1 ? L("，") + L("\(group.photos.count) 张") : ""))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.cover.stem).lineLimit(1)
                        if let suggestion = group.suggestion { Text(suggestionText(suggestion)).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                    }.font(AtlasStyle.Scale.supporting)
                }
                .contextMenu { Button(L("在 Finder 中显示")) { outings.reveal(group.cover) } }
            }
            ForEach(works) { work in
                VStack(alignment: .leading, spacing: 6) {
                    Button { Task { await model?.viewPhotos(works.map(\.photoID), at: work.photoID) } } label: {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { StoredPhotoImage(photoID: work.photoID, fill: true, targetPixelSize: 300, focus: .card).allowsHitTesting(false) }
                            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.thumbnail)).contentShape(.rect).atlasPhotoHover()
                            .overlay(alignment: .bottomLeading) { AtlasPhotoTag(on: AtlasStyle.Radius.thumbnail) { AtlasIcon(symbol: "checkmark.circle", size: 12) } }
                    }.buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel(L("查看大图"))
                    Text(work.stem).font(AtlasStyle.Scale.supporting).lineLimit(1)
                }
                .contextMenu { Button(L("在 Finder 中显示")) { Task { await model?.revealPhoto(work.photoID) } } }
            }
        }
    }

    /// Confirmed in photos, absent from eBird. The person adds it there; this page never edits a checklist.
    private func missing(_ rows: [OutingSpeciesRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                sectionTitle(L("可在 eBird 补记"), L("照片已确认，清单未记录 · \(rows.count) 种"))
                Spacer(minLength: 8)
                if let gap = outings.gaps.item(outing.id) { GapMenu { Task { await outings.dismissGaps(gap.keys, undoManager: undoManager) } } }
            }
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    if let group = row.groups.first {
                        OriginalImageView(outings: outings, photo: group.cover, region: group.coverRegion, pixels: 120, radius: AtlasStyle.Radius.thumbnail).frame(width: 44, height: 44)
                    } else if let work = row.loneWorkIDs.first {
                        StoredPhotoImage(photoID: work, fill: true, targetPixelSize: 120, focus: .card).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: AtlasStyle.Radius.thumbnail))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        AtlasTypesetting.text(name(row).primary).font(AtlasStyle.Scale.body.weight(.medium))
                        (subline(row, trailing: L("\(row.decidedCount + row.loneWorkIDs.count) 张")) ?? Text(L("\(row.decidedCount + row.loneWorkIDs.count) 张"))).font(AtlasStyle.Scale.supporting).monospacedDigit().lineLimit(1)
                    }
                    AtlasStatusChip(L("清单外"), tone: .attention)
                    Spacer()
                    Button(L("查看照片")) { if row.groups.isEmpty { view(row) } else { outings.openDesk(name(row).primary, namesSpecies: true, groups: row.groups) } }
                        .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
                    ForEach(outing.checklists.prefix(1)) { list in
                        if let url = URL(string: "https://ebird.org/checklist/" + list.submissionID) {
                            Button(L("打开 eBird（\(list.submissionID)）")) { NSWorkspace.shared.open(url) }
                                .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.up.right"))
                        }
                    }
                }
                .font(AtlasStyle.Scale.supporting)
                .padding(.horizontal, 12).padding(.vertical, 8).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            }
            Text(L("补记后重新导入 MyEBirdData，即可计入清单。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        }
    }

    private func unphotographed(_ rows: [OutingSpeciesRow], identified: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(identified ? L("未拍物种") : L("清单物种"), OutingText.listed(rows))
            listRows(rows)
        }
    }
    private func listRows(_ rows: [OutingSpeciesRow]) -> some View {
        // One or two take the room there is, and their scientific names stay whole.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: rows.count > 2 ? 210 : 320), spacing: 24)], alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    AtlasTypesetting.text(name(row).primary).font(AtlasStyle.Scale.body).lineLimit(1).layoutPriority(1)
                    if let line = subline(row) { line.font(AtlasStyle.Scale.supporting).lineLimit(1) }
                    Spacer(minLength: 6)
                    Text((listTimes(row).map { $0 + " · " } ?? "") + (row.species?.countText ?? "")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize()
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1) }
            }
        }
        // Hairlines stand between rows only: the first row's falls outside and is cut.
        .padding(.top, -1).clipped()
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }

    /// Bursts not placed under a species yet. One row of captioned thumbnails on the same grid as the species cards;
    /// a "全部 N 组" pill appears only when there is more than a row. The action says what is left: 鉴定 while bursts
    /// wait, 查看 once all are confirmed.
    /// `foldsWhenDone`: once every burst in it has been looked at, the section keeps only its heading and a pill that
    /// shows or hides the thumbnails (used for "疑似非鸟", which stays useful to check later but need not take room).
    private func groupSection(_ title: String, _ groups: [OriginalGroup], id: String, foldsWhenDone: Bool = false) -> some View {
        let open = groups.filter { $0.decision == nil }, slots = columns * 2
        let openPhotos = open.reduce(0) { $0 + $1.photos.count }, all = expanded.contains(id)
        let folds = foldsWhenDone && open.isEmpty, shown = !folds || expanded.contains(id + ".shown")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                sectionTitle(title, L("\(groups.reduce(0) { $0 + $1.photos.count }) 张 · \(groups.count) 组"))
                // Only once some are done: before that it is the count beside the title again.
                if openPhotos > 0, open.count < groups.count { AtlasStatusChip(L("待鉴定 \(openPhotos) 张"), tone: .attention) }
                if folds {
                    Button(shown ? L("收起") : L("显示")) { toggle(id + ".shown") }
                        .buttonStyle(AtlasTintedButtonStyle(symbol: shown ? "chevron.up" : "chevron.down"))
                        .accessibilityIdentifier("outings.section.fold." + id)
                }
                Spacer(minLength: 8)
                if shown, groups.count > slots {
                    Button(all ? L("收起", as: "less") : L("全部 \(groups.count) 组")) { toggle(id) }
                        .buttonStyle(AtlasTintedButtonStyle(symbol: all ? "chevron.up" : "chevron.down"))
                        .accessibilityIdentifier("outings.section." + id)
                }
                Button(open.isEmpty ? L("逐组查看") : L("逐组鉴定")) { outings.openDesk(title, groups: open.isEmpty ? groups : open) }
                    .buttonStyle(AtlasTintedButtonStyle(role: open.isEmpty ? .plain : .pending, symbol: "arrow.right"))
                    .accessibilityIdentifier("outings.desk.open." + id)
            }
            AtlasDrawer(open: shown, gap: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    groupGrid(groups, title: title, part: 0..<slots)
                    AtlasDrawer(open: all && groups.count > slots, gap: 20) { groupGrid(groups, title: title, part: slots..<max(slots, groups.count)) }
                }
            }
        }
    }
}

/// A preview from the RAW's embedded JPEG, filling whatever frame the caller gives it.
struct OriginalImageView: View {
    /// Read for the file's location only. Not observed: every thumbnail on the page redrew on any change to the outing
    /// (a progress step, a star), which kept the main thread busy while the outing was processed or scrolled.
    let outings: OutingsModel
    let photo: OriginalPhoto
    /// Where the model read the bird; the picture is cut around the bird found there (`OutingsModel.cardRegion`), or
    /// around this place when none is. Nil shows the whole picture.
    let region: CGRect?
    /// The part chosen by hand, in place of `region`.
    var crop: CoverCrop? = nil
    var pixels = 260
    var radius: CGFloat = AtlasStyle.Radius.thumbnail
    @State private var image: CGImage?
    /// What `image` is a picture of.
    @State private var shown: String?
    private var key: String { photo.id + "|" + (crop.map { "\($0)" } ?? region.map { "\($0)" } ?? "") + "|\(pixels)" }
    /// Counts the tries: one more when a disk was connected and the picture is still missing.
    @State private var tries = 0
    @State private var failed = false
    @ObservedObject private var contents = PhotoContents.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        // A picture scaled to fill spills past its frame. Clipping hides the spill but does not stop it taking clicks,
        // which let a card's photo cover the buttons of the card above it; the frame alone takes clicks.
        let picture = shown == key ? image : ShownPictures.picture(key)?.image
        return Rectangle().fill(AtlasStyle.Palette.raised)
            .overlay { if let image = picture { Image(decorative: image, scale: 1).resizable().scaledToFill().allowsHitTesting(false).transition(.opacity) } else if failed { AtlasIcon(symbol: "photo.badge.exclamationmark", size: 18).foregroundStyle(AtlasStyle.Palette.faint) } }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: picture != nil)
            .clipped().clipShape(.rect(cornerRadius: radius))
            .contentShape(.rect(cornerRadius: radius))
            .onChange(of: contents.disks) { _, _ in if failed { tries += 1 } }
            .task(id: key + "|\(tries)") {
                let wanted = key
                defer { if !Task.isCancelled { failed = shown != wanted } }
                @MainActor func show(_ found: CGImage?) {
                    guard !Task.isCancelled, let found else { return }
                    image = found; shown = wanted; ShownPictures.keep(found, as: wanted)
                }
                guard let url = outings.url(photo) else { return }
                if let crop {
                    let value = await OriginalThumbnails.shared.image(url, region: nil, part: crop.rect, side: pixels)
                    show(value?.cgImage(forProposedRect: nil, context: nil, hints: nil))
                    return
                }
                let cut = await outings.cardRegion(photo, area: region)
                guard !Task.isCancelled else { return }
                let value = await OriginalThumbnails.shared.image(url, region: cut, side: pixels)
                show(value?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            }
            .accessibilityHidden(true)
    }
}

struct OriginalThumbnailView: View {
    @ObservedObject var outings: OutingsModel
    let photo: OriginalPhoto
    let region: CGRect?
    let side: CGFloat
    var body: some View {
        OriginalImageView(outings: outings, photo: photo, region: region, pixels: 260, radius: AtlasStyle.Radius.thumbnail).frame(width: side, height: side)
    }
}

/// The banner's height from the page's width: 250 in the usual window, growing with it up to 360, so a wide window
/// does not cut the bird to a strip. Given without measuring the banner, as the window's own minimum is.
struct OutingBannerFrame: Layout {
    static func height(for width: CGFloat) -> CGFloat { min(360, max(250, (width * 250 / 803).rounded())) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 803
        return CGSize(width: width, height: Self.height(for: width))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// An original filling the banner, cut around its bird as a work's banner is (`PhotoFocus.banner`): the whole bird where it
/// fits, its head kept where it does not. Cut in the middle while the bird is not known, and once more when the model has
/// read the photo: an outing opened for the first time shows its banner before that (`area` is where it read the bird).
struct OriginalBannerImage: View {
    /// Dark in both appearances: the banner's words over it are white, and it is dark before the photo is known.
    private static let plate = AtlasStyle.Palette.viewer
    let photoID: String
    let area: CGRect?
    /// The part chosen by hand, in place of the bird's.
    var crop: CoverCrop? = nil
    /// The picture, or a part of it.
    let picture: @MainActor @Sendable (CGRect?) async -> CGImage?
    let bird: @MainActor @Sendable () async -> CGRect?
    /// Its file cannot be read now.
    var unreadable: (() -> Void)? = nil
    private struct Key: Equatable { let photoID: String, area: CGRect?, crop: CoverCrop? }
    /// The choice `image` was read for: only what is around it, so a small part is as sharp as the photo is. The banner of a
    /// wide window is about twice as wide for its height as the frame it was chosen in.
    @State private var cut: CoverCrop?
    private static func part(_ crop: CoverCrop) -> CGRect { crop.surroundings(2.6) }
    private var keptKey: String { "banner|\(photoID)|\(crop.map { "\($0)" } ?? "")" }
    @State private var image: CGImage?
    @State private var subject: CGRect?
    /// The photo `image` is of: reading the bird later changes the cut, not the picture.
    @State private var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let kept = image == nil ? ShownPictures.picture(keptKey) : nil
        return Rectangle().fill(Self.plate)
            .overlay {
                if let image = image ?? kept?.image {
                    Group {
                        if let cut = kept == nil ? cut : crop { ChosenCutImage(image: image, crop: cut, part: Self.part(cut)) }
                        else if let subject = subject ?? kept?.subject { SubjectCutImage(image: image, subject: subject, focus: .banner) }
                        else { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                    }
                    .allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: image != nil || kept != nil)
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: subject)
            .clipped()
            .task(id: Key(photoID: photoID, area: area, crop: crop)) {
                if shown == photoID, image != nil, cut != crop {
                    // Cut otherwise since: what is there stays until the new part is read.
                    async let found = bird()
                    let value = await picture(crop.map(Self.part)), place = await found
                    guard !Task.isCancelled, let value else { return }
                    subject = place; image = value; cut = crop
                    return
                }
                if shown == photoID, image != nil {
                    // Not known for a moment, as while the folder is looked through again: the cut stays.
                    if let place = await bird(), !Task.isCancelled { subject = place }
                    return
                }
                image = nil; subject = nil; shown = nil
                async let found = bird()
                let value = await picture(crop.map(Self.part)), place = await found
                guard !Task.isCancelled else { return }
                subject = place; image = value; shown = photoID; cut = crop
                if let value { ShownPictures.keep(value, subject: place, as: keptKey) }
                if value == nil { unreadable?() }
            }
            .accessibilityHidden(true)
    }
}

/// The banner's checklist capsule: brightens on hover and dims while pressed, like the app's other pills.
struct ChecklistBadgeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { BadgeLabel(configuration: configuration) }
    private struct BadgeLabel: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .brightness(configuration.isPressed ? -0.08 : hovered ? 0.08 : 0)
                .onHover { hovered = $0 }
                .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        }
    }
}



/// The outing steps' "···": every step's action, choosing folders for this outing, and where its originals come from.
private struct OutingStepsMenu: View {
    let actions: [OutingStepsMenuAction]
    let sources: [String]
    var addPhotos: (() -> Void)?
    let chooseFolders: () -> Void
    let foldersDisabled: Bool
    let cameras: [CameraTimes]
    let model: AppModel?
    /// An outing made from photos that has no badge on its banner to change it from.
    var made: PhotoMadeOuting? = nil
    let correct: (CameraTimes, Int) -> Void
    @Environment(\.undoManager) private var undoManager
    @State private var open = false
    /// Its place, in place of the menu.
    @State private var placing = false
    /// The cameras' clocks, in place of the menu.
    @State private var timing = false
    var body: some View {
        Button { timing = false; placing = false; open.toggle() } label: {
            AtlasIcon(symbol: "ellipsis.circle", size: 15).foregroundStyle(AtlasStyle.Palette.soft).frame(width: 28, height: 28).contentShape(.circle)
        }
        .buttonStyle(.plain).atlasHover(radius: 14).atlasTooltip(L("更多")).accessibilityLabel(L("更多")).accessibilityIdentifier("outings.steps.more")
        .atlasFloatingMenu(isPresented: $open, width: timing ? CameraClockEditor.width : placing ? PlacePicker.width : 300) {
            if placing, let made, let model { MadePlacePicker(outings: model.outingsModel, made: made) { open = false } }
            else if timing, let model { CameraClockChooser(cameras: cameras, model: model, close: { open = false }) { camera, shift in open = false; correct(camera, shift) } } else { menu }
        }
    }
    private var menu: some View {
            VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                ForEach(actions, id: \.title) { action in
                    AtlasMenuRow(title: action.title) { open = false; action.run() }.disabled(action.disabled)
                }
                if let addPhotos {
                    if !actions.isEmpty { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.vertical, 4) }
                    AtlasMenuRow(title: L("添加照片…")) { open = false; addPhotos() }.disabled(model?.isBusy == true).accessibilityIdentifier("outings.steps.add")
                }
                AtlasMenuRow(title: L("指定文件夹…")) { open = false; chooseFolders() }.disabled(foldersDisabled)
                if !cameras.isEmpty { AtlasMenuRow(title: L("修正拍摄时间…")) { timing = true }.accessibilityIdentifier("outings.clocks") }
                if let made, let model {
                    Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.vertical, 4)
                    AtlasMenuRow(title: made.name.isEmpty ? L("添加地点…") : L("更改地点…")) { placing = true }.accessibilityIdentifier("outings.place.change")
                    AtlasMenuRow(title: L("取消本次出行")) { open = false; Task { await model.outingsModel.removePhotoOutings([made], undoManager: undoManager) } }.accessibilityIdentifier("outings.made.remove")
                }
                if !sources.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(sources, id: \.self) { Text($0).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true) }
                    }.padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
                }
            }.padding(AtlasPopoverStyle.inset)
    }
}
private struct OutingStepsMenuAction { let title: String; let disabled: Bool; let run: () -> Void }

/// "星级：全部 ⌄" at the right of the species' title, opening the app's own menu of the star filters.
private struct OutingStarFilterMenu: View {
    let title: String
    let changed: Bool
    let note: String
    let choices: [(title: String, selected: Bool, choose: () -> Void)]
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 3) {
                Text(L("星级：") + title)
                AtlasIcon(symbol: "chevron.down", size: 10)
            }
            .font(AtlasStyle.Scale.supporting.weight(changed ? .semibold : .regular))
            .foregroundStyle(changed ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
            .padding(.horizontal, 8).frame(height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).atlasHover(radius: AtlasStyle.Radius.thumbnail).fixedSize()
        // The hover plate reaches past the words; the words end where the photos below do.
        .padding(.trailing, -8)
        .atlasFloatingMenu(isPresented: $open, width: 170) {
            VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                ForEach(choices, id: \.title) { choice in
                    AtlasMenuRow(title: choice.title, selected: choice.selected) { open = false; choice.choose() }
                }
                Text(note).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                    .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
            }.padding(AtlasPopoverStyle.inset)
        }
    }
}
