import AppKit
import NatureAtlasCore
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
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var secondName = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    /// Redraws the cards as IUCN categories arrive, for the order by conservation status.
    @ObservedObject private var iucn = IUCNSync.shared
    @State private var viewportHeight: CGFloat = 600
    /// Card and list columns for the page's width: kept as counts, so resizing the window redraws the page only when a
    /// column comes or goes.
    @State private var columns = Columns(width: 900)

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
            if !browser.state.path.isEmpty { model.leaveSpeciesPage() }
            else { browser.select(nil); model.selectedSpeciesID = nil }
        }
    }

    // MARK: Overview

    /// What this atlas holds, in two numbers (the sections below count their own species); the page's own controls sit on the right.
    private var overview: some View {
        let shown = browser.filtered, works = LifeDexCardRecord.workCount(shown)
        return HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                metric(shown.count, L("种")).accessibilityIdentifier("lifedex.total")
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
        let filters = [browser.regionTitle, state.year.map { L("\($0) 年") }, browser.taxonTitle].compactMap { $0 }
        if !phrase.isEmpty || !filters.isEmpty {
            AtlasRefineNote(words: phrase.isEmpty ? [] : [phrase], filters: filters) {
                browser.update(resetPage: true) { value in
                    value.search = ""; value.region = nil; value.year = nil; value.order = nil; value.family = nil
                }
            }
        }
    }

    // MARK: Collection

    /// Species with a picture as square cards, as many as fit (two to eight); the rest stay a compact list.
    struct Columns: Equatable {
        let cards: Int, list: Int
        init(width: CGFloat) {
            cards = min(8, max(2, Int((width + AtlasStyle.cardGap) / (170 + AtlasStyle.cardGap))))
            list = min(4, max(1, Int((width + PersonalLifeDexView.listGap) / (360 + PersonalLifeDexView.listGap))))
        }
    }
    private var cardColumns: Int { columns.cards }
    /// Narrow columns keep a date near its name; up to four across.
    private var listColumns: Int { columns.list }
    private static let listGap: CGFloat = 20

    private var collection: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // Spacing carries the levels, no rules: 40 between the numbers and each section, 12 from a title to its cards.
            VStack(alignment: .leading, spacing: 40) {
                overview
                if browser.filtered.isEmpty {
                    NothingFound(title: L("没有匹配的物种"), clearSearch: browser.state.search.isEmpty ? nil : { browser.update(resetPage: true) { $0.search = "" } },
                                 clearFilters: browser.state.hasFilters ? { browser.clearFilters() } : nil)
                } else {
                    let pictured = browser.pictured, unpictured = browser.unpictured
                    if !pictured.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            sectionTitle(L("已拍摄"), L("\(pictured.count) 种"))
                            cards(pictured)
                        }
                    }
                    if !unpictured.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            sectionTitle(L("仅在清单中"), L("\(unpictured.count) 种"))
                            list(unpictured)
                        }
                    }
                }
            }
            .atlasPagePadding().frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .topLeading)
        }
        // Measure the viewport, not the content: content sized from its own width would feed back into itself.
        .onGeometryChange(for: Columns.self) { [contentLimit, inset] in Columns(width: max(320, (AtlasPageMetrics.contentWidth($0.size.width, limit: contentLimit) - inset * 2).rounded(.down))) } action: { columns = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
        // Coming back (from a species page or another page) puts the collection where it was; only without a kept place
        // is the species last opened brought into view.
        .atlasRemembersScroll(page: "atlas", context: browser.personID?.uuidString ?? "")
        .onAppear {
            guard ScrollMemory.saved["atlas"]?.context != (browser.personID?.uuidString ?? "") else { return }
            if let id = browser.state.selectedID { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } }
        }
        .accessibilityIdentifier("lifedex.collection")
        }
    }

    private func sectionTitle(_ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(AtlasStyle.Scale.section)
            Text(subtitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
        }
    }

    private func cards(_ records: [LifeDexCardRecord]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AtlasStyle.cardGap, alignment: .top), count: cardColumns),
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

    /// The photo is the card: square, with the number of works on it; names and the first sighting below.
    private func card(_ record: LifeDexCardRecord) -> some View {
        let names = names(record)
        return Button { open(record) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        switch browser.picture(record) {
                        case .work(let photo, let crop): StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: 1024, focus: .card, crop: crop).allowsHitTesting(false)
                        case .original(let cover): OriginalCoverImage(cover: cover, pixels: 1024)
                        case nil: AtlasStyle.Palette.raised
                        }
                    }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .atlasPhotoHover(radius: AtlasStyle.Radius.card)
                    .overlay(alignment: .bottomLeading) { if record.photoCount > 0 { AtlasPhotoTag { AtlasPhotoCount(count: record.photoCount) } } }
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
                    // The date is the first sighting; the label is left off, as in the list below.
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

    /// Species without a picture: number, name, scientific name and first sighting, in up to four columns on one flat card,
    /// with a hairline between columns so a row is read across its own column.
    private static func rows(_ count: Int, columns: Int) -> Int { max(1, (count + columns - 1) / max(1, columns)) }
    private func listRow(_ record: LifeDexCardRecord, last: Bool) -> some View {
        let names = names(record)
        return Button { open(record) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // The number never gives way: a long name (爪哇八哥 (白尾八哥)) broke "0083" over two lines.
                Text(number(record)).font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.number).fixedSize()
                AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.body).italic(names.primaryIsScientific).foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1).layoutPriority(1)
                // One text, as in an outing's list: it is cut once, at its end, so the scientific name gives way first.
                let other = second(record, names).map { AtlasTypesetting.text($0).foregroundColor(AtlasStyle.Palette.soft) }
                let scientific = showScientific && !names.primaryIsScientific ? Text(names.scientific).italic().foregroundColor(AtlasStyle.Palette.faint) : nil
                if other != nil || scientific != nil { Text.run([other, scientific].compactMap { $0 }, separator: "  ").font(AtlasStyle.Scale.supporting).lineLimit(1) }
                Spacer(minLength: 6)
                if browser.question(record.id) != nil { Text(L("待核对")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).fixedSize() }
                // Dates never wrap; the scientific name gives way first.
                if let date = firstSeen(record) { Text(date).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize() }
                if browser.state.sort == .iucn { IUCNCodeChip(category: browser.iucnCategory(record)).fixedSize() }
            }
            .padding(.horizontal, 8).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(.plain).atlasHover(radius: AtlasStyle.Radius.thumbnail)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1).padding(.horizontal, 8).allowsHitTesting(false) } }
        .modifier(LifeDexItem(record: record, label: cardLabel(record), open: { open(record) }))
    }
    private func list(_ records: [LifeDexCardRecord]) -> some View {
        let columns = listColumns, rows = Self.rows(records.count, columns: columns)
        // Numbers read down each column, then on to the next, like a printed checklist.
        return HStack(alignment: .top, spacing: Self.listGap) {
            ForEach(0..<columns, id: \.self) { column in
                VStack(spacing: 0) {
                    let shown = Array(records.dropFirst(column * rows).prefix(rows))
                    ForEach(shown) { listRow($0, last: $0.id == shown.last?.id) }
                }.frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .background {
            GeometryReader { proxy in
                let column = (proxy.size.width - Self.listGap * CGFloat(columns - 1)) / CGFloat(columns)
                ForEach(1..<max(1, columns), id: \.self) { index in
                    Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(width: 1, height: max(0, proxy.size.height - 12))
                        .position(x: CGFloat(index) * (column + Self.listGap) - Self.listGap / 2, y: proxy.size.height / 2)
                }
            }.allowsHitTesting(false)
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }

    @ViewBuilder private var emptyState: some View {
        if model.isEnrichingAfterImport { NamesArrivingView() } else { BrowseEmptyState(title: L("图鉴中尚无物种"), symbol: "bird", message: L("导入 eBird 清单或鉴定成片后，新物种自动收录并编号。")) {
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
