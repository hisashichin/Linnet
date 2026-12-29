import AppKit
import LinnetCore
import SwiftUI

struct SpeciesLibraryView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { PersonalLifeDexView(browser: model.personalLifeDex) }
}

struct PersonalLifeDexView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var browser: LifeDexBrowserModel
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

    var body: some View {
        Group {
            if let id = browser.state.path.last {
                LifeDexDetailView(taxonID: id, browser: browser)
            } else if let error = browser.error {
                BrowseEmptyState(title: L("图鉴暂时无法载入"), symbol: "exclamationmark.triangle", message: error) {
                    Button(L("重试")) { Task { await reload() } }.atlasOperationAction()
                }
            } else if browser.loading && browser.records.isEmpty {
                ProgressView(L("正在读取个人图鉴…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if browser.cards.isEmpty {
                emptyState
            } else { collection }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("page.species")
        .task(id: "\(model.snapshot?.root.path ?? "")-\(model.archiveDisplayRevision)") { await reload() }
        .task(id: preference) { await loadNames() }
        .onChange(of: model.selectedPersonID) { _, _ in synchronizeScope() }
        .onExitCommand {
            guard model.allowsWorkspaceCommands else { return }
            if turning.isPlaying { turning.hurry(); return }
            if !browser.state.path.isEmpty { model.leaveSpeciesPage() }
            else { browser.select(nil); model.selectedSpeciesID = nil }
        }
    }

    // MARK: Overview

    /// What this atlas holds, in three numbers; the page's own controls sit on the right. The second one counts up as cards are
    /// put back; with a filter it is simply another number.
    private var overview: some View {
        let shown = browser.filtered, works = LifeDexCardRecord.workCount(shown), pictured = browser.pictured.filter { !browser.waiting.contains($0.id) }.count
        return HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                metric(shown.count, L("种")).accessibilityIdentifier("lifedex.total")
                metric(pictured, L("种已拍摄")).contentTransition(.numericText(value: Double(pictured))).animation(turning.isPlaying ? AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion) : nil, value: pictured).accessibilityIdentifier("lifedex.pictured")
                metric(works, L("张成片", as: works == 1 ? "one" : nil))
                refineNote
            }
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
        init(width: CGFloat) { cards = min(8, max(2, Int((width + AtlasStyle.cardGap) / (170 + AtlasStyle.cardGap)))) }
    }

    private var collection: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                overview.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY.rounded() } action: { overviewBottom = $0 }
                if browser.filtered.isEmpty {
                    NothingFound(title: L("没有匹配的物种"), clearSearch: browser.state.search.isEmpty ? nil : { browser.update(resetPage: true) { $0.search = "" } },
                                 clearFilters: browser.state.hasFilters ? { browser.clearFilters() } : nil)
                } else { cards(browser.filtered) }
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
            return AtlasTurning.Card(record: record, number: person.flatMap { record.number(personID: $0.id) } ?? 0, year: AtlasPlume.year(of: record), name: names.primary, scientific: names.scientific, nameIsScientific: names.primaryIsScientific)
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
    private func cards(_ records: [LifeDexCardRecord]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AtlasStyle.cardGap, alignment: .top), count: columns.cards),
                  alignment: .leading, spacing: AtlasStyle.Spacing.section) {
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

    @ViewBuilder private func picture(_ record: LifeDexCardRecord) -> some View {
        switch browser.picture(record) {
        case .work(let photo, let crop): StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: 1024, focus: .card, crop: crop).allowsHitTesting(false)
        case .original(let cover): OriginalCoverImage(cover: cover, pixels: 1024)
        case nil: AtlasPlume(year: AtlasPlume.year(of: record))
        }
    }
    /// The photo is the card: square, with the number of works on it; names and the first sighting below. A species without a photo has the
    /// same card, a small feather in the photo's place.
    private func card(_ record: LifeDexCardRecord) -> some View {
        let names = names(record), faceDown = browser.waiting.contains(record.id)
        return Button { open(record) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { picture(record) }
                    .overlay {
                        // Not turned over yet; taken up, its cell is empty.
                        if faceDown { if turning.isPlaying { AtlasStyle.Palette.card } else { AtlasPlume(year: AtlasPlume.year(of: record)) } }
                    }
                    .background {
                        if faceDown || browser.roundNumber != nil {
                            Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { turning.cells[record.id] = $0 }.onDisappear { turning.cells[record.id] = nil }
                        }
                    }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .atlasPhotoHover(radius: AtlasStyle.Radius.card, empty: faceDown || !browser.hasPicture(record))
                    .overlay(alignment: .bottomLeading) { if record.photoCount > 0, !faceDown { AtlasPhotoTag { AtlasPhotoCount(count: record.photoCount) } } }
                VStack(alignment: .leading, spacing: 2) {
                    // The whole line for the name: beside the number, three English names in ten were cut.
                    CardName(name: AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.cardTitle).italic(names.primaryIsScientific), full: names.primary)
                    // The second name and the scientific name share one line, the scientific giving way first.
                    let other = second(record, names), scientific = showScientific && !names.primaryIsScientific
                    if other != nil || scientific {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let other { AtlasTypesetting.text(other).foregroundStyle(AtlasStyle.Palette.soft).layoutPriority(1) }
                            if scientific { Text(names.scientific).italic().foregroundStyle(other == nil ? AtlasStyle.Palette.soft : AtlasStyle.Palette.faint) }
                        }.font(AtlasStyle.Scale.supporting).lineLimit(1)
                    }
                }
                HStack(spacing: 6) {
                    // The date is the first sighting; the label is left off.
                    if let date = firstSeen(record) { Text(date).monospacedDigit() }
                    if browser.question(record.id) != nil { Text(L("待核对")).foregroundStyle(AtlasStyle.Palette.amberText) }
                    Spacer(minLength: 4)
                    Text(number(record)).fontWeight(.semibold).monospacedDigit().foregroundStyle(AtlasStyle.Palette.number).fixedSize()
                    // Ordered by conservation status, each card says its category at the right end of this line.
                    if browser.state.sort == .iucn { IUCNCodeChip(category: browser.iucnCategory(record)) }
                }
                .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
            }
            .foregroundStyle(AtlasStyle.Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .open))
        .modifier(LifeDexItem(record: record, label: cardLabel(record), open: { open(record) }))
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

/// What every species on the page shares, card or row: the label, and the menu.
private struct LifeDexItem: ViewModifier {
    @EnvironmentObject private var model: AppModel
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
                Button(L("在出行中查看")) { model.showSpeciesOutings(record.taxon.id) }
                if LifeDexCardRecord.workCount([record]) > 0 { Button(L("在照片中查看")) { Task { await model.showSpeciesActivityPhotos(record.taxon.id) } } }
            }
    }
}

/// A filter as a pill: "全部地区" until something is chosen, then the choice in blue. The menu lists each choice with
/// how many species it would show; the current one has a tinted row.
