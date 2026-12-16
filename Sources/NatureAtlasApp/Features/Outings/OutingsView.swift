import NatureAtlasCore
import SwiftUI

struct OutingsView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { OutingsPage(outings: model.outingsModel) }
}

private struct OutingsPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The mode the right pane shows, kept from the model's own announcements of the change. Read straight from the
    /// model, the pane now and then missed a change made while the page was still being built (just opened, its
    /// outings still being read): the left column showed 地图 and the right still an outing, or the other way round.
    @State private var shownMode = OutingsBrowseMode.list
    /// 列表, 月历 and 地图 are views of this page.
    private var mode: Binding<OutingsBrowseMode> {
        Binding(get: { outings.browsing }, set: { outings.browsing = $0 })
    }
    /// Opening an outing from the map shows its detail in the list view.
    private func open(_ outing: Outing) {
        outings.select(outing.id)
        if outings.browsing == .map { outings.browsing = .list }
    }
    /// A link from another page: open that outing, or list the outings of that species and open the newest.
    private func take(_ request: OutingRequest?) {
        guard let request, !outings.loading, !outings.outings.isEmpty else { return }
        switch request {
        case let .outing(key):
            // Another member's outing (a link from a photo of theirs switches members) waits until their outings are read.
            guard key.personID == outings.loadedPerson else { return }
            model.outingRequest = nil; outings.browsing = .list
            outings.search = ""; outings.select(key)
        case let .desk(key):
            guard key.personID == outings.loadedPerson else { return }
            model.outingRequest = nil; outings.browsing = .list
            outings.search = ""; outings.select(key)
            Task { await outings.continueIdentifying() }
        case .map:
            model.outingRequest = nil; outings.mapPlace = nil; outings.mapLevel = .world; outings.browsing = .map
        case let .place(place):
            model.outingRequest = nil; outings.browsing = .map
            let here = outings.outings.filter { $0.id.place == place }.max { $0.date < $1.date }
            if let here { outings.showOnMap(here) } else { outings.mapPlace = nil; outings.mapLevel = .world }
        case let .species(id):
            model.outingRequest = nil; outings.browsing = .list
            // The species' name goes into the toolbar's search, so the list shows its outings the way a typed search would.
            // Only that species: a name such as 白鹭 is contained in 中白鹭 and 大白鹭 too.
            let species = outings.outings.lazy.flatMap(\.species).first { $0.taxonID == id }
            if let species { outings.searchOnly(id, name: names.species(species)) } else { outings.search = "" }
            let shown = outings.shown
            if let first = shown.first, outings.selected.map({ !shown.contains($0) }) ?? true { outings.select(first.id) }
        }
    }
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic.rawValue
    private var names: OutingNames { OutingNames(preference: SpeciesNamePreference(rawValue: namePreference) ?? .automatic, common: outings.commonNames) }

    var body: some View {
        Group {
            if outings.loading { ProgressView("读取出行…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if outings.outings.isEmpty {
                BrowseEmptyState(title: "尚无出行", symbol: "figure.walk", message: outings.error ?? "导入 eBird 清单后，每份清单成为一次出行。") {
                    Button("导入 eBird 清单") { Task { await model.chooseObservationCSV() } }.buttonStyle(AtlasTintedButtonStyle()).disabled(model.isBusy)
                }
            } else {
                // The desk takes the whole page: the list of outings is of no use while identifying or picking, and took a
                // third of the window from the photo. The page stays as it was underneath, so coming back finds the list,
                // its width and both scroll positions where they were.
                let desk = outings.showsDesk ? outings.selected : nil
                ZStack {
                    HSplitView {
                        OutingsSidebar(outings: outings, mode: mode, names: names, open: open).equatable()
                            .atlasPane(minWidth: 260, idealWidth: 300, maxWidth: 360)
                        Group {
                            if shownMode == .map { OutingsMapView(outings: outings, open: open) }
                            else if let outing = outings.selected { OutingDetail(outings: outings, outing: outing, names: names).equatable().id(outing.id) }
                            else { AtlasUnavailable(title: "选择一次出行", icon: "figure.walk") }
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
        }
        .onReceive(outings.$browsing) { mode in if shownMode != mode { shownMode = mode } }
        .onChange(of: model.outingRequest) { _, request in take(request) }
        .onChange(of: model.originalsRevision) { _, _ in outings.originalsChanged() }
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
                            Text("\(list.count) 次").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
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
                            Text(place.primary).font(AtlasStyle.Scale.body.weight(.medium)).placeTypesetting(outing).lineLimit(1)
                            Text(english).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).typeset(english).lineLimit(1)
                        } else {
                            Text(place.primary).font(AtlasStyle.Scale.body.weight(.medium)).placeTypesetting(outing).lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    .foregroundStyle(AtlasStyle.Palette.ink).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        completeness(outing)
                        // Two checklists on one day (a morning and an afternoon list at one place) are told apart by their start.
                        let start = outings.sharesDay(outing) ? outing.checklists.first?.startTime.map { String($0.prefix(5)) } : nil
                        Text(((start.map { [$0] } ?? []) + ["\(outing.species.count) 种"] + (outings.originalCounts[outing.id].map { ["原片 \($0)"] } ?? [])).joined(separator: " · ")).monospacedDigit()
                        // A search for birds marks the ones it found on this outing, so the list says why the outing is here.
                        let found = outings.searchedSpecies(outing)
                        if !found.isEmpty {
                            Text("·")
                            Text.run(found.prefix(4).map { AtlasTypesetting.text(names.species($0)) }, separator: " · ")
                            .foregroundStyle(AtlasStyle.Palette.blue).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }.font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).frame(height: 18)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(selected: outings.selectedID == outing.id, kind: .row))
        .accessibilityLabel([OutingText.full(outing.date), compactLocationName(outing.placeName), outing.isComplete ? "完整清单" : "不完整清单", "\(outing.species.count) 种"].joined(separator: "，"))
        .accessibilityIdentifier("outings.row." + outing.date + "." + outing.id.place + (outing.id.checklist.isEmpty ? "" : "." + outing.id.checklist))
    }
    /// eBird's own wording: a complete checklist reports every species identified (All Obs Reported).
    @ViewBuilder private func completeness(_ outing: Outing) -> some View {
        if outing.isComplete {
            AtlasStatusChip("完整", tone: .done).atlasTooltip("eBird 完整清单：报告了所有看到的物种")
        } else if !outing.checklists.isEmpty {
            AtlasStatusChip("不完整", tone: .neutral).atlasTooltip("eBird 不完整清单：仅记录部分物种")
        }
    }
}

/// Dates as the app writes them: always with the year, "2026年12月2日", no dashes or
/// slashes, no spaces around 年 月 日. Only a day listed under its own month's title leaves the year to that title.
enum OutingText {
    static func day(_ date: String) -> String { full(date) }
    static func full(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }
    /// "2026年12月2日 14:05".
    static func fullTime(_ date: Date) -> String {
        full(date) + " " + date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
    static func full(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[0])年\(parts[1])月\(parts[2])日" : date
    }
    static func month(_ month: String) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        return parts.count == 2 ? "\(parts[0])年\(parts[1])月" : month
    }
    static func dayNumber(_ date: String) -> String { date.split(separator: "-").last.flatMap { Int($0) }.map(String.init) ?? "" }
    static func weekday(_ date: String) -> String {
        guard let day = parser.date(from: date) else { return "" }
        return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][gregorian.component(.weekday, from: day) - 1]
    }
    /// Made once: each row of the list asked for a new calendar.
    private static let gregorian = Calendar(identifier: .gregorian)
    private static let parser: DateFormatter = {
        let value = DateFormatter(); value.calendar = Calendar(identifier: .gregorian); value.locale = Locale(identifier: "en_US_POSIX")
        value.timeZone = TimeZone(secondsFromGMT: 0); value.dateFormat = "yyyy-MM-dd"; return value
    }()
    /// Which outing: "2026年12月2日", with its start ("2026年12月2日 17:25") when another was made that day. Said where a
    /// place alone stands for an outing: people go back to the same park.
    static func when(_ outing: Outing, sharesDay: Bool) -> String { when(date: outing.date, start: outing.checklists.first?.startTime, sharesDay: sharesDay) }
    static func when(date: String, start: String?, sharesDay: Bool) -> String { full(date) + (sharesDay ? start.map { " " + $0.prefix(5) } ?? "" : "") }
    /// "24 种，已确认 2 种": a species the identifier found stands in these lists before anyone has confirmed a photo of it.
    /// Nothing is added once each has one.
    static func species(_ count: Int, confirmed: Int) -> String { "\(count) 种" + (confirmed < count ? "，已确认 \(confirmed) 种" : "") }
    static func species(_ rows: [OutingSpeciesRow]) -> String { species(rows.count, confirmed: rows.filter { $0.decidedCount > 0 }.count) }
    /// How far confirming a species' photos has got, as its card says it; nil once all are.
    static func confirmed(_ decided: Int, of total: Int, short: Bool = false) -> String? {
        if total > 0, decided >= total { return nil }
        return decided == 0 ? "待确认" : (short ? "" : "已确认 ") + "\(decided) / \(total)"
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
    @ObservedObject var outings: OutingsModel
    let outing: Outing

    /// A finished Lightroom work from the most photographed species, unless the person has starred an original.
    private var coverWork: UUID? {
        if outings.photos.contains(where: { (outings.rating(of: $0) ?? 0) > 0 }) { return nil }
        return (outings.review?.rows ?? []).filter { !$0.workIDs.isEmpty }.max(by: { $0.photoCount < $1.photoCount })?.workIDs.first
    }
    /// The best-rated original; else the burst whose bird fills the most of the frame; else the first frame.
    private var cover: OriginalPhoto? {
        let photos = outings.photos
        if let best = photos.max(by: { (outings.rating(of: $0) ?? 0) < (outings.rating(of: $1) ?? 0) }), (outings.rating(of: best) ?? 0) > 0 { return best }
        let birds = (outings.review?.rows ?? []).flatMap(\.groups).filter { $0.decision?.taxonID != nil || $0.suggestion != nil }
        if let largest = birds.compactMap({ group in group.coverRegion.map { (group, $0.width * $0.height) } }).max(by: { $0.1 < $1.1 }) { return largest.0.cover }
        return photos.first
    }
    private var meta: String {
        [OutingText.full(outing.date), OutingText.weekday(outing.date), OutingText.time(outing), outing.distanceKilometers.map { String(format: "%.1f 公里", $0) }, outing.regionCode,
         outing.checklists.count > 1 ? "eBird 清单 \(outing.checklists.count) 份" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let photo = cover, place = locationNameParts(outing.placeName)
        // Without a photo the banner is a map of the place, under the same darkening and white text.
        let backdrop = photo == nil ? PlaceBackdrop.of([outing]) : nil, plain = photo == nil && backdrop == nil
        let strong: Color = plain ? AtlasStyle.Palette.ink : .white
        let quiet: Color = plain ? AtlasStyle.Palette.soft : .white.opacity(0.8)
        return OutingBannerFrame { ZStack(alignment: .bottomLeading) {
                Group {
                    if let photo {
                        Group {
                            if let work = coverWork { StoredPhotoImage(photoID: work, fill: true, targetPixelSize: 2000, focus: .banner) }
                            else {
                                OriginalBannerImage(photoID: photo.id, area: outings.review?.identifications[photo.id]?.region) {
                                    guard let url = outings.url(photo) else { return nil }
                                    return await OriginalThumbnails.shared.image(url, region: nil, side: 2400)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                                } bird: { await outings.bannerSubject(photo) }
                            }
                        }
                        .overlay { LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false) }
                    } else if let backdrop {
                        backdrop.overlay { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false) }
                    } else { AtlasStyle.Palette.card }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().contentShape(.rect)
                VStack(alignment: .leading, spacing: 4) {
                    Text(meta).font(AtlasStyle.Scale.body.weight(.medium)).monospacedDigit().foregroundStyle(quiet)
                    Text(place.primary).font(AtlasStyle.Scale.banner).foregroundStyle(strong).placeTypesetting(outing).lineLimit(2).textSelection(.enabled)
                    if let english = place.secondary { Text(english).font(AtlasStyle.Scale.body).foregroundStyle(quiet).typeset(english).lineLimit(1) }
                }.padding(24)
            }
            }
            .overlay(alignment: .topTrailing) { checklistBadge.padding(16) }
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
            .contextMenu { if let photo { Button("在 Finder 中显示") { outings.reveal(photo) } } }
    }
    /// The outing's eBird checklist: a click opens it on eBird (an outing is one checklist).
    @ViewBuilder private var checklistBadge: some View {
        if let list = outing.checklists.first, let url = URL(string: "https://ebird.org/checklist/" + list.submissionID) {
            Button { NSWorkspace.shared.open(url) } label: {
                HStack(spacing: 4) {
                    Text(outing.isComplete ? "eBird 完整清单" : "eBird 不完整清单")
                    AtlasIcon(symbol: "arrow.up.right", size: 9)
                }
                .font(AtlasStyle.Scale.label)
                .foregroundStyle(outing.isComplete ? Color.white : AtlasStyle.Palette.ink)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(outing.isComplete ? AtlasStyle.Palette.blue : AtlasStyle.Palette.raised, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(ChecklistBadgeStyle())
            .atlasTooltip("在 eBird 打开清单 " + list.submissionID)
            .accessibilityLabel((outing.isComplete ? "eBird 完整清单 " : "eBird 不完整清单 ") + list.submissionID + "，在 eBird 打开")
            .accessibilityIdentifier("outings.checklist.open")
        }
    }

}

/// Equal while its outing and names are: it redraws for its outings model, not each time the page above redraws for any
/// change in the app (all of an outing's cards are laid out at once, so each needless redraw cost about a second).
enum OutingProgress {
    /// Photos read so far: during a run, those read before it plus the ones it has done; otherwise all but the unread.
    static func identifiedCount(total: Int, unread: Int, run: (done: Int, of: Int)?) -> Int {
        guard let run else { return total - unread }
        return min(total, max(0, total - run.of + run.done))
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
    @State private var expanded: Set<String> = []
    /// Cards per row for the page's width: a count, so resizing the window redraws the outing only when it changes.
    @State private var columns = 5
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
                if let error = outings.error { Text(error).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled) }
                if !outings.photos.isEmpty { steps }
                if originalsNeedShowing { originals }
                if let review = outings.review {
                    // With a star filter on, only species and sections that still have photos are listed.
                    let filtering = outings.filtering
                    let photoOnly = keep(review.rows(.photoOnly).filter { !$0.openGroups.isEmpty }), both = keep(review.rows(.both)), listOnly = review.rows(.listOnly)
                    // The star filter stands at the right of the first list of species with photos (on a line of its own when there is none).
                    let filterOn = !outings.photos.isEmpty ? (!photoOnly.isEmpty ? 0 : !both.isEmpty ? 1 : 2) : -1
                    if filterOn == 2 { HStack { Spacer(); starFilter } }
                    if !photoOnly.isEmpty { section("清单外物种", "照片识别出、清单未记录 · " + OutingText.species(photoOnly), photoOnly, filter: filterOn == 0, built: builtCards) }
                    if !filtering, !review.missingFromChecklist.isEmpty { missing(review.missingFromChecklist) }
                    if !both.isEmpty { section(filtering ? "有 \(outings.filterTitle) 照片的物种" : "已拍物种", "清单记录且有照片 · " + OutingText.species(both), both, filter: filterOn == 1, built: builtCards - photoOnly.count) }
                    if !filtering, !listOnly.isEmpty { unphotographed(listOnly, identified: !outings.photos.isEmpty && review.pending < outings.photos.count) }
                    if !outings.photos.isEmpty, review.pending < outings.photos.count || review.decidedCount > 0 {
                        let undecided = outings.filtered(review.undecided), notBirds = outings.filtered(review.notBirds)
                        if !undecided.isEmpty { groupSection("待归种", undecided, id: "undecided") }
                        if !notBirds.isEmpty { groupSection("疑似非鸟", notBirds, id: "notbirds", foldsWhenDone: true) }
                    }
                    if filtering, outings.outingGroups.isEmpty { Text("本次出行尚无 \(outings.filterTitle) 的照片。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft) }
                }
            }
            .atlasPagePadding().frame(maxWidth: .infinity, alignment: .topLeading)
        }
        // Measure the viewport, not the content: content sized from its own width would feed back into itself.
        .onGeometryChange(for: Int.self) { [inset] in Self.columns(for: max(320, ($0.size.width - inset * 2).rounded(.down))) } action: { columns = $0 }
        .accessibilityIdentifier("outings.detail")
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
        VStack(alignment: .leading, spacing: 10) {
            OutingBanner(outings: outings, outing: outing)
        }
    }

    // MARK: Steps — automatic processing → species → picking → works

    /// One step of the four: its short line, the longer one shown on hover, whether it is done, and what can be done now.
    private struct StepLine {
        let title: String
        let text: String
        let detail: String
        let complete: Bool
        let action: StepAction?
    }
    private struct StepAction {
        let title: String
        var hint = ""
        var disabled = false
        let identifier: String
        let run: () -> Void
    }

    /// The four steps as they stand. Identification's count follows the photo being read (the stored readings it is
    /// otherwise counted from are saved a hundred at a time); while rating stars, the first step counts that run.
    private var stepLines: [StepLine] {
        let total = outings.photos.count, decided = outings.review?.decidedCount ?? 0
        let live = outings.isProcessing ? outings.work.flatMap { work in work.total.map { (done: work.done, of: $0) } } : nil
        let identified = OutingProgress.identifiedCount(total: total, unread: outings.unreadCount, run: outings.identifying ? live : nil)
        let rating = outings.isProcessing && !outings.identifying ? live : nil
        let works = outings.review?.workIDs.count ?? 0, pick = outings.pickProgress
        let open = outings.openGroups
        let processed = total > 0 && identified >= total && outings.starsPending == 0
        let processing: StepAction? = {
            if outings.modelMessage != nil { return StepAction(title: "选择模型", identifier: "outings.process.model") { Task { await outings.chooseModel() } } }
            if outings.isProcessing { return StepAction(title: "暂停处理", identifier: "outings.process.pause") { outings.pauseProcessing() } }
            if processed {
                return StepAction(title: "重新扫描", hint: "检查原片目录中新增或删除的照片；新增照片将自动识别与评星，已有鉴定结果和星级不变",
                                  disabled: outings.isWorking, identifier: "outings.process.rescan") { outings.rescan() }
            }
            guard total > 0 else { return nil }
            return StepAction(title: outings.processingPaused || identified > 0 ? "继续处理" : "开始处理", disabled: outings.isWorking,
                              identifier: "outings.process.resume") { outings.resumeProcessing() }
        }()
        let species: StepAction? = {
            if !open.isEmpty { return StepAction(title: "继续鉴定", identifier: "outings.desk.continue") { outings.openDesk("待鉴定", groups: open) } }
            guard let review = outings.review, total > 0 else { return nil }
            return StepAction(title: "查看鉴定", identifier: "outings.desk.all") { outings.openDesk("全部", groups: review.rows.flatMap(\.groups) + review.notBirds) }
        }()
        let picking: StepAction? = total == 0 ? nil
            : StepAction(title: pick.looked == 0 ? "开始选片" : pick.looked < pick.total ? "继续选片" : "查看留用", identifier: "outings.pick.all") { outings.startPicking() }
        let workAction = works > 0
            ? StepAction(title: "查看成片", identifier: "outings.works.show") { Task { await model?.showPhotos(Set(outings.review?.workIDs ?? []), title: "本次出行的成片") } }
            : StepAction(title: "添加成片", identifier: "outings.works.import") { Task { await model?.chooseWorksToAdd() } }
        return [
            StepLine(title: "自动处理", text: processed ? "自动处理" : rating.map { "评星 \($0.done) / \($0.of)" } ?? "自动处理 \(identified) / \(total)",
                     detail: processingDetail, complete: processed, action: processing),
            StepLine(title: "物种鉴定", text: "鉴定 \(decided) / \(total)", detail: speciesDetail(open: open.reduce(0) { $0 + $1.photos.count }, total: total),
                     complete: total > 0 && decided >= total, action: species),
            StepLine(title: "挑选照片", text: pick.total > 0 ? "选片 \(pick.looked) / \(pick.total) 组" : "选片",
                     detail: pick.total > 0 ? "留用 \(pick.picked) 张 · 已看 \(pick.looked) / \(pick.total) 组" : noPhotos,
                     complete: pick.total > 0 && pick.looked >= pick.total, action: picking),
            StepLine(title: "成片", text: "成片 \(works) 张", detail: worksDetail(works), complete: works > 0, action: workAction),
        ]
    }

    /// The four steps in one strip on a card (2026-12-12, in place of four cards): a blue tick for each step done, the
    /// step to do now in semibold with its button at the right end, and every step's action, the folder choice and where
    /// the originals come from under "···". A step's longer line ("待鉴定 282 张 · 另 3 张非鸟") shows on hover.
    private var steps: some View {
        let lines = stepLines
        let current = lines.firstIndex { !$0.complete }
        return HStack(spacing: 12) {
            // On a narrow page the steps already done keep only their tick.
            ViewThatFits(in: .horizontal) {
                stepLabels(lines, current: current, compact: false)
                stepLabels(lines, current: current, compact: true)
            }
            Spacer(minLength: 0)
            if let current, let action = lines[current].action {
                Button(action.title, action: action.run).buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)).fixedSize()
                    .disabled(action.disabled).atlasTooltip(action.hint).accessibilityIdentifier(action.identifier)
            }
            OutingStepsMenu(actions: lines.compactMap(\.action).map { OutingStepsMenuAction(title: $0.title, disabled: $0.disabled, run: $0.run) }, sources: sourceLines, chooseFolders: { Task { await outings.chooseFolders() } },
                            foldersDisabled: outings.isWorking)
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.steps")
    }
    private func stepLabels(_ lines: [StepLine], current: Int?, compact: Bool) -> some View {
        HStack(spacing: compact ? 14 : 22) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 5) {
                    if line.complete { AtlasIcon(symbol: "checkmark", size: 13).foregroundStyle(AtlasStyle.Palette.blue) }
                    if !(compact && line.complete) {
                        Text(line.text).font(AtlasStyle.Scale.body.weight(index == current ? .semibold : .regular))
                            .foregroundStyle(AtlasStyle.Palette.ink).monospacedDigit().lineLimit(1)
                    }
                }
                .fixedSize().contentShape(.rect)
                .atlasTooltip(compact && line.complete ? line.title + "：" + line.detail : line.detail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.title + "，" + line.text + "，" + line.detail + (line.complete ? "，已完成" : ""))
            }
        }
    }
    /// Where this outing's originals come from, said in the "···" menu while nothing about them needs attention.
    private var sourceLines: [String] {
        guard !outings.photos.isEmpty else { return [] }
        var lines = ["原片 \(outings.photos.count) 张 · " + (outings.outingFolders.isEmpty ? "按原片总目录自动分配" : "来自指定文件夹")]
        if let region = outings.region { lines.append("候选按 eBird 地区名录 \(region.code) 排序（\(region.local.count) 种）") }
        return lines
    }
    /// The originals' own block shows only when there is something to see or do there: no originals yet, folders chosen
    /// for this outing, or a message (model, region list, photos it cannot place).
    private var originalsNeedShowing: Bool {
        outings.photos.isEmpty || !outings.outingFolders.isEmpty || outings.modelMessage != nil || outings.regionMessage != nil
            || !outings.doubtful.isEmpty || outings.unplacedCount > 0
    }
    /// What a step says when the outing has no originals to work on.
    private var noPhotos: String {
        if outings.originalsRoot == nil, outings.outingFolders.isEmpty { return "尚未设置原片总目录" }
        return outings.readingDetail || outings.work != nil ? "正在读取原片…" : "原片目录中没有本次出行的照片"
    }
    /// What automatic processing is doing, or what it left.
    private var processingDetail: String {
        if outings.photos.isEmpty { return noPhotos }
        // The numbers are the card's own; reading the originals takes seconds and needs no button.
        if let work = outings.work { return outings.isProcessing ? work.title.replacingOccurrences(of: "…", with: "") : work.title }
        if outings.modelMessage != nil { return "尚未安装识鸟模型" }
        if outings.processingPaused { return "已暂停" }
        let left = outings.unreadCount + outings.starsPending
        if left > 0 { return outings.autoProcess ? "还有 \(left) 张待处理" : "自动处理已在设置中关闭" }
        return "自动评星 \(outings.autoStars.count) 张"
    }
    private func speciesDetail(open: Int, total: Int) -> String {
        if total == 0 { return noPhotos }
        // Bursts the model took for another animal wait for no one, but are not confirmed either: said, so the counts add up.
        let others = outings.review?.notBirds.filter { $0.decision == nil }.reduce(0) { $0 + $1.photos.count } ?? 0
        let note = others > 0 ? " · 另 \(others) 张非鸟" : ""
        if open > 0 { return "待鉴定 \(open) 张" + note }
        let species = outings.review?.rows.filter { $0.decidedCount > 0 }.count ?? 0
        return "已确认 \(species) 种" + note
    }
    private func worksDetail(_ works: Int) -> String {
        guard works > 0 else { return "成片放进成片文件夹后自动归入" }
        let species = outings.review?.rows.filter { !$0.workIDs.isEmpty }.count ?? 0
        return species > 0 ? "涵盖 \(species) 种" : "尚未对应物种"
    }
    // MARK: Originals folder and messages

    /// A chosen folder as a small tag: its name and what it takes; the full path on hover, Finder on click, × to remove.
    private func folderChip(_ folder: OutingFolder) -> some View {
        HStack(spacing: 6) {
            Button { outings.reveal(folder) } label: {
                HStack(spacing: 5) {
                    AtlasIcon(symbol: "folder", size: 12)
                    Text((folder.path as NSString).lastPathComponent).lineLimit(1)
                    Text(folder.onlyOutingDate ? "· 仅当天" : "· 全部").foregroundStyle(AtlasStyle.Palette.soft)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help(folder.path + "（点按在 Finder 中显示）")
            Button { outings.removeFolder(folder) } label: { AtlasIcon(symbol: "xmark", size: 10).frame(width: 16, height: 16).contentShape(.rect) }
                .buttonStyle(.plain).foregroundStyle(AtlasStyle.Palette.soft).disabled(outings.isWorking)
                .atlasTooltip("移除：此文件夹的照片不再计入本次出行；全部移除后恢复自动分配").accessibilityLabel("移除 " + (folder.path as NSString).lastPathComponent).accessibilityIdentifier("outings.folder.remove")
        }
        .padding(.leading, 8).padding(.trailing, 4).frame(height: 24)
        .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.thumbnail))
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.thumbnail).strokeBorder(AtlasStyle.Palette.ink.opacity(0.1), lineWidth: 0.5) }
        .atlasHover(radius: 6)
    }
    private var chooseFoldersButton: some View {
        Button("指定文件夹") { Task { await outings.chooseFolders() } }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "folder.badge.plus"))
            .disabled(outings.isWorking).atlasTooltip("本次出行的照片存放在其他位置，或日期、位置无法匹配时，可直接指定所在文件夹；指定后仅读取这些文件夹").accessibilityIdentifier("outings.folder.choose")
    }
    /// Where this outing's originals come from, in one line: automatic placement from the originals folder, or the
    /// folders chosen for it. Paths stay out of sight until hovered; the originals folder itself is set in Settings.
    private var originals: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("原片").foregroundStyle(AtlasStyle.Palette.soft)
                if outings.originalsRoot == nil, outings.outingFolders.isEmpty {
                    Text("尚未设置原片总目录（设置 › 成员与设备），也可仅为本次出行指定文件夹。").foregroundStyle(AtlasStyle.Palette.soft)
                    Spacer(minLength: 8)
                    Button("打开设置") { UserDefaults.standard.set(AtlasSettingsCategory.people.rawValue, forKey: "workspace.settings.section"); openSettings() }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "gearshape"))
                } else {
                    Text(verbatim: "\(outings.photos.count) 张").font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit()
                    Text(outings.outingFolders.isEmpty ? "· 按原片总目录自动分配" : "· 来自指定文件夹").foregroundStyle(AtlasStyle.Palette.soft)
                        .help(outings.outingFolders.isEmpty ? (outings.originalsRoot?.path ?? "") : "")
                    Spacer(minLength: 8)
                }
                chooseFoldersButton
            }
            if !outings.outingFolders.isEmpty {
                HStack(spacing: 6) {
                    ForEach(outings.outingFolders, id: \.path) { folder in folderChip(folder) }
                }.padding(.leading, 30)
            }
            if outings.originalsRoot != nil || !outings.outingFolders.isEmpty, outings.photos.isEmpty {
                Text(outings.readingDetail || outings.work != nil ? "正在读取原片信息…" : "本次出行没有原片。日期或位置无法匹配时，可指定文件夹。").foregroundStyle(AtlasStyle.Palette.soft)
            }
            if let message = outings.modelMessage { HStack { Text(message).foregroundStyle(AtlasStyle.Palette.soft); Button("选择模型文件夹") { Task { await outings.chooseModel() } }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "folder")) } }
            if let message = outings.regionMessage {
                HStack { Text(message).foregroundStyle(AtlasStyle.Palette.soft); Button("填写密钥") { openSettings() }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "key")); Button("重试") { outings.retryRegion() }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "arrow.clockwise")) }
            }
            if !outings.doubtful.isEmpty { Text("同一天另有 \(outings.doubtful.count) 张原片，无法根据时间和位置判断所属出行。可为本次出行指定文件夹。").foregroundStyle(AtlasStyle.Palette.amberText) }
            if outings.unplacedCount > 0 { Text("原片目录中有 \(outings.unplacedCount) 张未归入任何出行（缺少拍摄时间，或当天没有出行）。").foregroundStyle(AtlasStyle.Palette.amberText) }
        }
        .font(AtlasStyle.Scale.supporting)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }

    // MARK: Star filter

    private func keep(_ rows: [OutingSpeciesRow]) -> [OutingSpeciesRow] {
        let kept = outings.filtering ? rows.filter { !outings.filtered($0.groups).isEmpty } : rows
        // A search for birds brings the species it found to the front, in their usual order otherwise.
        guard !outings.searchWords.isEmpty else { return kept }
        return kept.filter(searched) + kept.filter { !searched($0) }
    }
    /// Whether the toolbar's search names this species.
    private func searched(_ row: OutingSpeciesRow) -> Bool {
        guard let species = row.species else { return false }
        return outings.searchNames(species)
    }

    /// -1 is "picked only"; 0 shows everything; 1–5 a minimum number of stars.
    private static let filterChoices: [(value: Int, title: String)] = [(0, "全部"), (-1, "已留用"), (1, "≥1★"), (3, "≥3★"), (4, "≥4★"), (5, "5★")]
    private func isFilter(_ value: Int) -> Bool { value == -1 ? outings.onlyPicked : !outings.onlyPicked && outings.minimumStars == value }
    private func setFilter(_ value: Int) {
        if value == -1 { outings.onlyPicked = true; outings.minimumStars = 0 } else { outings.onlyPicked = false; outings.minimumStars = value }
    }

    /// Stars live in the .xmp beside each RAW; the filter narrows this whole page and the picking queues opened from it.
    /// A small menu at the right of the species' title: "星级：全部", blue while it narrows the page.
    private var starFilter: some View {
        let rated = outings.photos.filter { (outings.rating(of: $0) ?? 0) > 0 }.count
        let picked = outings.photos.filter { outings.flag(of: $0) == .picked }.count
        let title = Self.filterChoices.first { isFilter($0.value) }?.title ?? "全部"
        return OutingStarFilterMenu(title: title, changed: outings.filtering, note: "已评 \(rated) 张 · 留用 \(picked) 张",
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

    private func section(_ title: String, _ subtitle: String, _ all: [OutingSpeciesRow], filter: Bool = false, built: Int) -> some View {
        // As many 160 pt cards as fit, two to five; an opened species shows its bursts across the full width under its row.
        let rows = Array(all.prefix(max(0, built)))
        let chunks = stride(from: 0, to: rows.count, by: columns).map { Array(rows[$0..<min($0 + columns, rows.count)]) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                sectionTitle(title, subtitle)
                if filter { Spacer(minLength: 8); starFilter }
            }
            VStack(alignment: .leading, spacing: 24) {
                ForEach(chunks, id: \.first!.id) { chunk in
                    HStack(alignment: .top, spacing: AtlasStyle.cardGap) {
                        ForEach(chunk) { speciesCard($0) }
                        ForEach(0..<(columns - chunk.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                    ForEach(chunk.filter { expanded.contains($0.id) }) { opened($0) }
                }
            }
        }
    }

    private func name(_ row: OutingSpeciesRow) -> (primary: String, scientific: String) {
        if let species = row.species { return (names.species(species), species.scientificName) }
        if let label = row.label { return (names.label(label), label.scientificName) }
        return (row.decidedTaxon.map { names.taxon($0) } ?? "未知", row.decidedTaxon?.scientificName ?? "")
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
        guard suggestion.score >= 0.05 else { return "无可靠候选" }
        let title = outings.review?.rows.first { $0.label?.index == suggestion.label.index }.map { name($0).primary } ?? names.label(suggestion.label)
        return "\(title) \(Int((suggestion.score * 100).rounded()))%"
    }
    private func choice(_ row: OutingSpeciesRow) -> OriginalChoice? { row.species?.taxonID.map { .taxon($0) } ?? row.label.map { .label($0) } }
    private func best(_ groups: [OriginalGroup]) -> Int? { groups.flatMap(\.photos).compactMap { outings.rating(of: $0) }.filter { $0 > 0 }.max() }
    private func toggle(_ id: String) {
        withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion)) { if expanded.remove(id) == nil { expanded.insert(id) } }
    }
    private func firstOpen(_ groups: [OriginalGroup]) -> Int { groups.firstIndex { $0.decision == nil } ?? 0 }
    /// A card's first line: the species, and how far confirming it has got ("待确认", "已确认 5 / 8"), or the circled check the
    /// burst thumbnails use for a confirmed burst.
    private func cardTitle(_ row: OutingSpeciesRow, _ title: String, confirmed: String?, whole: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            AtlasTypesetting.text(title).font(AtlasStyle.Scale.cardTitle).lineLimit(1).fixedSize(horizontal: whole, vertical: false)
            if searched(row) {
                Text("搜索").font(AtlasStyle.Scale.label.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue)
                    .padding(.horizontal, 5).padding(.vertical, 1).background(AtlasStyle.Palette.blue.opacity(0.16), in: .capsule).fixedSize()
            }
            Spacer(minLength: 4)
            Group { if let confirmed { Text(confirmed).fixedSize() } else { AtlasIcon(symbol: "checkmark.circle", size: 14) } }
                .font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit()
                .foregroundStyle(confirmed == nil ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
                .accessibilityLabel("已确认 \(row.decidedCount) 张，共 \(row.photoCount) 张")
        }
    }
    /// The whole species goes to the desk: it starts on the first burst still to confirm, or in picking once all are confirmed.
    /// The desk's own switch moves between confirming and picking over the same bursts.
    private func openCard(_ row: OutingSpeciesRow, _ title: String, _ groups: [OriginalGroup]) {
        let open = groups.contains { $0.decision == nil }
        outings.openDesk(title, namesSpecies: true, groups: groups, at: open ? firstOpen(groups) : 0, mode: open ? .identify : .pick)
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
        let fraction = row.photoCount > 0 ? Double(row.decidedCount) / Double(row.photoCount) : 0
        let best = best(row.groups)
        return VStack(alignment: .leading, spacing: 8) {
            Button { openCard(row, names.primary, groups) } label: {
                Group {
                    // A finished work shows the species best; originals cut around the bird stand in until there is one.
                    if !outings.filtering, let work = row.workIDs.first {
                        Color.clear.overlay { StoredPhotoImage(photoID: work, fill: true, targetPixelSize: 1024, focus: .card).allowsHitTesting(false) }.clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    } else if let first = groups.first {
                        OriginalImageView(outings: outings, photo: first.cover, region: first.coverRegion, pixels: 520, radius: AtlasStyle.Radius.card)
                    } else { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).fill(AtlasStyle.Palette.raised) }
                }
                .aspectRatio(1, contentMode: .fit)
                // A species the search found: a blue edge, as a selected photo has.
                .overlay {
                    if searched(row) { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2.5).allowsHitTesting(false) }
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
                .overlay(alignment: .bottomLeading) { StarBadge(value: best).padding(.bottom, 3) }
                .overlay(alignment: .bottomTrailing) {
                    Text(outings.filtering ? "\(shownPhotos) / \(row.photoCount) 张" : "\(row.photoCount) 张").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.55), in: .rect(cornerRadius: AtlasStyle.Radius.photo)).padding(5).padding(.bottom, 3)
                }
            }
            // A floating tooltip under the photo would sit on the name and the bursts button; say it inside the photo instead.
            .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).modifier(PhotoHoverHint(text: openPhotos > 0 ? "打开鉴定台" : "打开选片台"))
            // Name and confirmed count; the same progress bar as the step cards (amber until every photo is confirmed);
            // the checklist count and the one action at the bottom.
            VStack(alignment: .leading, spacing: 2) {
                // The name keeps its room: on a narrow card "已确认" goes first, the numbers stay.
                ViewThatFits(in: .horizontal) {
                    cardTitle(row, names.primary, confirmed: OutingText.confirmed(row.decidedCount, of: row.photoCount), whole: true)
                    cardTitle(row, names.primary, confirmed: OutingText.confirmed(row.decidedCount, of: row.photoCount, short: true), whole: false)
                }
                if let line = subline(row, names: names) { line.font(AtlasStyle.Scale.supporting).lineLimit(1) }
            }
            // The checklist's count and the one button. The works' count and the best stars were dropped (2026-12-12): the
            // stars are on the photo already, the works in the steps' strip, and with them the button was squeezed to "1…".
            HStack(spacing: 6) {
                Text("清单 \(row.species?.countText ?? "—")").monospacedDigit()
                if rare { Text("本地罕见").foregroundStyle(AtlasStyle.Palette.amberText) }
                Spacer(minLength: 4)
                // Every burst of the species, and confirming them all at once, open under the row. Never squeezed: the
                // words on its left give way first.
                Button("\(groups.count) 组") { toggle(row.id) }
                    .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: expanded.contains(row.id) ? "chevron.up" : "chevron.down")).fixedSize()
                    .accessibilityLabel(expanded.contains(row.id) ? "收起全部连拍" : "展开全部连拍").accessibilityIdentifier("outings.species." + row.id)
            }
            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("鉴定") { outings.openDesk(names.primary, namesSpecies: true, groups: groups, at: firstOpen(groups)) }
            Button("选片") { outings.openDesk(names.primary, namesSpecies: true, groups: groups, mode: .pick) }.accessibilityIdentifier("outings.pick." + row.id)
            if !row.openGroups.isEmpty, let choice = choice(row) {
                let photos = row.openGroups.flatMap(\.photos)
                Button("确认这 \(photos.count) 张均为\(names.primary)") { Task { await outings.decide(photos, choice: choice, title: names.primary) } }.disabled(outings.deciding)
            }
            if !outings.undoStack.isEmpty { Button("撤销上一次鉴定") { Task { await outings.undoDecision() } }.disabled(outings.deciding) }
            Divider()
            Button(expanded.contains(row.id) ? "收起全部连拍" : "展开全部连拍") { toggle(row.id) }
            if let cover = groups.first?.cover { Button("在 Finder 中显示") { outings.reveal(cover) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(names.primary)，清单 \(row.species?.countText ?? "没有")，照片 \(row.photoCount) 张")
    }

    /// The opened species: actions on its bursts and every burst as a thumbnail.
    private func opened(_ row: OutingSpeciesRow) -> some View {
        let names = name(row)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.cardTitle)
                Text("\(outings.filtered(row.groups).count) 组 · \(row.photoCount) 张").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                if !row.openGroups.isEmpty, let choice = choice(row) {
                    let photos = row.openGroups.flatMap(\.photos)
                    Button("全部确认为\(names.primary)（\(photos.count) 张）") { Task { await outings.decide(photos, choice: choice, title: names.primary) } }
                        .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber, symbol: "checkmark"))
                        .disabled(outings.deciding).accessibilityIdentifier("outings.confirm." + row.id)
                }
                if !outings.undoStack.isEmpty { Button("撤销上一次") { Task { await outings.undoDecision() } }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.soft, symbol: "arrow.uturn.backward")).disabled(outings.deciding) }
                if let message = outings.deskMessage { Text(message).foregroundStyle(AtlasStyle.Palette.soft) }
                if let error = outings.deskError { Text(error).foregroundStyle(AtlasStyle.Palette.red) }
                // No close button: the card's own "N 组" pill folds the row, and a second way only repeated it.
                Spacer(minLength: 0)
            }.font(AtlasStyle.Scale.body)
            groupGrid(outings.filtered(row.groups), title: names.primary, namesSpecies: true)
        }
        .padding(.top, 4).padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
    }

    /// Bursts as captioned thumbnails; `limit` shows only the first ones, but a click still opens the desk on all of them.
    private func groupGrid(_ groups: [OriginalGroup], title: String, namesSpecies: Bool = false, limit: Int? = nil) -> some View {
        LazyVGrid(columns: thumbnailColumns, alignment: .leading, spacing: 20) {
            ForEach(Array(groups.prefix(limit ?? groups.count).enumerated()), id: \.element.id) { index, group in
                VStack(alignment: .leading, spacing: 6) {
                    Button { outings.openDesk(title, namesSpecies: namesSpecies, groups: groups, at: index) } label: {
                        OriginalImageView(outings: outings, photo: group.cover, region: group.coverRegion, pixels: 300, radius: AtlasStyle.Radius.thumbnail)
                            .aspectRatio(1, contentMode: .fit)
                            .atlasPhotoHover()
                            .overlay(alignment: .topTrailing) { if group.decision != nil { AtlasIcon(symbol: "checkmark.circle", size: 16).foregroundStyle(AtlasStyle.Palette.blue).padding(5) } }
                            .overlay(alignment: .bottomLeading) { StarBadge(value: group.photos.compactMap { outings.rating(of: $0) }.max()) }
                    }.buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel("鉴定 " + group.cover.stem)
                    VStack(alignment: .leading, spacing: 2) {
                        Text([group.photos.count > 1 ? "\(group.photos.count) 张连拍" : nil, group.cover.stem].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                        if let suggestion = group.suggestion { Text(suggestionText(suggestion)).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                    }.font(AtlasStyle.Scale.supporting)
                }
                .contextMenu { Button("在 Finder 中显示") { outings.reveal(group.cover) } }
            }
        }
    }

    /// Confirmed in photos, absent from eBird. The person adds it there; this page never edits a checklist.
    private func missing(_ rows: [OutingSpeciesRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("eBird 补记", "照片已确认，清单未记录 · \(rows.count) 种")
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    if let group = row.groups.first {
                        OriginalImageView(outings: outings, photo: group.cover, region: group.coverRegion, pixels: 120, radius: AtlasStyle.Radius.thumbnail).frame(width: 44, height: 44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        AtlasTypesetting.text(name(row).primary).font(AtlasStyle.Scale.body.weight(.medium))
                        (subline(row, trailing: "\(row.decidedCount) 张") ?? Text("\(row.decidedCount) 张")).font(AtlasStyle.Scale.supporting).monospacedDigit().lineLimit(1)
                    }
                    AtlasStatusChip("清单外", tone: .attention)
                    Spacer()
                    Button("查看照片") { outings.openDesk(name(row).primary, namesSpecies: true, groups: row.groups) }
                        .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue))
                    ForEach(outing.checklists.prefix(3)) { list in
                        if let url = URL(string: "https://ebird.org/checklist/" + list.submissionID) {
                            Button("打开 eBird（\(list.submissionID)）") { NSWorkspace.shared.open(url) }
                                .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber, symbol: "arrow.up.right"))
                        }
                    }
                }
                .font(AtlasStyle.Scale.supporting)
                .padding(.horizontal, 12).padding(.vertical, 8).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            }
            Text("在 eBird 补记后重新导入 MyEBirdData。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        }
    }

    private func unphotographed(_ rows: [OutingSpeciesRow], identified: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(identified ? "未拍物种" : "清单物种", identified ? "清单记录、照片未识别 · \(rows.count) 种" : "\(rows.count) 种")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 24)], alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        AtlasTypesetting.text(name(row).primary).font(AtlasStyle.Scale.body).lineLimit(1)
                        if let line = subline(row) { line.font(AtlasStyle.Scale.supporting).lineLimit(1) }
                        Spacer(minLength: 6)
                        Text(row.species?.countText ?? "").font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1) }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        }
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
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                sectionTitle(title, "\(groups.reduce(0) { $0 + $1.photos.count }) 张 · \(groups.count) 组")
                if openPhotos > 0 { AtlasStatusChip("待鉴定 \(openPhotos) 张", tone: .attention) }
                if folds {
                    Button(shown ? "收起" : "显示") { toggle(id + ".shown") }
                        .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.soft, symbol: shown ? "chevron.up" : "chevron.down"))
                        .accessibilityIdentifier("outings.section.fold." + id)
                }
                Spacer(minLength: 8)
                if shown, groups.count > slots {
                    Button(all ? "收起" : "全部 \(groups.count) 组") { toggle(id) }
                        .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: all ? "chevron.up" : "chevron.down"))
                        .accessibilityIdentifier("outings.section." + id)
                }
                Button(open.isEmpty ? "逐组查看" : "逐组鉴定") { outings.openDesk(title, groups: open.isEmpty ? groups : open) }
                    .buttonStyle(AtlasTintedButtonStyle(tint: open.isEmpty ? AtlasStyle.Palette.blue : AtlasStyle.Palette.amber))
                    .accessibilityIdentifier("outings.desk.open." + id)
            }
            if shown { groupGrid(groups, title: title, limit: all ? nil : slots).transition(.opacity) }
        }
    }
}

/// On hover a photo card darkens slightly at the top and says what a click does, inside its own bounds.
private struct PhotoHoverHint: ViewModifier {
    let text: String
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if hovered {
                    HStack(spacing: 4) { Text(text); AtlasIcon(symbol: "arrow.right", size: 10.5) }
                        .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.55), in: .capsule).padding(8)
                        .allowsHitTesting(false).transition(.opacity)
                }
            }
            .brightness(hovered ? 0.04 : 0)
            .onHover { hovered = $0 }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
            .accessibilityHint(text)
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
    var pixels = 260
    var radius: CGFloat = AtlasStyle.Radius.thumbnail
    @State private var image: CGImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        // A picture scaled to fill spills past its frame. Clipping hides the spill but does not stop it taking clicks,
        // which let a card's photo cover the buttons of the card above it; the frame alone takes clicks.
        Rectangle().fill(AtlasStyle.Palette.raised)
            .overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill().allowsHitTesting(false).transition(.opacity) } }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: image != nil)
            .clipped().clipShape(.rect(cornerRadius: radius))
            .contentShape(.rect(cornerRadius: radius))
            .task(id: photo.id + (region.map { "\($0)" } ?? "") + "|\(pixels)") {
                image = nil
                guard let url = outings.url(photo) else { return }
                let cut = await outings.cardRegion(photo, area: region)
                guard !Task.isCancelled else { return }
                let value = await OriginalThumbnails.shared.image(url, region: cut, side: pixels)
                if !Task.isCancelled { image = value?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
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
    let photoID: String
    let area: CGRect?
    let picture: @MainActor @Sendable () async -> CGImage?
    let bird: @MainActor @Sendable () async -> CGRect?
    private struct Key: Equatable { let photoID: String, area: CGRect? }
    @State private var image: CGImage?
    @State private var subject: CGRect?
    /// The photo `image` is of: reading the bird later changes the cut, not the picture.
    @State private var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Rectangle().fill(AtlasStyle.Palette.raised)
            .overlay {
                if let image {
                    Group {
                        if let subject { SubjectCutImage(image: image, subject: subject, focus: .banner) }
                        else { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                    }
                    .allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: image != nil)
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: subject)
            .clipped()
            .task(id: Key(photoID: photoID, area: area)) {
                if shown == photoID, image != nil {
                    // Not known for a moment, as while the folder is looked through again: the cut stays.
                    if let place = await bird(), !Task.isCancelled { subject = place }
                    return
                }
                image = nil; subject = nil; shown = nil
                async let found = bird()
                let value = await picture(), place = await found
                guard !Task.isCancelled else { return }
                subject = place; image = value; shown = photoID
            }
            .accessibilityHidden(true)
    }
}

/// The banner's checklist capsule: brightens on hover and dims while pressed, like the app's other pills.
private struct ChecklistBadgeStyle: ButtonStyle {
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
    let chooseFolders: () -> Void
    let foldersDisabled: Bool
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            AtlasIcon(symbol: "ellipsis.circle", size: 15).foregroundStyle(AtlasStyle.Palette.soft).frame(width: 28, height: 28).contentShape(.circle)
        }
        .buttonStyle(.plain).atlasHover(radius: 14).atlasTooltip("更多").accessibilityLabel("更多").accessibilityIdentifier("outings.steps.more")
        .atlasFloatingMenu(isPresented: $open, width: 300) {
            VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                ForEach(actions, id: \.title) { action in
                    AtlasMenuRow(title: action.title) { open = false; action.run() }.disabled(action.disabled)
                }
                Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.vertical, 4)
                AtlasMenuRow(title: "指定文件夹…") { open = false; chooseFolders() }.disabled(foldersDisabled)
                if !sources.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(sources, id: \.self) { Text($0).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true) }
                    }.padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
                }
            }.padding(AtlasPopoverStyle.inset)
        }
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
                Text("星级：" + title)
                AtlasIcon(symbol: "chevron.down", size: 10)
            }
            .font(AtlasStyle.Scale.supporting.weight(changed ? .semibold : .regular))
            .foregroundStyle(changed ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
            .padding(.horizontal, 8).frame(height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).atlasHover(radius: 6).fixedSize()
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
