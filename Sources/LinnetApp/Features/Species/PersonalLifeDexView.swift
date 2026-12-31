import AppKit
import LinnetCore
import SwiftUI

struct SpeciesLibraryView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { PersonalLifeDexView(browser: model.personalLifeDex, page: model.speciesPage) }
}

struct PersonalLifeDexView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var browser: LifeDexBrowserModel
    @ObservedObject var page: SpeciesPageModel
    @Environment(\.atlasPageInset) private var inset
    @Environment(\.atlasContentMaxWidth) private var contentLimit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var secondName = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    /// Redraws the cards as IUCN categories arrive, for the order by conservation status.
    @ObservedObject private var iucn = IUCNSync.shared
    @State private var viewportHeight: CGFloat = 600
    /// Card and list columns for the page's width: kept as counts, so resizing the window redraws the page only when a
    /// column comes or goes.
    @State private var columns = Columns(width: 900)
    /// Cards of species that have a photo at last, turned over on the page.
    @StateObject private var turning = AtlasTurning()
    /// Where the numbers at the top end; they stay clear while cards are up.
    @State private var overviewBottom: CGFloat = 0
    nonisolated private static let space = "atlas.page", top = "atlas.top"

    /// The species whose page is in the window. It follows the browser's path one step behind, so that a card can grow into the page and the page
    /// go back into its card.
    @State private var shown: UUID?
    /// `fades`: back from another day than the one its card shows, there is nothing to go back into; the page gives way to the atlas.
    private struct Growth: Equatable { let id: UUID; var cell: CGRect?; var fades = false, opens = false }
    /// The atlas has been made, and is kept.
    @State private var keepsAtlas = false
    @State private var growth: Growth? { didSet { let id = growth?.fades == false ? growth?.id : nil; if taken.id != id { taken.id = id } } }
    @StateObject private var taken = TakenCard()
    /// 0 the card in its cell, 1 the picture in the middle of its species' page.
    @State private var grown: CGFloat = 1
    @State private var size = CGSize.zero

    var body: some View {
        ZStack {
            // Once it has been shown it stays under a species' page: made anew on the way back it took a tenth of a second, and the picture stopped going home.
            if shown == nil && browser.state.path.isEmpty || growth != nil || keepsAtlas {
                let veiled = shown != nil && !(growth != nil && grown == 0) && growth?.fades != true
                atlas.allowsHitTesting(shown == nil && growth == nil).accessibilityHidden(true, isEnabled: shown != nil).onAppear { keepsAtlas = true }
                // It is one plain colour that comes and goes over it: the sixty cards themselves, faded, were worked out anew for every frame.
                AtlasStyle.Palette.content.opacity(veiled ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
                    .animation(growth == nil || growth?.fades == true ? nil : veiled ? .easeIn(duration: 0.2) : .easeOut(duration: 0.18).delay(0.18), value: veiled)
            }
            if let shown {
                // Its own picture stays until the one that goes back is there: hidden at once, there was none for a tenth of a second.
                SpeciesPage(taxonID: shown, browser: browser, page: page, arrival: growth == nil || growth?.fades == true ? 1 : grown, showsPicture: growth?.cell == nil, answers: growth == nil)
                    .opacity(growth?.fades == true ? grown : 1)
                if let growth, let cell = growth.cell, let record = browser.cards.first(where: { $0.id == shown }) {
                    let grid = SpeciesPageGeometry(page: size)
                    GrowingPicture(isGrown: grown == 1, cell: cell, cover: CGRect(x: grid.middle - grid.cover / 2, y: grid.top, width: grid.cover, height: grid.cover), lights: growth.opens, feather: browser.picture(record) == nil ? AtlasPlume.year(of: record) : nil) { picture(record, feathers: false) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onChange(of: browser.state.path.last, initial: true) { _, id in if let id { turn(to: id) } else { turnBack() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("page.species")
        .task(id: "\(model.snapshot?.root.path ?? "")-\(model.archiveDisplayRevision)") { await reload() }
        .task(id: preference) { await loadNames() }
        .task(id: "\(shown?.uuidString ?? "")|\(page.side == nil)") {
            // Back from another page to a species left open: the atlas is made under it while nothing goes on, for the way back into it.
            guard shown != nil, page.side == nil, !keepsAtlas, model.speciesReturn == nil else { return }
            repeat { try? await Task.sleep(for: .milliseconds(700)) } while !Task.isCancelled && (!page.flow.isAtRest || model.isViewingPhoto || growth != nil)
            if !Task.isCancelled { keepsAtlas = true }
        }
        .onChange(of: model.selectedPersonID) { _, _ in synchronizeScope() }
        .onExitCommand {
            guard model.allowsWorkspaceCommands else { return }
            if turning.isPlaying { turning.hurry(); return }
            if page.side != nil { page.side = nil }
            else if !browser.state.path.isEmpty { model.leaveSpeciesPage() }
            else { browser.select(nil); model.selectedSpeciesID = nil }
        }
    }

    @ViewBuilder private var atlas: some View {
        if let error = browser.error {
            BrowseEmptyState(title: L("图鉴暂时无法载入"), symbol: "exclamationmark.triangle", message: error) {
                Button(L("重试")) { Task { await reload() } }.atlasOperationAction()
            }
        } else if browser.loading && browser.records.isEmpty {
            ProgressView(L("正在读取个人图鉴…")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if browser.cards.isEmpty {
            emptyState
        } else { collection }
    }

    // MARK: From a card to its page and back

    private func turn(to id: UUID) {
        guard shown != id else { return }
        if shown == nil { ScrollMemory.keep() }
        // Back from another page to a species left open: on the day it was on, its wall or list still over it.
        if page.isOpen(on: id, for: browser.personID), model.speciesPhoto == nil { shown = id; return }
        page.open(id, browser: browser, photo: model.speciesPhoto, model: model); model.speciesPhoto = nil
        let cell = shown == nil && model.speciesReturn == nil && !reduceMotion ? turning.cells[id] : nil
        shown = id
        guard let cell, size.width > 0, cell.maxY > 0, cell.minY < size.height else { return }
        growth = Growth(id: id, cell: cell, opens: true); grown = 0
        Task {
            // The page is made first, unseen, with the card's picture still in its cell; made on the way, the picture stopped now and then.
            await PhotoFlight.calm()
            // Its photos too, when they are soon read: else the covers beside it are empty skies that turn into photos as they are looked at.
            for _ in 0..<12 where page.state == .reading { try? await Task.sleep(for: .milliseconds(10), tolerance: .zero) }
            if page.state != .reading { await PhotoFlight.calm() }
            guard growth?.id == id, growth?.opens == true, shown == id else { return }
            page.isComing = true
            withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: 0.42), completionCriteria: .logicallyComplete) { grown = 1 } completion: {
                if growth?.id == id, growth?.opens == true { growth = nil }
                page.isComing = false
            }
        }
    }
    /// Back into the card, when the page is still on the day it showed; from another day the atlas simply comes.
    private func turnBack() {
        guard let id = shown else { return }
        page.isComing = false
        guard model.speciesReturn == nil, !reduceMotion, growth == nil else { growth = nil; shown = nil; page.close(); return }
        let fades = !page.isWhereItOpened, isMade = keepsAtlas
        if !isMade { turning.cells = [:] }
        growth = Growth(id: id, cell: nil, fades: fades); grown = 1
        Task {
            await PhotoFlight.calm()
            // Opened from elsewhere there is no atlas yet: it is laid out and scrolled to where it was first; only then is there a cell to go to.
            var tries = 0, cell = isMade ? turning.cells[id] : nil
            while !isMade, cell == nil, tries < 12 { try? await Task.sleep(for: .milliseconds(16)); tries += 1; if tries > 2 { cell = turning.cells[id] } }
            guard growth?.id == id, shown == id else { return }
            // The card is out of sight, where nothing can be seen to go.
            if let cell, !fades, cell.maxY > 0, cell.minY < size.height { growth?.cell = cell } else { growth?.fades = true }
            withAnimation(growth?.fades == true ? .easeInOut(duration: 0.24) : .timingCurve(0.65, 0, 0.35, 1, duration: 0.36), completionCriteria: .logicallyComplete) { grown = 0 } completion: {
                guard growth?.id == id else { return }
                growth = nil; grown = 1; if browser.state.path.isEmpty { shown = nil; page.close() }
            }
        }
    }

    // MARK: Overview

    /// As high as the numbers alone: 清除 beside them is two points higher, and the cards under it moved down with every search.
    private static let numbersHeight: CGFloat = 28
    /// What this atlas holds, in three numbers; the page's own controls sit on the right. The second one counts up as cards are
    /// put back; with a filter it is simply another number.
    private var overview: some View {
        let shown = browser.filtered, works = LifeDexCardRecord.workCount(shown), pictured = browser.pictured.filter { !browser.waiting.contains($0.id) }.count
        return HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                metric(shown.count(where: \.counts), L("种")).accessibilityIdentifier("lifedex.total")
                metric(pictured, L("种已拍摄")).contentTransition(.numericText(value: Double(pictured))).animation(turning.isPlaying ? AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion) : nil, value: pictured).accessibilityIdentifier("lifedex.pictured")
                metric(works, L("张成片", as: works == 1 ? "one" : nil))
                refineNote
            }
            .frame(height: Self.numbersHeight, alignment: .top)
            Spacer(minLength: 8)
            if browser.loading { ProgressView().controlSize(.small) }
            if !browser.openQuestions.isEmpty { LifeDexQuestionsButton(browser: browser, preference: preference) }
        }
    }
    private func metric(_ value: Int, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value.grouped).font(AtlasStyle.Scale.metric)
            Text(unit).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
        }.accessibilityElement(children: .combine)
    }
    /// One pill for the order, always with its direction (↑ small to large, ↓ large to small); a click on the current
    /// order in the menu turns it around.
    /// The search (matched as one phrase, so shown as one) and the filters chosen in the toolbar, and 清除.
    @ViewBuilder private var refineNote: some View {
        let state = browser.state
        let phrase = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filters = [browser.regionTitle, state.year.map { L("\($0) 年") }, browser.taxonTitle, state.pictures?.title].compactMap { $0 }
        if !phrase.isEmpty || !filters.isEmpty {
            AtlasRefineNote(words: phrase.isEmpty ? [] : [phrase], filters: filters) {
                browser.update(resetPage: true) { value in
                    value.search = ""; value.region = nil; value.year = nil; value.order = nil; value.family = nil; value.pictures = nil
                }
            }
        }
    }

    // MARK: Collection

    /// Square cards, as many across as fit (two to eight).
    struct Columns: Equatable {
        let cards: Int
        init(width: CGFloat) { cards = min(8, max(2, Int((width + SpeciesPageGeometry.gutter) / (170 + SpeciesPageGeometry.gutter)))) }
    }

    private var collection: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Kept(key: cardsKey) { overview }.equatable().onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY.rounded() } action: { overviewBottom = $0 }
                if browser.filtered.isEmpty {
                    NothingFound(title: L("没有匹配的物种"), clearSearch: browser.state.search.isEmpty ? nil : { browser.update(resetPage: true) { $0.search = "" } },
                                 clearFilters: browser.state.hasFilters ? { browser.clearFilters() } : nil)
                } else { Kept(key: cardsKey) { cards(browser.filtered) }.equatable() }
            }
            .atlasPagePadding().frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .topLeading).id(Self.top)
        }
        // Measure the viewport, not the content: content sized from its own width would feed back into itself.
        .onGeometryChange(for: Columns.self) { [contentLimit, inset] in Columns(width: max(320, (AtlasPageMetrics.contentWidth($0.size.width, limit: contentLimit) - inset * 2).rounded(.down))) } action: { columns = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
        // Coming back (from a species page or another page) puts the collection where it was; only without a kept place
        // is the species last opened brought into view.
        .atlasRemembersScroll(page: "atlas", context: browser.personID?.uuidString ?? "")
        .onAppear {
            guard ScrollMemory.saved["atlas"]?.context != (browser.personID?.uuidString ?? "") else { return }
            // Not when there are cards to turn over: they are at the top.
            if let id = browser.state.selectedID { DispatchQueue.main.async { if news == nil { proxy.scrollTo(id, anchor: .center) } } }
        }
        .accessibilityIdentifier("lifedex.collection")
        .scrollDisabled(turning.isPlaying)
        .overlay {
            if turning.isPlaying {
                GeometryReader { page in AtlasTurningLayer(turning: turning, clock: turning.clock, page: page.size, clear: max(0, overviewBottom + 12)) { AnyView(picture($0)) } }
            }
        }
        .coordinateSpace(.named(Self.space))
        .task(id: news) { await turnCards(proxy) }
        .onDisappear {
            guard turning.isPlaying else { return }
            turning.stop(); browser.showTurned(); browser.putAway()
        }
        }
    }

    // MARK: Turning cards

    /// What there is to turn over, once the page can show it: read whole, nothing searched for or filtered away, nothing lying over it.
    private var news: String? {
        guard !browser.waiting.isEmpty || browser.roundNumber != nil, !browser.loading, !browser.state.hasQuery, browser.state.path.isEmpty, model.tourStep == nil, model.review == nil else { return nil }
        return "\(browser.waiting.count)|\(browser.roundNumber ?? 0)|\(browser.personID?.uuidString ?? "")"
    }
    private func turnCards(_ proxy: ScrollViewProxy) async {
        guard news != nil, !turning.isPlaying else { return }
        // The newest species are at the top of the page.
        proxy.scrollTo(Self.top, anchor: .top)
        try? await Task.sleep(for: .milliseconds(120))
        let records = browser.filtered.filter { browser.waiting.contains($0.id) }, isFirst = browser.pictured.count == records.count, inPlace = isFirst || records.count > AtlasTurningPlan.most
        let turned = inPlace ? records.filter { turning.cells[$0.id] != nil } : records
        let person = browser.numberingPerson
        let round = browser.roundNumber.flatMap { count in person.flatMap { person in browser.cards.first { $0.number(personID: person.id) == count } }.map { AtlasTurning.Milestone(count: count, year: AtlasPlume.year(of: $0), record: $0, hasPhoto: browser.hasPicture($0)) } }
        await AtlasTurning.read((turned + (round.map { [$0.record] } ?? [])).compactMap(browser.picture), model: model)
        guard !Task.isCancelled, news != nil, !turning.isPlaying else { return }
        let cards = turned.map { record in
            let names = names(record)
            return AtlasTurning.Card(record: record, sun: browser.sun(record), number: person.flatMap { record.number(personID: $0.id) } ?? 0, year: AtlasPlume.year(of: record), name: names.primary, scientific: names.scientific, nameIsScientific: names.primaryIsScientific)
        }
        browser.keepTurned()
        turning.play(cards, milestone: round, inPlace: inPlace) {
            // At once, under the cards that lie exactly there: fading in, the photos went dark for a moment.
            browser.showTurned()
        } went: { id in withAnimation(.timingCurve(0.46, 0, 0.14, 1, duration: 0.8)) { proxy.scrollTo(id, anchor: .center) }
        } came: { withAnimation(.timingCurve(0.46, 0, 0.14, 1, duration: 0.8)) { proxy.scrollTo(Self.top, anchor: .top) }
        } finished: { browser.putAway() }
        if !cards.isEmpty { AccessibilityNotification.Announcement(L("新拍到 \(records.count) 种：") + records.prefix(5).map { names($0).primary }.joined(separator: L("、"))).post() }
    }
    /// All that the cards and the numbers over them show. Which species is open, and a card on its way to its page, are not of it: every change of those had
    /// the sixty cards in view made anew, three or four times on one way, each time a stop.
    private struct CardsKey: Equatable {
        let revision, iucn, columns: Int
        let state: LifeDexBrowsingState
        let waiting: Set<UUID>, questions: [UUID], reading, turning: Bool
        let preference: SpeciesNamePreference, second: SpeciesSecondNamePreference, scientific: Bool
    }
    private var cardsKey: CardsKey {
        CardsKey(revision: browser.derivedRevision, iucn: iucn.revision, columns: columns.cards, state: browser.state.shape, waiting: browser.waiting, questions: browser.openQuestions.map(\.taxon.id), reading: browser.loading,
                 turning: turning.isPlaying, preference: preference, second: secondName, scientific: showScientific)
    }
    private func cards(_ records: [LifeDexCardRecord]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SpeciesPageGeometry.gutter, alignment: .top), count: columns.cards),
                  alignment: .leading, spacing: 40) {
            ForEach(records) { card($0) }
        }.scrollTargetLayout()
    }

    private func names(_ record: LifeDexCardRecord) -> SpeciesNamePresentation { browser.names(record.taxon, preference: preference) }
    /// The second name chosen in 设置, when the species has one other than the first.
    private func second(_ record: LifeDexCardRecord, _ names: SpeciesNamePresentation) -> String? {
        secondName.name(record.taxon.fields, primary: names.primary) { browser.localName(record.id, language: $0) }
    }
    private func number(_ record: LifeDexCardRecord) -> String {
        guard let person = browser.numberingPerson, let value = record.number(personID: person.id) else { return "" }
        return String(format: "%04d", value)
    }
    private func firstSeen(_ record: LifeDexCardRecord) -> String? { record.firstDate.map { OutingText.full(String($0.prefix(10))) } }

    @ViewBuilder private func picture(_ record: LifeDexCardRecord, feathers: Bool = true) -> some View {
        switch browser.picture(record) {
        case .work(let photo, let crop): StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: 1024, focus: .card, crop: crop).allowsHitTesting(false)
        case .original(let cover): OriginalCoverImage(cover: cover, pixels: 1024, isMarked: false)
        case nil: SkyPlume(year: AtlasPlume.year(of: record), sun: browser.sun(record), plume: feathers ? 1 : 0)
        }
    }
    /// The photo is the card, with the corners and the type of the other pages: the bird's name and its scientific one below, the first sighting and
    /// the number under them. A species without a photo has the same card, the sky of its last sighting in the photo's place.
    private func card(_ record: LifeDexCardRecord) -> some View {
        let names = names(record), faceDown = browser.waiting.contains(record.id)
        return Button { open(record) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { picture(record) }
                    .overlay {
                        // Not turned over yet; taken up, its cell is empty.
                        if faceDown { if turning.isPlaying { AtlasStyle.Palette.content } else { SkyPlume(year: AtlasPlume.year(of: record), sun: browser.sun(record)) } }
                    }
                    // Where a card is taken up, turned over and put back, and where it grows into its species' page.
                    .background { Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { turning.cells[record.id] = $0 }.onDisappear { turning.cells[record.id] = nil } }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .atlasPhotoHover(radius: AtlasStyle.Radius.card, empty: faceDown || !browser.hasPicture(record))
                    .modifier(TakenUp(card: taken, id: record.id))
                SpeciesCardWords(name: names.primary, nameIsScientific: names.primaryIsScientific, second: second(record, names), scientific: showScientific && !names.primaryIsScientific ? names.scientific : nil,
                                 date: firstSeen(record), asks: firstSeen(record) == nil && browser.question(record.id) != nil, number: number(record), detail: detail(record, faceDown: faceDown))
            }
            .foregroundStyle(AtlasStyle.Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .open))
        .modifier(LifeDexItem(model: model, record: record, label: cardLabel(record), open: { open(record) }))
    }
    /// What the atlas is ordered by stands after the number; by number or by classification there is nothing to add.
    private func detail(_ record: LifeDexCardRecord, faceDown: Bool) -> SpeciesCardWords.Detail? {
        switch browser.state.sort {
        case .number, .classification: nil
        case .photos: faceDown ? nil : record.photoCount > 0 ? .words(L("\(record.photoCount) 张")) : browser.hasPicture(record) ? .words(L("原片", as: "tag")) : nil
        case .iucn: .grade(browser.iucnCategory(record))
        }
    }

    @ViewBuilder private var emptyState: some View {
        if model.isEnrichingAfterImport { NamesArrivingView() } else { BrowseEmptyState(title: L("图鉴中尚无物种"), symbol: "bird", message: L("导入 eBird 清单或鉴定照片后，新物种自动收录并编号。")) {
            Button(L("导入 eBird 清单")) { Task { await model.chooseObservationCSV() } }.buttonStyle(AtlasTintedButtonStyle(role: .main)).disabled(model.isBusy)
        }.accessibilityIdentifier("lifedex.empty") }
    }

    // MARK: Selection

    /// A click opens the species' page. There are no arrow keys here: with no inspector beside it, choosing a species
    /// with the keyboard only to press Return was a step more than clicking it, and its highlight read as a selection
    /// that did nothing.
    private func open(_ record: LifeDexCardRecord) { browser.select(record.id); browser.openSelected(); model.selectedSpeciesID = record.id }
    /// Sets only what differs: each set redraws (the member resets the atlas' sorted cards, the species the whole window),
    /// and coming back to 图鉴 with nothing changed took two seconds.
    private func synchronizeScope() {
        if browser.personID != model.selectedPersonID { browser.personID = model.selectedPersonID }
        if model.selectedSpeciesID != browser.state.selectedID { model.selectedSpeciesID = browser.state.selectedID }
    }
    private func reload() async {
        guard let snapshot = model.snapshot else { return }
        synchronizeScope()
        do { await browser.load(store: try await model.workspace.library(), root: snapshot.root, people: snapshot.people) }
        catch { browser.fail(error) }
        if model.selectedSpeciesID != browser.state.selectedID { model.selectedSpeciesID = browser.state.selectedID }
    }
    private func loadNames() async {
        guard let store = try? await model.workspace.library() else { return }
        await browser.loadNames(preference.language(), store: store)
    }
    private func cardLabel(_ record: LifeDexCardRecord) -> String {
        names(record).primary + L("，") + LifeDexCardIdentity.label(entries: record.entries) + L("，") + LifeDexGroupStyle(group: record.group).title + (browser.question(record.id) != nil ? L("，待核对") : "")
    }
}

/// Made anew only when what it shows is another.
struct Kept<Key: Equatable & Sendable, Content: View>: View, Equatable {
    nonisolated let key: Key
    @ViewBuilder let content: () -> Content
    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }
}
/// The card whose picture is on its way to its page or back: its cell is empty meanwhile.
@MainActor private final class TakenCard: ObservableObject { @Published var id: UUID? }
private struct TakenUp: ViewModifier {
    @ObservedObject var card: TakenCard
    let id: UUID
    func body(content: Content) -> some View { content.opacity(card.id == id ? 0 : 1) }
}

/// What every species on the page shares, card or row: the label, and the menu.
private struct LifeDexItem: ViewModifier {
    /// Not watched: it is only asked to open something.
    let model: AppModel
    let record: LifeDexCardRecord
    let label: String
    let open: () -> Void
    func body(content: Content) -> some View {
        content
            .id(record.id).accessibilityIdentifier("lifedex.card." + record.id.uuidString)
            .accessibilityLabel(label)
            .accessibilityHint(L("打开此物种"))
            .contextMenu {
                Button(L("打开")) { open() }
                // On no outing, as when only a photo knows of it, 出行 would show all of them.
                if !model.personalLifeDex.visits(record.taxon.id).isEmpty { Button(L("在出行中查看")) { model.showSpeciesOutings(record.taxon.id) } }
                if LifeDexCardRecord.workCount([record]) > 0 { Button(L("在照片中查看")) { Task { await model.showSpeciesActivityPhotos(record.taxon.id) } } }
            }
    }
}

/// A filter as a pill: "全部地区" until something is chosen, then the choice in blue. The menu lists each choice with
/// how many species it would show; the current one has a tinted row.

/// The words under a card's photo.
struct SpeciesCardWords: View {
    enum Detail: Equatable { case words(String), grade(String?) }
    let name: String
    let nameIsScientific: Bool
    let second, scientific: String?
    let date: String?
    /// What is known of it does not count yet: said where the date would be.
    let asks: Bool
    let number: String
    let detail: Detail?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Every name of one size: a long one is cut, and whole under the pointer.
            CardName(name: AtlasTypesetting.text(name).font(AtlasStyle.Scale.cardTitle).italic(nameIsScientific), full: name).frame(height: 20, alignment: .leading).padding(.top, 8)
            if second != nil || scientific != nil {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let second { AtlasTypesetting.text(second).foregroundStyle(AtlasStyle.Palette.soft).layoutPriority(1) }
                    if let scientific { Text(verbatim: scientific).italic().foregroundStyle(second == nil ? AtlasStyle.Palette.soft : AtlasStyle.Palette.faint) }
                }
                .font(AtlasStyle.Scale.supporting).lineLimit(1).frame(height: 16).padding(.top, 2)
            }
            HStack(spacing: 0) {
                if let date { Text(date).minimumScaleFactor(0.85) } else if asks { Text(L("待核对")).foregroundStyle(AtlasStyle.Palette.amberText) }
                Spacer(minLength: 4)
                if !(date == nil && asks) { Text(verbatim: number).fixedSize() }
                switch detail {
                case .words(let words): Text(words).foregroundStyle(AtlasStyle.Palette.ink.opacity(0.88)).fixedSize().padding(.leading, 10)
                case .grade(let category): IUCNCodeChip(category: category).padding(.leading, 8)
                case nil: EmptyView()
                }
            }
            // “Jan 10, 2014”, the number and “178 photos” are a little too long together.
            .font(.system(size: detail != nil && InterfaceLanguage.current == .english ? 11 : 11.5)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).frame(height: 16).padding(.top, 6)
        }
    }
}

/// A card's picture on its way to the middle of its species' page, or back. Drawn once, as large as it will be; on the way it is only moved and made
/// smaller, which goes on by itself while the page around it is worked on.
private struct GrowingPicture<Picture: View>: View {
    let isGrown: Bool
    let cell, cover: CGRect
    /// It sets off lit, as its card is under the pointer that clicked it.
    let lights: Bool
    /// The feather of a species without a photo is smaller for its square on the page than on the card. It goes from one to the other on the way;
    /// left as large as on the card, it shrank all at once when the page's own took its place.
    let feather: Int?
    @ViewBuilder let picture: Picture
    var body: some View {
        // As round on the card as in the middle of the page, however large it is on the way.
        let light = lights && !isGrown, scale = cell.width / max(1, cover.width), round = AtlasStyle.Radius.card / (isGrown ? 1 : max(0.1, scale))
        picture.frame(width: cover.width, height: cover.height)
            .overlay {
                if let feather {
                    let side = cover.width * SkyPlume.page
                    SkyFeather(year: feather).frame(width: side, height: side).scaleEffect(isGrown ? 1 : SkyPlume.card / SkyPlume.page).position(x: cover.width / 2, y: cover.height * SkyPlume.middle)
                }
            }
            .overlay { Color.white.opacity(light ? AtlasPhotoLight.brightness : 0) }
            .clipShape(.rect(cornerRadius: round))
            .overlay { RoundedRectangle(cornerRadius: round).strokeBorder(Color.white, lineWidth: AtlasPhotoLight.width / max(0.1, scale)).opacity(light ? AtlasPhotoLight.edge : 0) }
            .scaleEffect(isGrown ? 1 : scale, anchor: .topLeading)
            .offset(x: isGrown ? cover.minX : cell.minX, y: isGrown ? cover.minY : cell.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).allowsHitTesting(false).accessibilityHidden(true)
    }
}
