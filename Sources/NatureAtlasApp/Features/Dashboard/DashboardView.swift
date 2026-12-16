import Combine
import NatureAtlasCore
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
    /// Days since 1970 on the local calendar, so the set changes at local midnight.
    static func dayNumber(_ date: Date = Date()) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: Date(timeIntervalSince1970: 0)), to: calendar.startOfDay(for: date)).day ?? 0
    }
}

/// The year the home page opens on: the latest with anything in it, an outing, a finished photo or a species first seen,
/// so early in a new year it is still last year until something happens. Not the atlas alone: before any species has its
/// number, the outings and photos already have a year.
enum HomeYear {
    static func latest(outingDates: [String], photoYears: [String], speciesYears: [String]) -> String? {
        (outingDates.map { String($0.prefix(4)) } + photoYears + speciesYears).filter { $0.count == 4 && Int($0) != nil }.max()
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
    case pick(bursts: Int)
    case reading
    /// The originals were read and none belong to this outing.
    case noOriginals
    case done

    static func of(hasOuting: Bool, hasOriginalsSource: Bool, reading: Bool, photos: Int, open: Int, looked: Int, bursts: Int) -> Self {
        guard hasOuting else { return .noOuting }
        guard hasOriginalsSource else { return .noOriginalsFolder }
        if open > 0 { return .identify(photos: open) }
        if bursts > looked { return .pick(bursts: bursts - looked) }
        if photos == 0 { return reading ? .reading : .noOriginals }
        return .done
    }
    /// The outing the card is about: the latest complete checklist, whichever outing is open on the outings page.
    static func outing(in outings: [Outing]) -> Outing? { Outing.latestComplete(outings) }
    /// Something for the person to do (amber, "下一步").
    var pending: Bool {
        switch self { case .noOuting, .noOriginalsFolder, .identify, .pick: true; case .reading, .noOriginals, .done: false }
    }
}

struct HomeSlide {
    let photo: Photo
    let taxon: Taxon?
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
    private var memberKey: String { (model.snapshot?.manifest.libraryID.uuidString ?? "") + "|" + (model.selectedPersonID?.uuidString ?? "") }
    /// The member's finished photos by the year they were taken, counted in the library (not from the cover's candidates).
    private var photoYears: [String: Int] { shownKey == memberKey ? storedYears : [:] }
    private var slides: [HomeSlide] { shownKey == memberKey ? storedSlides : [] }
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
            } else if model.isLibraryEmpty {
                BrowseEmptyState(title: "从一份 eBird 清单开始", symbol: "binoculars", message: "每份清单成为一次出行，原片和成片随后按日期归入。") { imports }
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
        .task(id: preference) { if let store = try? await model.workspace.library() { await browser.loadNames(preference.language(), store: store) } }
    }

    /// The grid under everything: eight species tiles across (four when narrow); two tiles make one column of four.
    private var tiles: Int { width >= 760 ? 8 : 4 }
    private var tileSide: CGFloat { (width - AtlasStyle.cardGap * CGFloat(tiles - 1)) / CGFloat(tiles) }
    private static let rowHeight: CGFloat = 80
    /// The page fills the window: the cover takes what the next-step row and the species row leave, within limits.
    private var coverHeight: CGFloat {
        let section = AtlasStyle.Spacing.section, stepRow = Self.rowHeight, speciesRow = 24 + 12 + tileSide + 6 + 20 + 18
        let rest = section * 2 + stepRow + section * 2 + speciesRow
        return min(720, max(300, (height - rest).rounded(.down)))
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        guard slides.count > 1 else { return .ignored }
        slideIndex = (slideIndex + offset + slides.count) % slides.count
        return .handled
    }

    // MARK: The year

    private var speciesYears: [String] {
        browser.cards.flatMap { card in (browser.sightings(of: card)?.years ?? []).union(card.firstDate.map { [String($0.prefix(4))] } ?? []) }
    }
    private var year: String? { HomeYear.latest(outingDates: outings.outings.map(\.date), photoYears: Array(photoYears.keys), speciesYears: speciesYears) }
    private static var today: String { LifeMilestones.day.string(from: Date()) }
    private func captured(_ photo: Photo) -> String? { photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal }

    private var hero: some View {
        let cards = browser.cards, year = year
        let seen = year.map { y in cards.filter { browser.sightings(of: $0)?.years.contains(y) == true || $0.firstDate?.hasPrefix(y) == true }.count } ?? 0
        let new = year.map { y in cards.filter { $0.firstDate?.hasPrefix(y) == true }.count } ?? 0
        let trips = year.map { y in outings.outings.filter { $0.date.hasPrefix(y) }.count } ?? 0
        let finished = year.flatMap { photoYears[$0] } ?? 0
        return HomeCover(slides: slides, index: $slideIndex, height: coverHeight, title: year.map { "\($0) 年" } ?? "今年",
                         coverShown: model.opening.pageIsReady,
                         // The works are counted once read: until then the number is left out, not shown as 0.
                         numbers: [(seen, "种"), (new, "种新增"), (trips, "次出行")] + (shownKey == memberKey ? [(finished, "张成片")] : []),
                         caption: caption, outing: outing(of:), open: { slide in
            guard let outing = outing(of: slide) else { return }
            model.outingRequest = .outing(outing.id); model.navigate(to: .outings)
        }, backdrop: slides.isEmpty ? year.flatMap { y in PlaceBackdrop.of(outings.outings.filter { $0.date.hasPrefix(y) }) } : nil)
    }
    /// The outing a photo was taken on, when it is clear which (see `OutingsModel.outing(of:)`). With two outings that
    /// day and no way to tell, the caption leaves the place out and the cover opens nothing rather than a guess.
    private func outing(of slide: HomeSlide) -> Outing? { outings.outing(of: slide.photo).outing }
    /// "普通鸬鹚 · 上野恩賜公園 · 11月19日": the species, the place of that day's outing (its last part) and the date.
    private func caption(_ slide: HomeSlide) -> Text? {
        guard let date = captured(slide.photo) else { return nil }
        let place = outing(of: slide).map { AtlasTypesetting.text(locationNameParts($0.placeName).primary, region: $0.regionCode) }
        let species = slide.taxon.map { AtlasTypesetting.text(browser.names($0, preference: preference).primary) }
        let parts = [species, place, Text(Self.monthDay(String(date.prefix(10))))].compactMap { $0 }
        // Each part in its own language (a Japanese place keeps its Japanese glyphs), joined by quiet dots.
        return Text.run(parts, separator: " · ")
    }
    static func monthDay(_ day: String) -> String { OutingText.full(day) }

    static func shortPlace(_ name: String) -> String { shortPlaceName(name) }

    // MARK: Next step and the next milestone

    /// The one thing left on the latest complete checklist: setting the originals folder, photos to identify, else bursts
    /// to pick; with no outing at all, importing observations. Two lines: a small label, then the outing and what is left.
    private var nextStep: some View {
        let outing = HomeNextStep.outing(in: outings.outings)
        let state: HomeNextStep
        if let outing, outing.id == outings.selectedID {
            // Open on the outings page too: its own state, which follows identifying as it goes.
            let pick = outings.pickProgress
            state = HomeNextStep.of(hasOuting: true, hasOriginalsSource: outings.originalsRoot != nil || !outings.outingFolders.isEmpty,
                                    // Not read yet, being read, or the originals folder being looked through: still reading.
                                    reading: outings.readingDetail || outings.isWorking || outings.readDetailID != outing.id, photos: outings.photos.count,
                                    open: outings.openGroups.reduce(0) { $0 + $1.photos.count }, looked: pick.looked, bursts: pick.total)
        } else if let outing, let read = cardProgress, read.outing == outing.id {
            state = HomeNextStep.of(hasOuting: true, hasOriginalsSource: read.hasOriginalsSource, reading: false, photos: read.photos,
                                    open: read.open, looked: read.looked, bursts: read.bursts)
        } else {
            state = outing == nil ? .noOuting : .reading
        }
        let dot = state.pending ? AtlasStyle.Palette.amber : state == .done ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    // The day beside the label, so the place keeps its room: the cover above may show the same park on another day.
                    Text((state.pending ? "下一步" : "整理进度") + (outing.map { " · " + OutingText.when($0, sharesDay: outings.sharesDay($0)) } ?? ""))
                        .font(AtlasStyle.Scale.label).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                }
                if let outing {
                    switch state {
                    case .identify(let photos):
                        // Full when there is room; narrower, the city goes, then the place itself.
                        nextLines(outing, "还有 \(photos) 张照片待鉴定", short: "\(photos) 张待鉴定")
                    case .pick(let bursts):
                        nextLines(outing, "还有 \(bursts) 组照片待挑选", short: "\(bursts) 组待挑选")
                    case .noOriginalsFolder:
                        nextLines(outing, "尚未设置原片总目录", short: "未设原片目录")
                    case .reading:
                        nextLines(outing, "正在读取原片…", short: "读取中…")
                    case .noOriginals:
                        nextLines(outing, "原片目录中没有本次出行的照片", short: "没有原片")
                    case .done, .noOuting:
                        nextLines(outing, "本次出行已整理完毕", short: "已整理完毕")
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        nextLine(nil, "导入 eBird 记录后按日期和地点分成出行", nil, title: "尚无出行")
                        nextLine(nil, "", nil, title: "尚无出行")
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
        case .identify, .pick:
            let identify = { if case .identify = state { true } else { false } }()
            Button(identify ? "继续鉴定" : "继续选片") {
                guard let outing else { return }
                model.outingRequest = identify ? .desk(outing.id) : .outing(outing.id); model.navigate(to: .outings)
            }
            .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)).disabled(model.holdsPageActions)
            .accessibilityIdentifier("home.next")
        case .noOriginalsFolder:
            Button("打开设置") { openSettings() }
                .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)).accessibilityIdentifier("home.settings")
        case .noOuting:
            Button("导入观察记录") { Task { await model.chooseObservationCSV() } }
                .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)).disabled(model.isBusy)
                .accessibilityIdentifier("home.import")
        case .reading, .noOriginals, .done:
            Button("打开出行") {
                guard let outing else { return }
                model.outingRequest = .outing(outing.id); model.navigate(to: .outings)
            }
            .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue))
        }
    }
    /// The outing's place and what is left: as the card narrows, the shorter wording, then the place shortened in its
    /// middle (it stays, so the outing can still be told).
    private func nextLines(_ outing: Outing, _ detail: String, short: String) -> some View {
        ViewThatFits(in: .horizontal) {
            nextLine(locationNameParts(outing.placeName).primary, detail, outing)
            nextLine(locationNameParts(outing.placeName).primary, short, outing, squeezesPlace: true)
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
        let count = person.map { id in browser.cards.filter { $0.number(personID: id) != nil }.count } ?? 0
        let recent = LifeMilestones.recent(LifeMilestones.reached(in: browser.cards, personID: person), today: Self.today)
        let next = LifeMilestones.next(after: count)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    // Amber while it is still ahead (as unfinished progress is everywhere), blue once reached.
                    Circle().fill(recent == nil ? AtlasStyle.Palette.amber : AtlasStyle.Palette.blue).frame(width: 7, height: 7)
                    Text(recent == nil ? "下一个里程碑" : "刚达成里程碑").font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft)
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if let recent {
                        Text.run([Text("第 \(recent.count) 种 · "), AtlasTypesetting.text(browser.names(recent.card.taxon, preference: preference).primary)])
                            .font(AtlasStyle.Scale.cardTitle.weight(.semibold)).lineLimit(1)
                        if let date = recent.date {
                            let place = outings.outings.first { $0.date == date }.map { AtlasTypesetting.text(locationNameParts($0.placeName).primary, region: $0.regionCode) }
                            Text.run([Text(Self.monthDay(date)), place].compactMap { $0 }, separator: " · ").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                        }
                    } else {
                        Text("\(next) 种").font(AtlasStyle.Scale.cardTitle.weight(.semibold)).monospacedDigit()
                        Text("还差 \(next - count) 种").font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let recent {
                Button("查看物种") { open(recent.card) }
                    .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue)).disabled(model.holdsPageActions)
            } else {
                VStack(alignment: .trailing, spacing: 6) {
                    Text("\(count) / \(next)").font(AtlasStyle.Scale.supporting.weight(.medium)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                    Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08))
                        .overlay(alignment: .leading) {
                            GeometryReader { g in Capsule().fill(AtlasStyle.Palette.amber).frame(width: max(6, g.size.width * CGFloat(count) / CGFloat(next))) }
                        }
                        .frame(maxWidth: 150).frame(height: 6)
                }
                .frame(minWidth: 60, maxWidth: 150)
                .padding(.trailing, 8)
                // The whole climb, with every milestone on it, is on the statistics page.
                Button("查看统计") { model.statisticsYear = nil; model.navigate(to: .statistics) }
                    .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)).disabled(model.holdsPageActions)
                    .accessibilityIdentifier("home.statistics")
            }
        }
        .padding(.horizontal, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .combine).accessibilityIdentifier("home.milestone")
    }

    // MARK: Recently added

    private var lifers: some View {
        let person = browser.numberingPerson, columns = tiles
        let recent = Array(browser.cards.compactMap { card in person.flatMap { card.number(personID: $0.id) }.map { (card, $0) } }
            .sorted { $0.1 > $1.1 }.prefix(columns))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("最近加入图鉴").font(AtlasStyle.Scale.section)
                Text("共 \(browser.cards.count) 种").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                Spacer(minLength: 8)
                // Beside "共 86 种": all of them, whatever was filtered there last. The rail still goes back to it as it was left.
                Button("打开图鉴") { showAll() }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue)).disabled(model.holdsPageActions)
            }
            if recent.isEmpty {
                Text("尚未收录物种。导入 eBird 清单，或在出行中确认照片。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AtlasStyle.cardGap, alignment: .top), count: columns), alignment: .leading, spacing: AtlasStyle.cardGap) {
                    ForEach(recent, id: \.0.id) { card, number in
                        HomeSpeciesTile(card: card, original: browser.originalCover(card), number: number, name: browser.names(card.taxon, preference: preference).primary) { open(card) }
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
            storedYears = counts; storedSlides = today; shownKey = key; error = nil
            Self.shown = (key, counts, today)
            // With a cover the window opens on it (see `hero`).
            if today.isEmpty { model.opening.pageIsReady() }
        } catch { if !Task.isCancelled { self.error = model.describe(error); model.opening.pageIsReady() } }
        // The card's outing: read through the outings page's own state when it is the one open there, else on its own.
        guard !Task.isCancelled, key == memberKey, let outing = HomeNextStep.outing(in: outings.outings) else { return }
        if outing.id == outings.selectedID { await outings.loadDetail() }
        else if let read = await outings.progress(of: outing), !Task.isCancelled, key == memberKey { cardProgress = read; Self.lastProgress = read }
    }

    private var imports: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AtlasStyle.Spacing.small) { importObservations; importPhoto }
            VStack(spacing: AtlasStyle.Spacing.small) { importObservations; importPhoto }
        }.disabled(model.isBusy)
    }
    private var importPhoto: some View {
        Button("添加成片") { Task { await model.chooseWorksToAdd() } }
            .buttonStyle(AtlasTintedButtonStyle()).accessibilityIdentifier("overview.import.photos")
    }
    private var importObservations: some View {
        Button("导入 eBird 清单") { Task { await model.chooseObservationCSV() } }
            .buttonStyle(AtlasTintedButtonStyle()).accessibilityIdentifier("overview.import.observations")
    }
}

/// A recently added species: its photo cut around the bird, or a quiet tile with a bird outline when there is none yet.
private struct HomeSpeciesTile: View {
    let card: LifeDexCardRecord
    /// A confirmed original shown while the species has no finished photo.
    let original: OriginalCover?
    let number: Int
    let name: String
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let photo = card.representativePhoto {
                            StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 640, focus: .card).allowsHitTesting(false)
                        } else if let original {
                            OriginalCoverImage(cover: original, pixels: 640)
                        } else {
                            AtlasStyle.Palette.card.overlay { AtlasIcon(symbol: "bird", size: 25).foregroundStyle(AtlasStyle.Palette.faint) }
                        }
                    }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(AtlasStyle.Palette.ink.opacity(card.representativePhoto == nil && original == nil ? 0.06 : 0), lineWidth: 1) }
                    .atlasPhotoHover(radius: AtlasStyle.Radius.card, empty: card.representativePhoto == nil && original == nil)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    AtlasTypesetting.text(name).font(AtlasStyle.Scale.body.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(String(format: "%04d", number)).font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.number)
                }
                if let date = card.firstDate { Text(OutingText.full(String(date.prefix(10)))).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel("\(name)，No.\(number)")
    }
}

/// The cover: today's photos one after another (a slow cross-fade every few seconds, held while the pointer rests on it),
/// the year and its numbers over the lower left, and what the photo shows at the lower right. Under the pointer it lightens
/// a little and takes a thin white edge like the other photos; a click opens the outing the photo was taken on.
private struct HomeCover: View {
    let slides: [HomeSlide]
    @Binding var index: Int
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: HomeSlide? { slides.indices.contains(index) ? slides[index] : slides.first }
    private var opens: Bool { current.flatMap(outing) != nil }
    var body: some View {
        let plain = slides.isEmpty && backdrop == nil
        let strong: Color = plain ? AtlasStyle.Palette.ink : .white, quiet: Color = plain ? AtlasStyle.Palette.soft : .white.opacity(0.85)
        return ZStack(alignment: .bottomLeading) {
            ZStack {
                if slides.isEmpty { if let backdrop { backdrop } else { AtlasStyle.Palette.card } }
                ForEach(Array(slides.enumerated()), id: \.element.photo.id) { offset, slide in
                    StoredPhotoImage(photoID: slide.photo.id, fill: true, targetPixelSize: 2400, focus: .cover, shown: offset == index ? coverShown : nil)
                        .opacity(offset == index ? 1 : 0)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: HomeCarousel.fade), value: index)
            .frame(maxWidth: .infinity).frame(height: height).clipped()
            // Darkened along the bottom, where both the numbers and the caption sit, so white text reads even over a white sky.
            .overlay {
                if !plain {
                    LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.32), location: 0.35),
                                           .init(color: .clear, location: 0.7)], startPoint: .bottom, endPoint: .top).allowsHitTesting(false)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(AtlasStyle.Scale.banner).foregroundStyle(strong)
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    ForEach(numbers, id: \.1) { value, unit in
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(value.formatted(.number.grouping(.never))).font(AtlasStyle.Scale.metric).monospacedDigit().foregroundStyle(strong)
                            Text(unit).font(AtlasStyle.Scale.body).foregroundStyle(quiet)
                        }
                    }
                }
            }
            .padding(28).shadow(color: .black.opacity(plain ? 0 : 0.35), radius: 6)
        }
        .overlay(alignment: .bottom) {
            if slides.count > 1 {
                HomeCarouselDots(count: slides.count, index: $index, paused: hovered, auto: !reduceMotion).padding(.bottom, 16)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let text = current.flatMap(caption) {
                text.font(AtlasStyle.Scale.supporting).foregroundStyle(.white.opacity(0.9)).padding(18)
                    .shadow(color: .black.opacity(0.35), radius: 6).allowsHitTesting(false)
            }
        }
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .brightness(opens && hovered ? 0.05 : 0)
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(Color.white.opacity(opens && hovered ? 0.35 : 0), lineWidth: 1.5).allowsHitTesting(false) }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .onHover { hovered = $0 }
        .onTapGesture { if let current { open(current) } }
        .modifier(HomeCoverPress(enabled: opens))
        .accessibilityElement(children: .combine).accessibilityIdentifier("home.season")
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
