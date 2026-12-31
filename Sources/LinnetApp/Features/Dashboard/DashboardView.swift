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

/// How many of the latest species stand in a row. Six where names are English: at eight a quarter of them were cut in the usual window, two thirds
/// in the smallest. Six too for Japanese ones in a narrow window, where a quarter were cut at eight and one in twenty-five is at six.
enum HomeTiles {
    static func count(width: CGFloat, names: NameLanguage) -> Int { width < 760 ? 4 : names == .english || names == .japanese && width < 1080 ? 6 : 8 }
}

/// What the cover says of its year.
enum HomeNumbers {
    /// A number is on this page once: where all of the year's species are new, as in the first year, the second says nothing. With finished photos
    /// alone there is neither a species nor an outing yet, and no noughts are written for them.
    static func numbers(seen: Int, new: Int, outings: Int) -> [(Int, String)] {
        (seen == 0 ? [] : [(seen, L("种"))]) + (new == seen ? [] : [(new, L("种新增"))]) + (outings == 0 ? [] : [(outings, L("次出行", as: outings == 1 ? "one" : nil))])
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

/// What the home page's next-step card says about the latest complete checklist (see `HomeNextStep.outing`). Done once
/// its originals were read and every photo is identified; picking and finished photos may be left out.
/// With no originals folder nothing has been read, which is not the same as nothing left.
enum HomeNextStep: Equatable {
    case noOuting
    /// Neither an originals folder nor folders chosen for the outing.
    case noOriginalsFolder
    case identify(photos: Int)
    /// An earlier outing with something left to identify, shown once the latest is done.
    case unfinished
    case reading
    /// The originals were read and none belong to this outing, nor do finished photos.
    case noOriginals
    /// The folder its originals are in is not there: its disk is not connected, or it was moved or deleted.
    case missingFolder(MissingFolder)
    case done

    static func of(hasOuting: Bool, hasOriginalsSource: Bool, reading: Bool, photos: Int, open: Int, works: Int = 0) -> Self {
        guard hasOuting else { return .noOuting }
        guard hasOriginalsSource || works > 0 else { return .noOriginalsFolder }
        if open > 0 { return .identify(photos: open) }
        if photos == 0, reading { return .reading }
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
    /// With the folder of its originals not there, what is left on the outing waits for that: the desk had only a black stage to show. What is done stays
    /// done, and an outing without originals in a folder nobody can look into may well have some. `onlyWorks`: what is left are finished photos, which
    /// the desk shows without that folder, unless theirs went with the same disk.
    func waiting(for folder: MissingFolder?, onlyWorks: Bool = false) -> Self {
        guard let folder else { return self }
        switch self {
        case .identify where onlyWorks && !folder.kinds.contains(.works): return self
        case .identify, .unfinished, .noOriginals: return .missingFolder(folder)
        case .noOuting, .noOriginalsFolder, .reading, .missingFolder, .done: return self
        }
    }
    /// The folders the photos of an outing are in. One with folders chosen for it reads its originals only from those.
    static func folders(root: URL?, chosen: [OutingFolder], works: URL? = nil) -> [(kind: MissingFolder.Kind, url: URL)] {
        var result = chosen.map { (kind: MissingFolder.Kind.chosen, url: URL(fileURLWithPath: $0.path, isDirectory: true)) }
        if chosen.isEmpty, let root { result.append((kind: .originals, url: root)) }
        if let works { result.append((kind: .works, url: works)) }
        return result
    }
    /// `MissingFolder.title` as the rest of a line, not a heading, and shorter where the card is narrow.
    static func words(_ folder: MissingFolder) -> (full: String, short: String) {
        if folder.disk != nil { return (full: L("原片文件夹未连接", as: "inline"), short: L("原片未连接")) }
        return (full: L("找不到原片文件夹", as: "inline"), short: L("找不到原片"))
    }
    /// Something for the person to do (amber, "下一步").
    var pending: Bool {
        switch self { case .noOuting, .noOriginalsFolder, .identify, .unfinished, .missingFolder: true; case .reading, .noOriginals, .done: false }
    }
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
        let person = browser.numberingPerson?.id, cards = browser.counted
        let value = Atlas(years: Array(cards.reduce(into: Set<String>()) { years, card in years.formUnion(browser.sightings(of: card)?.years ?? []); if let first = card.firstDate { years.insert(String(first.prefix(4))) } }),
                          numbered: cards.compactMap { card in person.flatMap { card.number(personID: $0) }.map { (card, $0) } }.sorted { $0.1 > $1.1 },
                          reached: LifeMilestones.reached(in: cards, personID: person))
        atlas = (browser.derivedRevision, value); return value
    }
    func year(_ browser: LifeDexBrowserModel, _ outings: [Outing], _ photos: [String: Int]) -> Year {
        if let year, year.revision == browser.derivedRevision, year.photos == photos, year.outings == outings { return year.value }
        let found = HomeYear.latest(outingDates: outings.map(\.date), photoYears: Array(photos.keys), speciesYears: atlas(browser).years), cards = browser.counted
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
    @MainActor private static var shown: (key: String, photoYears: [String: Int], strips: [HomeStrip]) = ("", [:], [])
    @State private var shownKey = HomePage.shown.key
    @State private var storedYears: [String: Int] = HomePage.shown.photoYears
    @State private var storedStrips: [HomeStrip] = HomePage.shown.strips
    /// The card's outing as read for it, when it is not the one open on the outings page (that one's own state is used);
    /// the last reading is kept, so coming back shows it at once (not "正在读取原片…") while it is read again.
    @MainActor private static var lastProgress: OutingsModel.Progress?
    @State private var cardProgress: OutingsModel.Progress? = HomePage.lastProgress
    /// The folder with the originals of the card's outing, when it is not there; the last answer is kept like the progress, or coming back
    /// the card would say "继续鉴定" for a moment.
    private struct Away { let outing: OutingKey, folder: MissingFolder? }
    @MainActor private static var lastAway: Away?
    @State private var away: Away? = HomePage.lastAway
    /// Counts the times the app came to the front, where a folder may have been put back in Finder meanwhile.
    @State private var returns = 0
    /// The member is still at the three first steps (a library begun with the setup assistant).
    private var beginning: Bool { _ = stepsFinished; return FirstSteps.isOpen(model.snapshot?.manifest.libraryID, model.selectedPersonID) }
    @State private var stepsFinished = 0
    @State private var figures = HomeFigures()
    private var memberKey: String { (model.snapshot?.manifest.libraryID.uuidString ?? "") + "|" + (model.selectedPersonID?.uuidString ?? "") }
    /// The member's finished photos by the year they were taken, counted in the library (not from the cover's candidates).
    private var photoYears: [String: Int] { shownKey == memberKey ? storedYears : [:] }
    private var strips: [HomeStrip] { shownKey == memberKey ? storedStrips.filter { !unreadable.contains($0.photo.id) } : [] }
    /// The year in review: it opens first, once the year has three weeks with an outing.
    private var review: ReviewCover? { model.reviewCoverKey == memberKey ? model.reviewCover : nil }
    /// Cover photos whose file cannot be read now; with none left the cover is the map of the year.
    @State private var unreadable: Set<UUID> = []
    @ObservedObject private var contents = PhotoContents.shared
    /// Which of the cover's strips is open; the arrow keys move it.
    @StateObject private var player = HomeStripsPlayer()
    @FocusState private var pageFocused: Bool
    @State private var error: String?
    @State private var room = CGSize(width: 900, height: 800)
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
                    // `minWidth`: no wider than the window, though the cover is still as wide as the page was before. Held open by it, a window made
                    // narrower was measured at its old width, and the page stayed cut at both sides.
                    .atlasPagePadding().frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
                // ← → step through the cover photos; only while the home page has the keyboard, so typing elsewhere is untouched.
                .focusable().focused($pageFocused).focusEffectDisabled()
                .onAppear { pageFocused = true }
                // The keys are the page's again once the photo over it is closed.
                .onChange(of: model.isViewingPhoto) { _, viewing in if !viewing { pageFocused = true } }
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
            // Another member's just now: their year is still being read. Whoever has none stays on the page.
            for _ in 0..<100 where model.reviewCoverKey != memberKey && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            let stands = strips.isEmpty || player.open == strips.count
            if !stands { player.turn(to: strips.count, .asked) }
            try? await Task.sleep(for: .milliseconds(stands ? 350 : 850)); model.wantsReview = false
            if let review, !Task.isCancelled { model.openReview(review, words: strips.isEmpty ? AnyView(HomeCoverWords.of(review)) : AnyView(HomeCoverWords(title: "", numbers: [], trailing: AnyView(ReviewCoverLink())))) }
        }
        .task(id: preference) {
            if let store = try? await model.workspace.library() { await browser.loadNames(preference.language(), store: store) }
            if model.reviewCover != nil { try? await refreshReview() }
        }
    }

    /// Between the page's margins, which change with the window too: worked out as the window was measured, it kept the margins of before.
    private var width: CGFloat { max(320, (AtlasPageMetrics.contentWidth(room.width, limit: contentLimit) - inset * 2).rounded(.down)) }
    /// The grid under everything: species tiles across, half of them under each card above.
    private var tiles: Int { HomeTiles.count(width: width, names: preference.language()) }
    private var tileSide: CGFloat { (width - AtlasStyle.cardGap * CGFloat(tiles - 1)) / CGFloat(tiles) }
    private static let rowHeight: CGFloat = 80
    /// The page fills the window: the cover takes what the next-step row and the species row leave, within limits.
    private var coverHeight: CGFloat {
        let section = AtlasStyle.Spacing.section, stepRow = Self.rowHeight, speciesRow = 24 + 12 + tileSide + 6 + 20 + 18
        let rest = section * 2 + stepRow + section * 2 + speciesRow
        return min(720, max(240, (room.height - rest).rounded(.down)))
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        guard strips.count + (review == nil ? 0 : 1) > 1, !strips.isEmpty, model.review == nil, !model.isViewingPhoto else { return .ignored }
        player.step(offset)
        return .handled
    }

    // MARK: The year

    private var speciesYears: [String] { figures.atlas(browser).years }
    private var year: String? { figures.year(browser, outings.outings, photoYears).year }
    private static var today: String { LifeMilestones.day.string(from: Date()) }

    private var hero: some View {
        let told = figures.year(browser, outings.outings, photoYears), year = told.year, strips = strips
        let title = year.map { L("\($0) 年") } ?? L("今年"), numbers = HomeNumbers.numbers(seen: told.seen, new: told.new, outings: told.trips)
        let today = HomeStrips.today(strips, day: HomeStrips.dayNumber(), review: review != nil)
        return Group {
            if strips.isEmpty {
                HomePlainCover(review: review, opening: model.opening, isReviewOpen: model.review != nil, openReview: openReview, height: coverHeight, title: title, numbers: numbers, coverShown: model.opening.pageIsReady,
                               // Whether there are finished photos is only known once they are read: until then a quiet plate, for the map says there are none.
                               backdrop: shownKey != memberKey ? nil : year.flatMap { y in PlaceBackdrop.of(outings.outings.filter { $0.date.hasPrefix(y) }) }.map { var map = $0; map.framesPlaces = true; return map })
            } else {
                HomeStripsCover(player: player, strips: strips, today: today, review: review, opening: model.opening, isReviewOpen: model.review != nil, openReview: openReview, size: CGSize(width: width, height: coverHeight),
                                title: title, numbers: numbers, caption: caption, look: look, coverShown: model.opening.pageIsReady, unreadable: { unreadable.insert($0) })
            }
        }
        // Other photos, or the review come or gone: it begins again, unless the photo that was open is still among them.
        .onChange(of: Round(photos: strips.map(\.photo.id), hasReview: review != nil), initial: true) { old, new in
            let count = new.photos.count + (new.hasReview ? 1 : 0), was = old == new || old.hasReview != new.hasReview || !old.photos.indices.contains(player.open) ? nil : new.photos.firstIndex(of: old.photos[player.open])
            player.stand(at: was ?? (new.hasReview ? new.photos.count : today.first ?? 0), of: count)
        }
    }
    private struct Round: Equatable { let photos: [UUID], hasReview: Bool }
    private func openReview(_ words: AnyView) { if let review { model.openReview(review, words: words) } }
    /// The open strip's photo large, over the home page, with the others of its day beside it in the order they were taken. Every strip does
    /// the same, whether its photo is of an outing or not; its date leads on to the outing.
    private func look(at strip: HomeStrip) {
        Task {
            let day = (try? await model.workspace.library().browsePhotos(HomeStrips.sameDay(strip.taken, person: model.selectedPersonID), limit: 500, offset: 0).photos) ?? []
            guard model.selection == .dashboard, model.review == nil, !model.isViewingPhoto else { return }
            model.openPhotoBrowser(strip.photo.id, photos: day.contains { $0.id == strip.photo.id } ? HomeStrips.inTime(day) : [strip.photo])
        }
    }
    /// "普通鸬鹚 · 2026年11月19日": the species and the date. The place is beside the photo, one click away.
    private func caption(_ strip: HomeStrip) -> Text? {
        let species = strip.taxon.map { AtlasTypesetting.text(browser.names($0, preference: preference).primary) }
        let parts = [species, Text(Self.monthDay(String(strip.taken.prefix(10))))].compactMap { $0 }
        return Text.run(parts, separator: " · ")
    }
    static func monthDay(_ day: String) -> String { OutingText.full(day) }

    static func shortPlace(_ name: String) -> String { shortPlaceName(name) }

    // MARK: Next step and the next milestone

    /// The one thing left on the latest complete checklist: setting the originals folder, or photos to identify; with no
    /// outing at all, importing observations. Two lines: a small label, then the outing and what is left.
    private var nextStep: some View {
        var outing = HomeNextStep.outing(in: outings.outings), state: HomeNextStep, onlyWorks = false
        if let outing, outing.id == outings.selectedID {
            // Open on the outings page too: its own state, which follows identifying as it goes.
            state = HomeNextStep.of(hasOuting: true, hasOriginalsSource: outings.originalsRoot != nil || !outings.outingFolders.isEmpty,
                                    // Not read yet, being read, or the originals folder being looked through: still reading.
                                    reading: outings.readingDetail || outings.isWorking || outings.readDetailID != outing.id, photos: outings.photos.count,
                                    open: outings.openGroups.reduce(0) { $0 + $1.photos.count },
                                    works: outings.loneWorks.count)
            onlyWorks = outings.openGroups.allSatisfy(\.isWork)
        } else if let outing, let read = cardProgress, read.outing == outing.id {
            state = HomeNextStep.of(hasOuting: true, hasOriginalsSource: read.hasOriginalsSource, reading: false, photos: read.photos,
                                    open: read.open, works: read.loneWorks)
            onlyWorks = read.photos == 0
        } else {
            state = outing == nil ? .noOuting : .reading
        }
        if let other = HomeNextStep.earlier(than: outing, state: state, in: outings.outings, unfinished: outings.unfinished) { outing = other; state = .unfinished }
        if let away, away.outing == outing?.id { state = state.waiting(for: away.folder, onlyWorks: onlyWorks) }
        let shown = outing, dot = state.pending ? AtlasStyle.Palette.amber : state == .done ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft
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
                    case .identify(let photos):
                        // Full when there is room; narrower, the city goes, then the place itself.
                        nextLines(outing, L("尚有 \(photos) 张照片待鉴定"), short: L("\(photos) 张待鉴定"))
                    case .unfinished:
                        nextLines(outing, L("鉴定未完成"), short: L("鉴定未完成"))
                    case .noOriginalsFolder:
                        nextLines(outing, L("尚未设置原片文件夹"), short: L("未设原片文件夹"))
                    case .reading:
                        nextLines(outing, L("正在读取原片…"), short: L("正在读取…"))
                    case .noOriginals:
                        nextLines(outing, L("原片文件夹中没有本次出行的照片"), short: L("没有原片"))
                    case .missingFolder(let folder):
                        let words = HomeNextStep.words(folder)
                        nextLines(outing, words.full, short: words.short)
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
        // Looked for again with every disk connected or taken away, and when the app comes back to the front.
        .task(id: FolderLook(outing: shown?.id, root: shown.flatMap { outings.savedRoot($0.id.personID) }, disks: contents.disks, returns: returns)) { if let shown { await lookForFolder(of: shown) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in returns += 1 }
    }
    private struct FolderLook: Equatable { let outing: OutingKey?, root: URL?, disks: Int, returns: Int }
    /// Away from the main thread: a disk may take its time to answer. The outings page asks the same for the outing open there (`OutingsModel.missing`), which need not be this one.
    private func lookForFolder(of outing: Outing) async {
        let person = outing.id.personID, folders = HomeNextStep.folders(root: outings.savedRoot(person), chosen: outings.folders(for: outing.id, in: outings.allFolders(person)) ?? [], works: model.worksFolder(person))
        let found = await Task.detached(priority: .userInitiated) { MissingFolder.among(folders).first(where: \.holdsOriginals) }.value
        guard !Task.isCancelled else { return }
        away = Away(outing: outing.id, folder: found); Self.lastAway = away
    }
    @ViewBuilder private func nextButton(_ state: HomeNextStep, _ outing: Outing?) -> some View {
        switch state {
        case .identify, .unfinished:
            Button(L("继续鉴定")) {
                guard let outing else { return }
                model.outingRequest = .desk(outing.id); model.navigate(to: .outings)
            }
            .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).disabled(model.holdsPageActions)
            .accessibilityIdentifier("home.next")
        case .noOriginalsFolder:
            Button(L("打开设置")) { openSettings(.people) }
                .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).accessibilityIdentifier("home.settings")
        case .noOuting:
            Button(L("导入 eBird 清单")) { Task { await model.chooseObservationCSV() } }
                .buttonStyle(AtlasTintedButtonStyle(role: .pending)).disabled(model.isBusy)
                .accessibilityIdentifier("home.import")
        // The outing's page says what brings a missing folder back.
        case .missingFolder, .reading, .noOriginals, .done:
            Button(L("打开出行")) {
                guard let outing else { return }
                model.outingRequest = .outing(outing.id); model.navigate(to: .outings)
            }
            .buttonStyle(AtlasTintedButtonStyle(role: state.pending ? .pending : .plain, symbol: "arrow.right"))
        }
    }
    /// The outing's place and what is left: as the card narrows, the shorter wording, then the place alone, whole (what is left
    /// is under the pointer), and only a place too long for that is shortened in its middle, so the outing can still be told.
    private func nextLines(_ outing: Outing, _ detail: String, short: String) -> some View {
        ViewThatFits(in: .horizontal) {
            nextLine(locationNameParts(outing.placeName).primary, detail, outing)
            nextLine(locationNameParts(outing.placeName).primary, short, outing)
            // The park without its city reads better than both with their middles gone ("Aozor…l Park").
            nextLine(shortPlaceName(outing.placeName), short, outing)
            nextLine(shortPlaceName(outing.placeName), "", outing).atlasTooltip(detail)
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
                if browser.counted.count != figures.year(browser, outings.outings, photoYears).seen {
                    Text(L("共 \(browser.counted.count) 种")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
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
                        HomeSpeciesTile(card: card, picture: browser.picture(card), sun: browser.sun(card), number: number, name: browser.names(card.taxon, preference: preference).primary) { open(card) }
                    }
                }
            }
        }
    }
    private func showAll() {
        model.navigate(to: .species) { browser.showAll(); model.selectedSpeciesID = nil }
    }
    private func open(_ card: LifeDexCardRecord) { model.openSpecies(card.id) }

    // MARK: Loading

    private func reload() async {
        guard let snapshot = model.snapshot, !model.isBusy else { return }
        if beginning {
            // No year to look back on yet, and the last member's is not theirs to open from the menu.
            if model.reviewCoverKey != memberKey { model.reviewCover = nil; model.reviewCoverKey = memberKey }
            model.opening.pageIsReady(); return
        }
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
            let year = HomeYear.latest(outingDates: outings.outings.map(\.date), photoYears: Array(counts.keys), speciesYears: speciesYears)
            // The year's finished photos, best first (featured, then stars, as the browse order gives them); with none that year, those of
            // the latest year that has some.
            var photos: [Photo] = []
            if let from = year.flatMap({ y in counts[y] != nil ? y : counts.keys.filter { $0 <= y }.max() }) {
                filter.searchWords = [PhotoSearchWord(text: "", dayPatterns: [from + "-%"])]
                while photos.count < 5000 {
                    let page = try await store.browsePhotos(filter, limit: 5000, offset: photos.count); photos += page.photos
                    if page.photos.isEmpty || photos.count >= page.total { break }
                }
            }
            await outings.reloadPhotoLinks(store)
            let names = try await store.firstTaxa(ofPhotos: photos.map(\.id)), all = outings.outings, links = outings.photoLinks, found = photos
            let made = await Task.detached(priority: .userInitiated) { HomeStrips.made(photos: found, names: names, outings: all, links: links) }.value
            guard !Task.isCancelled else { return }
            guard key == memberKey else { return }
            try await refreshReview()
            guard !Task.isCancelled, key == memberKey else { return }
            storedYears = counts; if storedStrips != made { storedStrips = made }; shownKey = key; error = nil
            Self.shown = (key, counts, made)
            // With a cover the window opens on it (see `hero`).
            if made.isEmpty, review == nil { model.opening.pageIsReady() }
        } catch { if !Task.isCancelled { self.error = model.describe(error); model.opening.pageIsReady() } }
        guard !Task.isCancelled, key == memberKey, let outing = HomeNextStep.outing(in: outings.outings) else { return }
        if outing.id == outings.selectedID { await outings.loadDetail() } else { await readCard() }
    }
    /// The year in review, worked out anew. The same year with the same photos and names keeps its cover.
    private func refreshReview() async throws {
        // Not from the last member's outings, before the next one's are read.
        guard outings.loadedPerson == model.selectedPersonID else { return }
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

/// A recently added species, with the picture of its card in the atlas: its photo cut around the bird, or the sky of its last sighting
/// with the small feather when there is none yet.
private struct HomeSpeciesTile: View {
    let card: LifeDexCardRecord
    /// A confirmed original shown while the species has no finished photo.
    let picture: LifeDexBrowserModel.Picture?
    /// How high the sun stood at the last sighting (`LifeDexBrowserModel.sun`).
    let sun: Double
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
                        case .original(let cover): OriginalCoverImage(cover: cover, pixels: 640, isMarked: false)
                        case nil: SkyPlume(year: AtlasPlume.year(of: card), sun: sun)
                        }
                    }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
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

/// The cover of a year without a finished photo: a map of the places visited in it, or the year in review.
private struct HomePlainCover: View {
    let review: ReviewCover?
    let opening: OpeningModel
    let isReviewOpen: Bool
    let openReview: (AnyView) -> Void
    let height: CGFloat
    let title: String
    let numbers: [(Int, String)]
    let coverShown: () -> Void
    let backdrop: PlaceBackdrop?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let lit = review != nil && hovered
        ZStack(alignment: .bottomLeading) {
            if let review {
                ReviewCoverArt(cover: review, opening: opening, turn: !isReviewOpen, shown: coverShown)
                HomeCoverWords.of(review)
            } else {
                // The map is as light, or as dark, as the page: the words are the page's too, and nothing is laid over it for them.
                Group { if let backdrop { backdrop } else { AtlasStyle.Palette.card } }
                HomeCoverWords(title: title, numbers: numbers, plain: true)
            }
        }
        .frame(maxWidth: .infinity).frame(height: height)
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .brightness(lit ? AtlasPhotoLight.brightness : 0)
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(Color.white.opacity(lit ? AtlasPhotoLight.edge : 0), lineWidth: AtlasPhotoLight.width).allowsHitTesting(false) }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { review?.frame = $0 }
        .onTapGesture { if let review { openReview(AnyView(HomeCoverWords.of(review))) } }
        .modifier(HomeCoverPress(enabled: review != nil))
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine).accessibilityIdentifier("home.season")
    }
}

struct HomeCoverShade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.34), location: 0.4), .init(color: .clear, location: 0.76)], startPoint: .bottom, endPoint: .top).allowsHitTesting(false)
    }
}
/// The year and its numbers over the lower left, and something at the lower right on the same line of text.
struct HomeCoverWords: View {
    let title: String
    let numbers: [(Int, String)]
    var plain = false
    /// As far from the cover's foot as from its sides, measured from where the figures stand and not from the line's own box.
    static let margin: CGFloat = 28, foot: CGFloat = 24
    var trailing: AnyView? = nil
    /// What the review's cover says: the same line about its own year, and that there is more behind it.
    @MainActor static func of(_ cover: ReviewCover) -> HomeCoverWords {
        HomeCoverWords(title: title(cover), numbers: numbers(cover), trailing: AnyView(ReviewCoverLink()))
    }
    @MainActor static func title(_ cover: ReviewCover) -> String { L("\(String(cover.content.review.year)) 年") }
    @MainActor static func numbers(_ cover: ReviewCover) -> [(Int, String)] { let t = cover.content.review.totals; return HomeNumbers.numbers(seen: t.species, new: t.new, outings: t.outings) }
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
        .padding(.horizontal, Self.margin).padding(.bottom, Self.foot).shadow(color: .black.opacity(plain ? 0 : 0.35), radius: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

/// The home cover darkens a little while pressed when a click opens its outing, like every photo that opens something.
private struct HomeCoverPress: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.atlasPhotoPress() } else { content }
    }
}
