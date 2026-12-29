import Combine
import LinnetCore
import SwiftUI

/// The home page opens on the year: a few of its best photos in turn, with the year's species, new species, outings and
/// finished photos laid over them. Under it, the one thing left to do and the next milestone; then the species most
/// recently added to the atlas.
struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { HomePage(outings: model.outingsModel, browser: model.personalLifeDex) }
}

/// The cover's photos for one day: the year's best works, one per species, five at a time. The same five all day;
/// the next day the next five, until the whole pool has come round.
enum HomeCarousel {
    static let size = 5
    /// Seconds each photo stays, and the cross-fade between two.
    static let interval: Double = 7
    static let fade: Double = 0.8
    static func daily<T>(_ pool: [T], day: Int) -> [T] {
        guard pool.count > size else { return pool }
        let start = (day * size) % pool.count
        return (0..<size).map { pool[(start + $0) % pool.count] }
    }
    /// The slides lying on one another after a change: the new one on top of those still under it.
    static func stack(_ slides: [Int], entering new: Int) -> [Int] { slides.filter { $0 != new } + [new] }
    /// Days since 1970 on the local calendar, so the set changes at local midnight.
    static func dayNumber(_ date: Date = Date()) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: Date(timeIntervalSince1970: 0)), to: calendar.startOfDay(for: date)).day ?? 0
    }
}

/// What the cover says of its year.
enum HomeNumbers {
    /// A number is on this page once: where all of the year's species are new, as in the first year, the second says nothing.
    static func numbers(seen: Int, new: Int, outings: Int) -> [(Int, String)] {
        [(seen, L("种"))] + (new == seen ? [] : [(new, L("种新增"))]) + [(outings, L("次出行", as: outings == 1 ? "one" : nil))]
    }
}

/// The year the home page opens on: the latest with anything in it, an outing, a finished photo or a species first seen,
/// so early in a new year it is still last year until something happens. Not the atlas alone: before any species has its
/// number, the outings and photos already have a year. A year still to come is a camera's clock set wrong: one such photo
/// had opened the page on 2031, with nothing in it.
enum HomeYear {
    static func latest(outingDates: [String], photoYears: [String], speciesYears: [String], thisYear: Int = Calendar(identifier: .gregorian).component(.year, from: Date())) -> String? {
        (outingDates.map { String($0.prefix(4)) } + photoYears + speciesYears).filter { $0.count == 4 && Int($0).map { $0 <= thisYear } == true }.max()
    }
}

/// What the home page's next-step card says about the latest complete checklist (see `HomeNextStep.outing`). Done only when
/// its originals were read and every photo is identified and every burst looked at: with no originals folder nothing
/// has been read, which is not the same as nothing left.
enum HomeNextStep: Equatable {
    case noOuting
    /// Neither an originals folder nor folders chosen for the outing.
    case noOriginalsFolder
    case identify(photos: Int)
    /// An earlier outing with something left to identify, shown once the latest is done.
    case unfinished
    case pick(bursts: Int)
    /// Finished photos without an original, named in 整理.
    case identifyWorks(photos: Int)
    case reading
    /// The originals were read and none belong to this outing, nor do finished photos.
    case noOriginals
    case done

    static func of(hasOuting: Bool, hasOriginalsSource: Bool, reading: Bool, photos: Int, open: Int, looked: Int, bursts: Int, works: Int = 0, unnamed: Int = 0) -> Self {
        guard hasOuting else { return .noOuting }
        guard hasOriginalsSource || works > 0 else { return .noOriginalsFolder }
        if open > 0 { return .identify(photos: open) }
        if bursts > looked { return .pick(bursts: bursts - looked) }
        if photos == 0, reading { return .reading }
        if unnamed > 0 { return .identifyWorks(photos: unnamed) }
        if photos == 0, works == 0 { return .noOriginals }
        return .done
    }
    /// The outing the card is about: the latest complete checklist, whichever outing is open on the outings page.
    static func outing(in outings: [Outing]) -> Outing? { Outing.latestComplete(outings) }
    /// With nothing left to do on that one, the newest other outing that is not identified yet (outings come newest first).
    static func earlier(than outing: Outing?, state: Self, in outings: [Outing], unfinished: Set<OutingKey>) -> Outing? {
        guard state == .done || state == .noOriginals else { return nil }
        return outings.first { unfinished.contains($0.id) && $0.id != outing?.id }
    }
    /// Something for the person to do (amber, "下一步").
    var pending: Bool {
        switch self { case .noOuting, .noOriginalsFolder, .identify, .unfinished, .pick, .identifyWorks: true; case .reading, .noOriginals, .done: false }
    }
}

struct HomeSlide {
    let photo: Photo
    let taxon: Taxon?
}

/// What the page says of the whole atlas and of all outings, worked out once for the same ones. The page is drawn again with every originals
/// file read, and went through every species and sorted them each time.
@MainActor private final class HomeFigures {
    struct Atlas { let years: [String]; let numbered: [(LifeDexCardRecord, Int)]; let reached: [LifeMilestones.Reached] }
    struct Year { let year: String?; let seen, new, trips: Int }
    private var atlas: (revision: Int, value: Atlas)?
    private var year: (revision: Int, outings: [Outing], photos: [String: Int], value: Year)?
    func atlas(_ browser: LifeDexBrowserModel) -> Atlas {
        if let atlas, atlas.revision == browser.derivedRevision { return atlas.value }
        let person = browser.numberingPerson?.id, cards = browser.cards
        let value = Atlas(years: Array(cards.reduce(into: Set<String>()) { years, card in years.formUnion(browser.sightings(of: card)?.years ?? []); if let first = card.firstDate { years.insert(String(first.prefix(4))) } }),
                          numbered: cards.compactMap { card in person.flatMap { card.number(personID: $0) }.map { (card, $0) } }.sorted { $0.1 > $1.1 },
                          reached: LifeMilestones.reached(in: cards, personID: person))
        atlas = (browser.derivedRevision, value); return value
    }
    func year(_ browser: LifeDexBrowserModel, _ outings: [Outing], _ photos: [String: Int]) -> Year {
        if let year, year.revision == browser.derivedRevision, year.photos == photos, year.outings == outings { return year.value }
        let found = HomeYear.latest(outingDates: outings.map(\.date), photoYears: Array(photos.keys), speciesYears: atlas(browser).years), cards = browser.cards
        let value = Year(year: found,
                         seen: found.map { y in cards.filter { browser.sightings(of: $0)?.years.contains(y) == true || $0.firstDate?.hasPrefix(y) == true }.count } ?? 0,
                         new: found.map { y in cards.filter { $0.firstDate?.hasPrefix(y) == true }.count } ?? 0, trips: found.map { y in outings.filter { $0.date.hasPrefix(y) }.listCount } ?? 0)
        year = (browser.derivedRevision, outings, photos, value); return value
    }
}

private struct HomePage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    @ObservedObject var browser: LifeDexBrowserModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    /// The last cover and photo counts, so coming back to the home page shows them at once while they are read again;
    /// kept with the library and member they belong to, so another member's never show.
    @MainActor private static var shown: (key: String, photoYears: [String: Int], slides: [HomeSlide]) = ("", [:], [])
    @State private var shownKey = HomePage.shown.key
    @State private var storedYears: [String: Int] = HomePage.shown.photoYears
    @State private var storedSlides: [HomeSlide] = HomePage.shown.slides
    /// The card's outing as read for it, when it is not the one open on the outings page (that one's own state is used);
    /// the last reading is kept, so coming back shows it at once (not "正在读取原片…") while it is read again.
    @MainActor private static var lastProgress: OutingsModel.Progress?
    @State private var cardProgress: OutingsModel.Progress? = HomePage.lastProgress
    /// The member is still at the three first steps (a library begun with the setup assistant).
    private var beginning: Bool { _ = stepsFinished; return FirstSteps.isOpen(model.snapshot?.manifest.libraryID, model.selectedPersonID) }
    @State private var stepsFinished = 0
    @State private var figures = HomeFigures()
    private var memberKey: String { (model.snapshot?.manifest.libraryID.uuidString ?? "") + "|" + (model.selectedPersonID?.uuidString ?? "") }
    /// The member's finished photos by the year they were taken, counted in the library (not from the cover's candidates).
    private var photoYears: [String: Int] { shownKey == memberKey ? storedYears : [:] }
    private var slides: [HomeSlide] { shownKey == memberKey ? Array(storedSlides.filter { !unreadable.contains($0.photo.id) }.prefix(HomeCarousel.size - (review == nil ? 0 : 1))) : [] }
    /// The year in review: the first of the five, once the year has three weeks with an outing.
    private var review: ReviewCover? { model.reviewCoverKey == memberKey ? model.reviewCover : nil }
    /// Cover photos whose file cannot be read now; with none left the cover is the map of the year.
    @State private var unreadable: Set<UUID> = []
    @ObservedObject private var contents = PhotoContents.shared
    /// The cover photo on screen; the arrow keys and the dots move it.
    @State private var slideIndex = 0
    @FocusState private var pageFocused: Bool
    @State private var error: String?
    @State private var width: CGFloat = 900
    @State private var height: CGFloat = 800
    @Environment(\.atlasPageInset) private var inset
    @Environment(\.atlasContentMaxWidth) private var contentLimit
    @Environment(\.atlasOpenSettings) private var openSettings

    var body: some View {
        Group {
            if beginning {
                FirstStepsView(outings: outings) { stepsFinished += 1 }
            } else if model.isLibraryEmpty, outings.outings.isEmpty {
                BrowseEmptyState(title: L("从一份 eBird 清单开始"), symbol: "house", message: L("每份清单成为一次出行，原片和成片随后按日期归入。")) { imports }
            } else if (outings.loading && outings.outings.isEmpty) || (browser.loading && browser.cards.isEmpty) {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: AtlasStyle.Spacing.section) {
                        hero
                        // Half and half, each over four species tiles, at every window size.
                        HStack(alignment: .top, spacing: AtlasStyle.cardGap) {
                            nextStep.frame(maxWidth: .infinity)
                            milestone.frame(maxWidth: .infinity)
                        }
                        .frame(height: Self.rowHeight)
                        lifers
                        if let error { Text(error).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled) }
                    }
                    .atlasPagePadding().frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    width = max(320, (AtlasPageMetrics.contentWidth(size.width, limit: contentLimit) - inset * 2).rounded(.down)); height = size.height
                }
                // ← → step through the cover photos; only while the home page has the keyboard, so typing elsewhere is untouched.
                .focusable().focused($pageFocused).focusEffectDisabled()
                .onAppear { pageFocused = true }
                .onKeyPress(.leftArrow) { step(-1) }
                .onKeyPress(.rightArrow) { step(1) }
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .accessibilityIdentifier("page.dashboard")
        .task(id: "\(model.snapshot?.manifest.libraryID.uuidString ?? "")|\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)|\(model.isBusy)|\(stepsFinished)") { await reload() }
        .onChange(of: outings.originalsSeen) { _, _ in Task { await readCard() } }
        .onChange(of: contents.disks) { _, _ in unreadable = [] }
        // From the menu: onto its cover first, then open.
        .task(id: model.wantsReview) {
            guard model.wantsReview else { return }
            slideIndex = 0; try? await Task.sleep(for: .milliseconds(350)); model.wantsReview = false
            if let review { model.openReview(review, words: AnyView(HomeCoverWords.of(review))) }
        }
        .task(id: preference) {
            if let store = try? await model.workspace.library() { await browser.loadNames(preference.language(), store: store) }
            if model.reviewCover != nil { try? await refreshReview() }
        }
    }

    /// The grid under everything: species tiles across, half of them under each card above. Six where names are English:
    /// at eight a quarter of them were cut in the usual window, two thirds in the smallest.
    private var tiles: Int { width < 760 ? 4 : preference.language() == .english ? 6 : 8 }
    private var tileSide: CGFloat { (width - AtlasStyle.cardGap * CGFloat(tiles - 1)) / CGFloat(tiles) }
    private static let rowHeight: CGFloat = 80
    /// The page fills the window: the cover takes what the next-step row and the species row leave, within limits.
    private var coverHeight: CGFloat {
        let section = AtlasStyle.Spacing.section, stepRow = Self.rowHeight, speciesRow = 24 + 12 + tileSide + 6 + 20 + 18
        let rest = section * 2 + stepRow + section * 2 + speciesRow
        return min(720, max(240, (height - rest).rounded(.down)))
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        let count = slides.count + (review == nil ? 0 : 1)
        guard count > 1, model.review == nil else { return .ignored }
        slideIndex = (slideIndex + offset + count) % count
        return .handled
    }

    // MARK: The year

    private var speciesYears: [String] { figures.atlas(browser).years }
    private var year: String? { figures.year(browser, outings.outings, photoYears).year }
    private static var today: String { LifeMilestones.day.string(from: Date()) }
    private func captured(_ photo: Photo) -> String? { photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal }

    private var hero: some View {
        let told = figures.year(browser, outings.outings, photoYears), year = told.year, seen = told.seen, new = told.new, trips = told.trips
        return HomeCover(slides: slides, review: review, opening: model.opening, isReviewOpen: model.review != nil, openReview: openReview, index: $slideIndex, unreadable: { unreadable.insert($0); slideIndex = 0 }, height: coverHeight, title: year.map { L("\($0) 年") } ?? L("今年"),
                         coverShown: model.opening.pageIsReady,
                         numbers: HomeNumbers.numbers(seen: seen, new: new, outings: trips),
                         caption: caption, outing: outing(of:), open: { slide in
            guard let outing = outing(of: slide) else { return }
            model.outingRequest = .outing(outing.id); model.navigate(to: .outings)
        }, backdrop: slides.isEmpty ? year.flatMap { y in PlaceBackdrop.of(outings.outings.filter { $0.date.hasPrefix(y) }) } : nil)
    }
    /// The outing a photo was taken on, when it is clear which (see `OutingsModel.outing(of:)`). With two outings that
    /// day and no way to tell, the cover opens nothing rather than a guess.
    private func outing(of slide: HomeSlide) -> Outing? { outings.outing(of: slide.photo).outing }
    private func openReview(_ words: AnyView) { if let review { model.openReview(review, words: words) } }
    /// "普通鸬鹚 · 2026年11月19日": the species and the date. The place is one click away, on the outing itself.
    private func caption(_ slide: HomeSlide) -> Text? {
        guard let date = captured(slide.photo) else { return nil }
        let species = slide.taxon.map { AtlasTypesetting.text(browser.names($0, preference: preference).primary) }
        let parts = [species, Text(Self.monthDay(String(date.prefix(10))))].compactMap { $0 }
        return Text.run(parts, separator: " · ")
    }
    static func monthDay(_ day: String) -> String { OutingText.full(day) }

    static func shortPlace(_ name: String) -> String { shortPlaceName(name) }

    // MARK: Next step and the next milestone

    /// The one thing left on the latest complete checklist: setting the originals folder, photos to identify, else bursts
    /// to pick; with no outing at all, importing observations. Two lines: a small label, then the outing and what is left.
    private var nextStep: some View {
        var outing = HomeNextStep.outing(in: outings.outings), state: HomeNextStep
        if let outing, outing.id == outings.selectedID {
            // Open on the outings page too: its own state, which follows identifying as it goes.
            let pick = outings.pickProgress
            state = HomeNextStep.of(hasOuting: true, hasOriginalsSource: outings.originalsRoot != nil || !outings.outingFolders.isEmpty,
                                    // Not read yet, being read, or the originals folder being looked through: still reading.
                                    reading: outings.readingDetail || outings.isWorking || outings.readDetailID != outing.id, photos: outings.photos.count,
                                    open: outings.openGroups.reduce(0) { $0 + $1.photos.count }, looked: pick.looked, bursts: pick.total,
                                    works: outings.loneWorks.count, unnamed: outings.review?.unnamedWorkIDs.count ?? 0)
        } else if let outing, let read = cardProgress, read.outing == outing.id {
            state = HomeNextStep.of(hasOuting: true, hasOriginalsSource: read.hasOriginalsSource, reading: false, photos: read.photos,
                                    open: read.open, looked: read.looked, bursts: read.bursts, works: read.loneWorks, unnamed: read.unnamedWorks)
        } else {
            state = outing == nil ? .noOuting : .reading
        }
        if let other = HomeNextStep.earlier(than: outing, state: state, in: outings.outings, unfinished: outings.unfinished) { outing = other; state = .unfinished }
        let dot = state.pending ? AtlasStyle.Palette.amber : state == .done ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    // The day beside the label, so the place keeps its room: the cover above may show the same park on another day.
                    Text((state.pending ? L("下一步") : L("整理进度")) + (outing.map { " · " + OutingText.when($0, sharesDay: outings.sharesDay($0)) } ?? ""))
                        .font(AtlasStyle.Scale.label).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                }
                if let outing {
                    switch state {
                    case .identify(let photos), .identifyWorks(let photos):
                        // Full when there is room; narrower, the city goes, then the place itself.
                        nextLines(outing, L("尚有 \(photos) 张照片待鉴定"), short: L("\(photos) 张待鉴定"))
                    case .unfinished:
                        nextLines(outing, L("鉴定未完成"), short: L("鉴定未完成"))
                    case .pick(let bursts):
                        nextLines(outing, L("尚有 \(bursts) 组照片待选片"), short: L("\(bursts) 组待选片"))
                    case .noOriginalsFolder:
                        nextLines(outing, L("尚未设置原片文件夹"), short: L("未设原片文件夹"))
                    case .reading:
                        nextLines(outing, L("正在读取原片…"), short: L("正在读取…"))
                    case .noOriginals:
                        nextLines(outing, L("原片文件夹中没有本次出行的照片"), short: L("没有原片"))
                    case .done, .noOuting:
                        nextLines(outing, L("本次出行已整理完毕"), short: L("已整理完毕"))
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        nextLine(nil, L("导入 eBird 清单后，每份清单成为一次出行"), nil, title: L("尚无出行"))
                        nextLine(nil, "", nil, title: L("尚无出行"))
                    }
                }
            }
            Spacer(minLength: 8)
            // The button keeps its width: the line beside it gives way (shortened, then the place left out) instead.
            nextButton(state, outing).fixedSize()
        }
        .padding(.horizontal, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
    @ViewBuilder private func nextButton(_ state: HomeNextStep, _ outing: Outing?) -> some View {
        switch state {
        case .identify, .unfinished, .pick:
            let identify = { if case .pick = state { false } else { true } }()
            Button(identify ? L("继续鉴定") : L("继续选片")) {
                guard let outing else { return }
                model.outingRequest = identify ? .desk(outing.id) : .outing(outing.id); model.navigate(to: .outings)
            }
            .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).disabled(model.holdsPageActions)
            .accessibilityIdentifier("home.next")
        case .identifyWorks:
            Button(L("前往鉴定")) { model.openOrganize(.unidentified) }
                .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).disabled(model.holdsPageActions).accessibilityIdentifier("home.next")
        case .noOriginalsFolder:
            Button(L("打开设置")) { openSettings(.people) }
                .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).accessibilityIdentifier("home.settings")
        case .noOuting:
            Button(L("导入 eBird 清单")) { Task { await model.chooseObservationCSV() } }
                .buttonStyle(AtlasTintedButtonStyle(role: .pending)).disabled(model.isBusy)
                .accessibilityIdentifier("home.import")
        case .reading, .noOriginals, .done:
            Button(L("打开出行")) {
                guard let outing else { return }
                model.outingRequest = .outing(outing.id); model.navigate(to: .outings)
            }
            .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
        }
    }
    /// The outing's place and what is left: as the card narrows, the shorter wording, then the place shortened in its
    /// middle (it stays, so the outing can still be told).
    private func nextLines(_ outing: Outing, _ detail: String, short: String) -> some View {
        ViewThatFits(in: .horizontal) {
            nextLine(locationNameParts(outing.placeName).primary, detail, outing)
            // The park without its city reads better than both with their middles gone ("Aozor…l Park").
            nextLine(shortPlaceName(outing.placeName), short, outing)
            nextLine(shortPlaceName(outing.placeName), short, outing, squeezesPlace: true)
        }
    }
    private func nextLine(_ place: String?, _ detail: String, _ outing: Outing?, title: String? = nil, squeezesPlace: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let place, let outing {
                let name = Text(place).font(AtlasStyle.Scale.cardTitle.weight(.semibold)).lineLimit(1)
                if squeezesPlace { name.truncationMode(.middle).placeTypesetting(outing).atlasTooltip(place) } else { name.fixedSize().placeTypesetting(outing) }
            }
            if let title { Text(title).font(AtlasStyle.Scale.cardTitle.weight(.semibold)).lineLimit(1).fixedSize() }
            if !detail.isEmpty { Text(detail).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).fixedSize().layoutPriority(1) }
        }
    }
    /// The next round number on the life list and how far off it is; for a week after one is reached, that species instead.
    private var milestone: some View {
        let person = browser.numberingPerson?.id
        let atlas = figures.atlas(browser), count = person == nil ? 0 : atlas.numbered.count
        let recent = LifeMilestones.recent(atlas.reached, today: Self.today)
        let next = LifeMilestones.next(after: count)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    // Blue, ahead or reached: it is one's own count and waits for nothing. Amber on this page is the next step alone.
                    Circle().fill(AtlasStyle.Palette.blue).frame(width: 7, height: 7)
                    Text(recent == nil ? L("下一个里程碑") : L("刚达成里程碑")).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft)
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if let recent {
                        Text.run([Text(L("第 \(recent.count) 种 · ")), AtlasTypesetting.text(browser.names(recent.card.taxon, preference: preference).primary)])
                            .font(AtlasStyle.Scale.cardTitle.weight(.semibold)).lineLimit(1)
                        if let date = recent.date {
                            let place = outings.outings.first { $0.date == date }.map { AtlasTypesetting.text(locationNameParts($0.placeName).primary, region: $0.regionCode) }
                            Text.run([Text(Self.monthDay(date)), place].compactMap { $0 }, separator: " · ").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                        }
                    } else {
                        Text(L("\(next) 种")).font(AtlasStyle.Scale.cardTitle.weight(.semibold)).monospacedDigit()
                        Text(L("还差 \(next - count) 种")).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let recent {
                Button(L("查看物种")) { open(recent.card) }
                    .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).disabled(model.holdsPageActions)
            } else {
                // How far, without its numbers: "还差 15 种" beside it is the same said once.
                Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in Capsule().fill(AtlasStyle.Palette.blue).frame(width: max(6, g.size.width * CGFloat(count) / CGFloat(next))) }
                    }
                    .frame(minWidth: 60, maxWidth: 150).frame(height: 6)
                .padding(.trailing, 8)
                // The whole climb, with every milestone on it, is on the statistics page.
                Button(L("查看统计")) { model.statisticsYear = nil; model.navigate(to: .statistics) }
                    .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).disabled(model.holdsPageActions)
                    .accessibilityIdentifier("home.statistics")
            }
        }
        .padding(.horizontal, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .combine).accessibilityIdentifier("home.milestone")
    }

    // MARK: Recently added

    private var lifers: some View {
        let columns = tiles, recent = Array(figures.atlas(browser).numbered.prefix(columns))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("最近加入图鉴")).font(AtlasStyle.Scale.section)
                // Not in the first year, when the cover says the same number.
                if browser.cards.count != figures.year(browser, outings.outings, photoYears).seen {
                    Text(L("共 \(browser.cards.count) 种")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                }
                Spacer(minLength: 8)
                // Beside "共 86 种": all of them, whatever was filtered there last. The rail still goes back to it as it was left.
                Button(L("打开图鉴")) { showAll() }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).disabled(model.holdsPageActions)
            }
            if recent.isEmpty {
                Text(L("图鉴中尚无物种。导入 eBird 清单，或鉴定照片。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AtlasStyle.cardGap, alignment: .top), count: columns), alignment: .leading, spacing: AtlasStyle.cardGap) {
                    ForEach(recent, id: \.0.id) { card, number in
                        HomeSpeciesTile(card: card, picture: browser.picture(card), number: number, name: browser.names(card.taxon, preference: preference).primary) { open(card) }
                    }
                }
            }
        }
    }
    private func showAll() {
        browser.showAll(); model.selectedSpeciesID = nil
        model.navigate(to: .species)
    }
    /// The species page, with nothing filtered away behind it.
    private func open(_ card: LifeDexCardRecord) {
        browser.showAll()
        browser.update { $0.selectedID = card.id; $0.path = [card.id] }
        model.selectedSpeciesID = card.id
        model.navigate(to: .species)
    }

    // MARK: Loading

    private func reload() async {
        guard let snapshot = model.snapshot, !model.isBusy else { return }
        if beginning { model.opening.pageIsReady(); return }
        browser.personID = model.selectedPersonID
        let key = memberKey
        // The outings list first, so the species and the cover need not wait for the open outing's photos, which the
        // next step reads last.
        await outings.load(model, detail: false)
        do {
            let store = try await model.workspace.library()
            await browser.load(store: store, root: snapshot.root, people: snapshot.people)
            var filter = PhotoBrowseFilter(); filter.mediaRole = .personal; filter.personID = model.selectedPersonID
            let counts = try await store.photoCountsByCaptureYear(filter)
            let photos = try await store.browsePhotos(filter, limit: 500).photos
            let year = HomeYear.latest(outingDates: outings.outings.map(\.date), photoYears: Array(counts.keys), speciesYears: speciesYears)
            // The year's landscape works, best first (featured, then stars, as the browse order gives them); with none that
            // year, the latest ones. One photo per species from the best thirty (photos of a named species before the
            // rest, so a landscape only fills in when there are too few birds), then today's five of those.
            let landscape = photos.filter { photo in (photo.fields.pixelWidth ?? 1) >= (photo.fields.pixelHeight ?? 0) }
            let inYear = year.map { y in landscape.filter { captured($0)?.hasPrefix(y) == true } } ?? []
            let pool = inYear.isEmpty ? landscape.sorted { (captured($0) ?? "") > (captured($1) ?? "") } : inYear
            var species = Set<UUID>(), distinct: [HomeSlide] = []
            for photo in pool.prefix(30) {
                let taxon = try? await store.photoDetail(id: photo.id).taxa.first?.taxon
                if let taxon, !species.insert(taxon.id).inserted { continue }
                distinct.append(HomeSlide(photo: photo, taxon: taxon))
            }
            guard !Task.isCancelled else { return }
            let named = distinct.filter { $0.taxon != nil }, unnamed = distinct.filter { $0.taxon == nil }
            let ordered = named.count >= HomeCarousel.size ? named : named + unnamed.prefix(HomeCarousel.size - named.count)
            let today = HomeCarousel.daily(ordered, day: HomeCarousel.dayNumber())
            if today.map(\.photo.id) != slides.map(\.photo.id) { slideIndex = 0 }
            guard key == memberKey else { return }
            try await refreshReview()
            guard !Task.isCancelled, key == memberKey else { return }
            storedYears = counts; storedSlides = today; shownKey = key; error = nil
            Self.shown = (key, counts, today)
            // With a cover the window opens on it (see `hero`).
            if today.isEmpty, review == nil { model.opening.pageIsReady() }
        } catch { if !Task.isCancelled { self.error = model.describe(error); model.opening.pageIsReady() } }
        guard !Task.isCancelled, key == memberKey, let outing = HomeNextStep.outing(in: outings.outings) else { return }
        if outing.id == outings.selectedID { await outings.loadDetail() } else { await readCard() }
    }
    /// The year in review, worked out anew. The same year with the same photos and names keeps its cover.
    private func refreshReview() async throws {
        let key = memberKey, today = Self.today
        var made: ReviewContent?
        if let year = YearReview.season(today) { made = try await ReviewContent.make(model, outings: outings, browser: browser, year: year, today: today, preference: preference) }
        guard !Task.isCancelled, key == memberKey, model.review == nil, model.reviewCoverKey != key || made?.signature != model.reviewCover?.content.signature else { return }
        model.reviewCover = made.map { ReviewCover($0) }; model.reviewCoverKey = key
    }
    /// The card's outing, read on its own; the one open on the outings page is read through that page's state instead.
    private func readCard() async {
        let key = memberKey
        guard let outing = HomeNextStep.outing(in: outings.outings), outing.id != outings.selectedID else { return }
        if let read = await outings.progress(of: outing), !Task.isCancelled, key == memberKey { cardProgress = read; Self.lastProgress = read }
    }

    private var imports: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AtlasStyle.Spacing.small) { importObservations; importPhoto }
            VStack(spacing: AtlasStyle.Spacing.small) { importObservations; importPhoto }
        }.disabled(model.isBusy)
    }
    private var importPhoto: some View {
        Button(L("添加成片")) { Task { await model.chooseWorksToAdd() } }
            .buttonStyle(AtlasTintedButtonStyle()).accessibilityIdentifier("overview.import.photos")
    }
    private var importObservations: some View {
        Button(L("导入 eBird 清单")) { Task { await model.chooseObservationCSV() } }
            .buttonStyle(AtlasTintedButtonStyle(role: .main)).accessibilityIdentifier("overview.import.observations")
    }
}

/// A recently added species: its photo cut around the bird, or the small feather of its year when there is none yet.
private struct HomeSpeciesTile: View {
    let card: LifeDexCardRecord
    /// A confirmed original shown while the species has no finished photo.
    let picture: LifeDexBrowserModel.Picture?
    let number: Int
    let name: String
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        switch picture {
                        case .work(let photo, let crop): StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: 640, focus: .card, crop: crop).allowsHitTesting(false)
                        case .original(let cover): OriginalCoverImage(cover: cover, pixels: 640)
                        case nil:
                            AtlasPlume(year: AtlasPlume.year(of: card))
                        }
                    }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(AtlasStyle.Palette.ink.opacity(picture == nil ? 0.06 : 0), lineWidth: 1) }
                    .atlasPhotoHover(radius: AtlasStyle.Radius.card, empty: picture == nil)
                // The name has its line to itself (beside the number, most English names were cut); on the narrowest tiles the
                // number gives way to the date.
                CardName(name: AtlasTypesetting.text(name).font(AtlasStyle.Scale.body.weight(.semibold)), full: name)
                ViewThatFits(in: .horizontal) {
                    // Measured by the longest date, so either every tile shows its number or none does.
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(OutingText.full("2026-12-28")).hidden().overlay(alignment: .leading) { firstDate.fixedSize() }
                        Spacer(minLength: 4); numeral
                    }
                    if card.firstDate != nil { firstDate } else { numeral }
                }
                .font(AtlasStyle.Scale.supporting).monospacedDigit().lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel(L("\(name)，No.\(number)"))
    }
    @ViewBuilder private var firstDate: some View {
        if let date = card.firstDate { Text(OutingText.full(String(date.prefix(10)))).foregroundStyle(AtlasStyle.Palette.soft) }
    }
    private var numeral: some View { Text(String(format: "%04d", number)).fontWeight(.semibold).foregroundStyle(AtlasStyle.Palette.number) }
}

/// The cover: today's photos one after another (a slow cross-fade every few seconds, held while the pointer rests on it),
/// the year and its numbers over the lower left, and what the photo shows at the lower right. Under the pointer it lightens
/// a little and takes a thin white edge like the other photos; a click opens the outing the photo was taken on.
private struct HomeCover: View {
    let slides: [HomeSlide]
    let review: ReviewCover?
    let opening: OpeningModel
    let isReviewOpen: Bool
    let openReview: (AnyView) -> Void
    @Binding var index: Int
    let unreadable: (UUID) -> Void
    let height: CGFloat
    let title: String
    let coverShown: () -> Void
    let numbers: [(Int, String)]
    let caption: (HomeSlide) -> Text?
    let outing: (HomeSlide) -> Outing?
    let open: (HomeSlide) -> Void
    /// Shown when the year has no photos: a map of the places visited in it.
    var backdrop: PlaceBackdrop? = nil
    @State private var hovered = false
    /// The slides on screen, the current one last: it fades in over the one before, which stays whole beneath until then. (With
    /// one fading out as the other faded in, both were half there halfway, and the plate behind showed through as a dip.)
    @State private var stack: [Int] = []
    @State private var settling: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The review comes before the photos.
    private var first: Int { review == nil ? 0 : 1 }
    private var count: Int { slides.count + first }
    private var onReview: Bool { review != nil && index == 0 }
    private var current: HomeSlide? { onReview ? nil : slides.indices.contains(index - first) ? slides[index - first] : slides.first }
    private var opens: Bool { onReview || current.flatMap(outing) != nil }
    var body: some View {
        let plain = slides.isEmpty && backdrop == nil && review == nil
        return ZStack(alignment: .bottomLeading) {
            ZStack {
                if slides.isEmpty { if let backdrop { backdrop } else { AtlasStyle.Palette.card } }
                if let review { ReviewCoverArt(cover: review, opening: opening, turn: onReview && !isReviewOpen, shown: onReview ? coverShown : nil).modifier(turning(0)) }
                ForEach(Array(slides.enumerated()), id: \.element.photo.id) { i, slide in
                    StoredPhotoImage(photoID: slide.photo.id, fill: true, targetPixelSize: 2400, focus: .cover, shown: i + first == index ? coverShown : nil, unreadable: { unreadable(slide.photo.id) })
                        // Darkened along the bottom, where both the numbers and the caption sit, so white text reads even over a white sky.
                        .overlay { HomeCoverShade() }
                        .modifier(turning(i + first))
                }
            }
            .onAppear { stack = [index] }
            .onChange(of: index) { _, new in
                stack = HomeCarousel.stack(stack, entering: new)
                settling?.cancel()
                settling = Task { try? await Task.sleep(for: .seconds(HomeCarousel.fade + 0.1)); if !Task.isCancelled { stack = [new] } }
            }
            .frame(maxWidth: .infinity).frame(height: height).clipped()
            .overlay { if !plain, slides.isEmpty, review == nil { HomeCoverShade() } }
            if onReview, let review { HomeCoverWords.of(review) }
            else { HomeCoverWords(title: title, numbers: numbers, plain: plain, foot: count > 1 ? 35 : 28, trailing: current.flatMap(caption).map { AnyView($0.font(AtlasStyle.Scale.supporting).foregroundStyle(.white.opacity(0.9)).lineLimit(1)) }) }
        }
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .brightness(opens && hovered ? AtlasPhotoLight.brightness : 0)
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(Color.white.opacity(opens && hovered ? AtlasPhotoLight.edge : 0), lineWidth: AtlasPhotoLight.width).allowsHitTesting(false) }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { review?.frame = $0 }
        .onChange(of: review.map(ObjectIdentifier.init)) { old, _ in if old == nil { index = 0 } }
        .onTapGesture { if onReview, let review { openReview(AnyView(HomeCoverWords.of(review))) } else if let current { open(current) } }
        .modifier(HomeCoverPress(enabled: opens))
        // Over the cover rather than in it: a press on a dot is not one on the photo, which would darken under it.
        .overlay(alignment: .bottom) {
            if count > 1 {
                HomeCarouselDots(count: count, index: $index, paused: hovered || isReviewOpen, auto: !reduceMotion).padding(.bottom, 16)
            }
        }
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine).accessibilityIdentifier("home.season")
    }
}

private extension HomeCover {
    /// Fades in over the one before it, which stays whole beneath until then.
    func turning(_ i: Int) -> Turning { Turning(on: i == index, under: stack.firstIndex(of: i), top: count, still: reduceMotion) }
    struct Turning: ViewModifier {
        let on: Bool, under: Int?, top: Int, still: Bool
        func body(content: Content) -> some View {
            content.opacity(on || under != nil ? 1 : 0).animation(still || !on ? nil : .easeInOut(duration: HomeCarousel.fade), value: on).zIndex(on ? Double(top) : Double(under ?? -1))
        }
    }
}
private struct HomeCoverShade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.34), location: 0.4), .init(color: .clear, location: 0.76)], startPoint: .bottom, endPoint: .top).allowsHitTesting(false)
    }
}
/// The year and its numbers over the lower left, and something at the lower right on the same line of text.
struct HomeCoverWords: View {
    let title: String
    let numbers: [(Int, String)]
    var plain = false
    /// The dots have a line of their own below, so they stay in the middle however long the numbers get.
    let foot: CGFloat
    let trailing: AnyView?
    /// What the review's cover says: the same line about its own year, and that there is more behind it.
    @MainActor static func of(_ cover: ReviewCover) -> HomeCoverWords {
        let review = cover.content.review, t = review.totals
        return HomeCoverWords(title: L("\(String(review.year)) 年"), numbers: HomeNumbers.numbers(seen: t.species, new: t.new, outings: t.outings), foot: 35, trailing: AnyView(ReviewCoverPill()))
    }
    var body: some View {
        let strong: Color = plain ? AtlasStyle.Palette.ink : .white, quiet: Color = plain ? AtlasStyle.Palette.soft : .white.opacity(0.85)
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(AtlasStyle.Scale.banner).foregroundStyle(strong)
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                ForEach(numbers, id: \.1) { value, unit in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(value.grouped).font(AtlasStyle.Scale.metric).monospacedDigit().foregroundStyle(strong)
                        Text(unit).font(AtlasStyle.Scale.body).foregroundStyle(quiet)
                    }.fixedSize()
                }
                Spacer(minLength: 0)
                trailing
            }
        }
        .padding(.horizontal, 28).padding(.bottom, foot).shadow(color: .black.opacity(plain ? 0 : 0.35), radius: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

/// One dot per photo; the current one is a short bar that fills over the photo's time, and stops while the cover is
/// under the pointer. A dot jumps to its photo. With reduced motion nothing advances on its own and the bar stays full.
private struct HomeCarouselDots: View {
    let count: Int
    @Binding var index: Int
    let paused: Bool
    let auto: Bool
    @State private var elapsed: Double = 0
    @State private var hoveredDot: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let tick = 1.0 / 30
    private let timer = Timer.publish(every: tick, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                Group {
                    if i == index {
                        Capsule().fill(.white.opacity(hoveredDot == i ? 0.5 : 0.35)).frame(width: 30, height: 6)
                            .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: auto ? max(6, 30 * elapsed / HomeCarousel.interval) : 30, height: 6) }
                    } else {
                        // Under the pointer a dot turns solid and grows a little, like every other thing that can be clicked.
                        Circle().fill(.white.opacity(hoveredDot == i ? 1 : 0.5)).frame(width: hoveredDot == i ? 8 : 6, height: hoveredDot == i ? 8 : 6)
                    }
                }
                .frame(minWidth: 8).padding(.horizontal, 2).frame(height: 22).contentShape(.rect)
                .onHover { inside in hoveredDot = inside ? i : (hoveredDot == i ? nil : hoveredDot) }
                .onTapGesture { index = i; elapsed = 0 }
            }
        }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hoveredDot)
        .onChange(of: index) { _, _ in elapsed = 0 }
        .onReceive(timer) { _ in
            guard auto, !paused else { return }
            elapsed += Self.tick
            if elapsed >= HomeCarousel.interval { elapsed = 0; index = (index + 1) % count }
        }
        .accessibilityHidden(true)
    }
}

/// The home cover darkens a little while pressed when a click opens its outing, like every photo that opens something.
private struct HomeCoverPress: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.atlasPhotoPress() } else { content }
    }
}
