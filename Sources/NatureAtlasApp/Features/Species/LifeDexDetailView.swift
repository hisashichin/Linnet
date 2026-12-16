import NatureAtlasCore
import SwiftUI

/// One species' page, opened from a card: a title card with its names and the chosen cover, the numbers, then the
/// sightings beside the classification and IUCN status at the same height, and the works as their own wall below.
/// Nothing is said twice: the names are only in the title card, the counts only in the numbers.
/// What a species page last showed, by species and member, so opening it again shows that at once and reads afresh
/// behind it (the page used to open empty, with a spinner, and then fill in and push everything down).
@MainActor enum LifeDexDetailCache {
    struct Content {
        var history: [ObservationJournalEntry]; var sightings: Int; var works: [Photo]; var workTotal: Int
        var firstLocations: [UUID: Location]; var carryOver: LifeDexReidentification?; var iucn: IUCNLookup?
        /// What tells two readings apart, for setting only what changed.
        var signature: String {
            ([history.map { $0.id.uuidString }.joined(separator: ","), String(sightings), works.map { "\($0.id)\($0.metadata.revision)" }.joined(separator: ","),
              String(workTotal), firstLocations.map { "\($0.key)\($0.value.id)" }.sorted().joined(separator: ","), carryOver.map { "\($0.id)" } ?? ""]).joined(separator: "|")
        }
    }
    static var content: [String: Content] = [:]
    static func key(_ taxonID: UUID, _ personID: UUID?) -> String { taxonID.uuidString + "|" + (personID?.uuidString ?? "") }
}

struct LifeDexDetailView: View {
    let taxonID: UUID
    @ObservedObject var browser: LifeDexBrowserModel
    init(taxonID: UUID, browser: LifeDexBrowserModel) {
        self.taxonID = taxonID; self.browser = browser
        if let kept = LifeDexDetailCache.content[LifeDexDetailCache.key(taxonID, browser.personID)] {
            _history = State(initialValue: kept.history); _sightings = State(initialValue: kept.sightings)
            _works = State(initialValue: kept.works); _workTotal = State(initialValue: kept.workTotal)
            _firstLocations = State(initialValue: kept.firstLocations); _carryOver = State(initialValue: kept.carryOver)
            _loaded = State(initialValue: true); _loading = State(initialValue: false)
            if let iucn = kept.iucn { _iucn = State(initialValue: iucn) }
        }
    }
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasPageInset) private var inset
    @Environment(\.atlasContentMaxWidth) private var contentLimit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history: [ObservationJournalEntry] = []
    @State private var sightings = 0
    @State private var works: [Photo] = []
    @State private var workTotal = 0
    @State private var firstLocations: [UUID: Location] = [:]
    @State private var error: String?
    @State private var loading = true
    @State private var allWorks = false
    @State private var width: CGFloat = 900
    @State private var iucn: IUCNLookup = .loading
    @FocusState private var focused: Bool
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var secondName = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    /// The facts table's height, which the sightings card takes; and one sighting row's, to know how many fit.
    @State private var factsHeight: CGFloat = 0
    @State private var rowHeight: CGFloat = 52
    @State private var allSightings = false
    /// Whether this species' sightings and works have been read once, so the numbers never show a passing 0.
    @State private var loaded = false
    /// A sighting eBird re-identified, when this species is on either side of it: the new species may take the old one's number.
    @State private var carryOver: LifeDexReidentification?
    @State private var confirmsCarryOver = false
    @State private var carrying = false
    private var record: LifeDexCardRecord? { browser.cards.first { $0.id == taxonID } }
    /// One store for the app's life: statuses are kept on disk and in memory between pages.
    @ObservedObject private var iucnSync = IUCNSync.shared

    var body: some View {
        Group {
            if let record {
                ScrollView {
                    // The way back is in the toolbar, where the viewer's is.
                    VStack(alignment: .leading, spacing: 0) {
                        hero(record)
                        if let carryOver { carryOverNotice(carryOver).padding(.top, 16) }
                        if let error { Text(error).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled).padding(.top, 12) }
                        dataArea(record).padding(.top, 26)
                        // Without works the numbers already say 0; an empty wall would say it again.
                        if !works.isEmpty { worksSection.padding(.top, 30) }
                    }
                    .atlasPagePadding().frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(320, (AtlasPageMetrics.contentWidth($0, limit: contentLimit) - inset * 2).rounded(.down)) }
                // Holding focus lets Escape (and ⌘[) lead back to the grid.
                .focusable().focused($focused).focusEffectDisabled()
                .onAppear { focused = true }
                .onKeyPress(.escape) { browser.update { $0.path = [] }; return .handled }
            } else if browser.loading || browser.records.isEmpty {
                // Opened straight from a saved page: the atlas is still being read, which is not a missing record.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: AtlasStyle.Spacing.section) {
                    AtlasUnavailable(title: "暂时无法读取此收录", icon: "questionmark.folder", description: "返回图鉴并刷新资料。永久编号不会因此删除。")
                }.atlasPagePadding()
            }
        }
        .atlasRemembersScroll(page: "species", context: taxonID.uuidString)
        .accessibilityIdentifier("lifedex.detail")
        .confirmationDialog(carryOver.map { "让\(speciesName($0.toTaxonID))沿用 No. \(String(format: "%04d", $0.keptNumber))？" } ?? "", isPresented: $confirmsCarryOver, titleVisibility: .visible) {
            Button("沿用编号") { if let carryOver { Task { await applyCarryOver(carryOver) } } }
            Button("取消", role: .cancel) {}
        } message: {
            if let item = carryOver {
                Text("将先自动保存资料库快照。\(speciesName(item.fromTaxonID))的收录撤下，\(speciesName(item.toTaxonID))改为 No. \(String(format: "%04d", item.keptNumber))，No. \(String(format: "%04d", item.releasedNumber)) 留给下一个新物种。本次更正将记入图鉴的审计记录。")
            }
        }
        // Opened straight from a saved page, the atlas may still be loading; read again once its record is there.
        .task(id: "\(taxonID)-\(browser.personID?.uuidString ?? "")-\(model.archiveDisplayRevision)-\(record != nil)") { await loadContext() }
        .task(id: "\(record?.taxon.fields.scientificName ?? "")-\(iucnSync.revision)-\(iucnSync.running)") { await loadIUCN() }
    }

    // MARK: Title card and numbers

    private func entry(_ record: LifeDexCardRecord) -> PersonalLifeDexEntry? {
        record.entries.first { $0.owner.id == browser.personID } ?? record.entries.first
    }
    /// "首见 2025年1月1日 · 台東区--上野恩賜公園": the place as eBird names it, as the outings page writes it, set
    /// in its own language.
    private func firstSeen(_ record: LifeDexCardRecord) -> Text? {
        guard let entry = entry(record), let date = entry.state.discovery?.firstKnownOn else { return nil }
        let line = Text("首见 " + OutingText.full(String(date.prefix(10))))
        guard let location = firstLocations[entry.owner.id] else { return line }
        return Text.run([line, AtlasTypesetting.place(locationNameParts(location.fields.name).primary, location: location)], separator: " · ")
    }
    private func speciesName(_ id: UUID) -> String {
        browser.records.first { $0.taxon.id == id }.map { browser.names($0.taxon, preference: namePreference).primary } ?? "新物种"
    }
    /// Shown on both species' pages: eBird moved the sighting, so the new species may keep the number it was first given.
    private func carryOverNotice(_ item: LifeDexReidentification) -> some View {
        let kept = String(format: "%04d", item.keptNumber), released = String(format: "%04d", item.releasedNumber)
        return HStack(alignment: .center, spacing: 14) {
            AtlasIcon(symbol: "arrow.clockwise", size: 15).foregroundStyle(AtlasStyle.Palette.amberText)
            VStack(alignment: .leading, spacing: 3) {
                Text("eBird 中此记录已改为\(speciesName(item.toTaxonID))").font(AtlasStyle.Scale.body.weight(.medium))
                Text("\(speciesName(item.toTaxonID))可沿用\(speciesName(item.fromTaxonID))的 No. \(kept)，当前的 No. \(released) 将留给下一个新物种。")
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            Spacer(minLength: 8)
            if carrying { ProgressView().controlSize(.small) }
            Button("沿用 No. \(kept)") { confirmsCarryOver = true }
                .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)).disabled(carrying).accessibilityIdentifier("lifedex.detail.carryOver")
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(AtlasStyle.Palette.amber.opacity(0.10), in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
    private func applyCarryOver(_ item: LifeDexReidentification) async {
        carrying = true; defer { carrying = false }
        do {
            let store = try await model.workspace.library()
            try await store.applyLifeDexReidentification(item, reason: "eBird 中改鉴定，新物种沿用原编号")
            carryOver = nil
            await model.refresh()
            // The old species' entry is gone; its page leads on to the new species, now under the old number.
            browser.update { $0.path = [item.toTaxonID] }
        } catch { self.error = model.describe(error) }
    }
    private func backTitle() -> String? { record.map { browser.names($0.taxon, preference: namePreference).primary } }

    /// The title card and, beside it, the species' chosen work as its own card, as wide as the column below it, so the
    /// page stands in two columns. The card holds the number, the name, the second name when one is chosen in 设置, the
    /// italic scientific name unless turned off, the IUCN status and the first sighting, the months it was recorded in at
    /// its top right, and at its foot the numbers.
    /// Without a work it shows the confirmed original the atlas uses (film mark), else the card is alone at full width.
    private func hero(_ record: LifeDexCardRecord) -> some View {
        let photo = record.representativePhoto?.id ?? works.first?.id
        let coverWidth: CGFloat = width >= 760 ? 340 : min(340, max(200, (width * 0.38).rounded()))
        return HStack(alignment: .top, spacing: 22) {
            // The card is as tall as its text; the cover takes that height, so no gap opens above the numbers.
            titleCard(record)
            if let photo {
                Button { if works.contains(where: { $0.id == photo }) { model.openPhotoBrowser(photo, photos: works, backTitle: backTitle()) } } label: {
                    Color.clear.overlay { StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: 1400, focus: .card).allowsHitTesting(false) }
                        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                }
                .buttonStyle(.plain).frame(width: coverWidth).frame(maxHeight: .infinity)
            } else if let original = browser.originalCover(record) {
                // No finished photo yet: the confirmed original the atlas shows, marked as one.
                OriginalCoverImage(cover: original, pixels: 1536).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                    .frame(width: coverWidth).frame(maxHeight: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    private func titleCard(_ record: LifeDexCardRecord) -> some View {
        let f = record.taxon.fields, names = browser.names(record.taxon, preference: namePreference)
        let second = secondName.name(f, primary: names.primary) { browser.localName(record.id, language: $0) }
        let number = entry(record).map { String(format: "No. %04d", $0.permanentNumber) }, seen = firstSeen(record)
        let assessed: IUCNStatus? = { if case .found(let status) = iucn, status.isAssessed { return status }; return nil }()
        let months = SpeciesMonths.seen(browser.sightings(of: record)?.months ?? [], first: entry(record)?.state.discovery?.firstKnownOn)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 24) {
                // Two groups: the number and the names close together; the status and the first sighting below them.
                VStack(alignment: .leading, spacing: 0) {
                    if let number { Text(number).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.number) }
                    AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.speciesTitle).italic(names.primaryIsScientific).lineLimit(2).textSelection(.enabled)
                    if let second {
                        AtlasTypesetting.text(second).font(.system(size: 15)).padding(.top, 2).textSelection(.enabled)
                    }
                    if showScientific, !names.primaryIsScientific {
                        AtlasTypesetting.text(f.scientificName).italic().font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).textSelection(.enabled).padding(.top, 4)
                    }
                    if assessed != nil || record.needsReview {
                        HStack(spacing: 10) {
                            if let assessed { IUCNBadge(status: assessed) }
                            if record.needsReview { AtlasStatusChip("证据待审核 · 编号保留", tone: .attention) }
                        }.padding(.top, 18)
                    }
                    if let seen { seen.font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).padding(.top, 10) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // About as tall as the text beside it; at the window's smallest width there is still room for both.
                if !months.isEmpty { SpeciesMonths(months: months) }
            }
            Spacer(minLength: 0)
            Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1).padding(.top, 20)
            numbers(record).padding(.top, 16)
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .padding(.horizontal, 32).padding(.top, 26).padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }

    /// Sightings, places and works, then the ways on. Until they are read a small spinner stands in, not a row of 0.
    private func numbers(_ record: LifeDexCardRecord) -> some View {
        let places = Set(history.compactMap { $0.location?.id }).count
        return HStack(alignment: .center, spacing: 10) {
            if loaded {
                HStack(alignment: .firstTextBaseline, spacing: 26) {
                    metric(sightings, "次观察")
                    metric(places, "个地点")
                    metric(workTotal, "张成片")
                }
            } else {
                ProgressView().controlSize(.small).frame(height: 30)
            }
            Spacer(minLength: 8)
            if record.needsReview || record.needsReconciliation {
                Button("审核与更新") { model.isLifeDexPreparationPresented = true }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber))
            }
            if sightings > 0 {
                Button("在出行中查看") { model.showSpeciesOutings(taxonID) }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue))
                    .accessibilityIdentifier("lifedex.detail.outings")
            }
        }
        .frame(height: 30)
    }
    private func metric(_ value: Int, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value.formatted(.number.grouping(.never))).font(AtlasStyle.Scale.metric)
            Text(unit).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
        }.accessibilityElement(children: .combine)
    }

    private func sectionTitle(_ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(AtlasStyle.Scale.section)
            Text(subtitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
        }
    }

    /// The two kinds of rows side by side at one height: the sightings take the height of the classification table,
    /// showing the latest that fit; "全部 N 次" lets the rest scroll inside that height, as the statistics' lists do.
    /// Stacked when narrow, where the sightings show five and unfold in place.
    @ViewBuilder private func dataArea(_ record: LifeDexCardRecord) -> some View {
        if width >= 760 {
            HStack(alignment: .top, spacing: 22) {
                sightingsSection(record, height: factsHeight > 0 ? factsHeight : nil).frame(maxWidth: .infinity, alignment: .leading)
                facts(record.taxon).frame(width: 340)
            }
        } else {
            VStack(alignment: .leading, spacing: 26) { sightingsSection(record, height: nil); facts(record.taxon) }
        }
    }

    // MARK: Works

    /// The works as the works wall shows them: dense squares cut from the middle of each photo, as many a row as the
    /// wall's medium size; two rows until the pill shows the rest. A click opens the viewer.
    private var workColumns: Int { PhotoTimeline.columns(size: 1, width: width) }
    private var worksSection: some View {
        let limit = workColumns * 2, shown = allWorks ? works : Array(works.prefix(limit))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                sectionTitle("成片", "")
                Spacer(minLength: 8)
                if works.count > limit {
                    // The page reads up to 200; past that it opens what it read and 照片 has them all.
                    Button(allWorks ? "收起" : workTotal > works.count ? "展开前 \(works.count) 张" : "全部 \(works.count) 张") {
                        withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion)) { allWorks.toggle() }
                    }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: allWorks ? "chevron.up" : "chevron.down"))
                }
                if workTotal > works.count {
                    Button("在照片中查看全部 \(workTotal) 张") { Task { await model.showSpeciesActivityPhotos(taxonID) } }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue))
                }
            }
            if works.isEmpty {
                Text(loading ? "正在读取…" : "尚无成片。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                    .padding(22).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: workColumns), spacing: 4) {
                ForEach(shown) { photo in
                    // No caption on hover: the squares stay plain; brighter with a light edge is enough.
                    PhotoTimelineCell(photo: photo, selected: false, name: nil,
                                      hover: { _ in }, select: { model.openPhotoBrowser(photo.id, photos: works, backTitle: backTitle()) },
                                      open: { model.openPhotoBrowser(photo.id, photos: works, backTitle: backTitle()) }, press: .open, spoken: backTitle()) {
                        Button("查看大图") { model.openPhotoBrowser(photo.id, photos: works, backTitle: backTitle()) }
                        Button("在 Finder 中显示") { Task { await model.revealPhoto(photo.id) } }
                    }
                }
            }
        }
    }

    // MARK: Sightings

    private func countText(_ observation: Observation) -> String {
        switch observation.fields.count { case .exact(let n): "\(n) 只"; case .unknown: "未计数"; case .notRecorded: "" }
    }
    /// How many rows fit the card: all of them in a stack only up to five.
    private func foldedCount(_ height: CGFloat?) -> Int {
        guard let height else { return 5 }
        return max(3, Int(((height - 12) / max(rowHeight, 30)).rounded(.down)))
    }
    private func sightingsSection(_ record: LifeDexCardRecord, height: CGFloat?) -> some View {
        let fit = foldedCount(height), folded = Array(history.prefix(fit)), more = history.count > fit
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                sectionTitle("观察记录", "")
                Spacer(minLength: 8)
                if more || allSightings {
                    Button(allSightings ? "收起" : "全部 \(sightings) 次") {
                        withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion)) { allSightings.toggle() }
                    }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: allSightings ? "chevron.up" : "chevron.down"))
                    .accessibilityIdentifier("lifedex.detail.allSightings")
                }
            }
            .frame(height: 24)
            Group {
                if loading && history.isEmpty {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if history.isEmpty {
                    Text(record.photographed ? "此收录来自已确认的照片，尚无观察记录。" : "证据待核对，原编号保留。")
                        .font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if allSightings, height != nil {
                    StatisticsScrollingList(rowHeight: rowHeight, unit: "次") {
                        ForEach(history) { item in sightingRow(item, last: item.id == history.last?.id) }
                        if sightings > history.count { listedOnly }
                    }
                } else {
                    let rows = allSightings ? history : folded
                    // A full fold shares the card's height out among its rows, so the bottom gap matches the top.
                    let fill: CGFloat? = !allSightings && rows.count == fit ? height.map { ($0 - 12) / CGFloat(fit) } : nil
                    VStack(spacing: 0) {
                        ForEach(rows) { item in sightingRow(item, last: item.id == rows.last?.id, fill: fill) }
                        if allSightings, sightings > history.count { listedOnly }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            // The same inset all round, so a highlighted first or last row sits as far from the edge as from the sides.
            .padding(6)
            .frame(height: height.map { max(0, $0) }, alignment: .top)
            .frame(maxWidth: .infinity)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        }
    }
    private var listedOnly: some View {
        Text("仅列出最近 \(history.count) 次，完整记录请在出行中查看。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            .padding(.horizontal, 8).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// Date and weekday, the place in its own words with the English below, the count; a click opens that outing.
    private func sightingRow(_ item: ObservationJournalEntry, last: Bool, fill: CGFloat? = nil) -> some View {
        let f = item.observation.fields, place = item.location.map { locationNameParts($0.fields.name) }
        return Button { Task { await model.openOuting(forObservation: item.id) } } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(OutingText.full(f.observedOn)).font(AtlasStyle.Scale.body.weight(.medium)).monospacedDigit()
                    Text([OutingText.weekday(f.observedOn), f.observedTime.map { String($0.prefix(5)) }].compactMap { $0 }.joined(separator: " "))
                        .font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                }.frame(width: 112, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    (place.map { AtlasTypesetting.place($0.primary, location: item.location) } ?? Text("地点未记录")).font(AtlasStyle.Scale.body).lineLimit(1)
                    if let english = place?.secondary { AtlasTypesetting.text(english).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Text(countText(item.observation)).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize()
                AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
            }
            .foregroundStyle(AtlasStyle.Palette.ink)
            .padding(.horizontal, 8).padding(.vertical, 10)
            // The row's own height, before it is stretched, tells how many fit.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0 > 30, abs($0 - rowHeight) > 0.5 { rowHeight = $0 } }
            .frame(height: fill).contentShape(.rect)
        }
        .buttonStyle(.plain).atlasHover(radius: 6)
        // Hairlines run the row's width, as the table's beside it do.
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1).padding(.horizontal, 8).allowsHitTesting(false) } }
        .accessibilityIdentifier("lifedex.evidence." + item.id.uuidString)
    }

    // MARK: Species facts

    /// The classification, the Latin first with the order's and family's name after it when the first species name is
    /// Chinese (the fixed lists are Chinese only; there is no reliable Chinese for genera), and the IUCN status on its
    /// scale, and where they come from. The names are in the title card.
    private func facts(_ taxon: Taxon) -> some View {
        let l = taxon.fields.lineage, chinese = namePreference.language() == .chinese
        func clean(_ value: String?) -> String? { value.flatMap { let v = $0.trimmingCharacters(in: .whitespaces); return v.isEmpty ? nil : v } }
        func ranked(_ latin: String?, _ local: (String) -> String) -> FactValue? {
            clean(latin).map { latin in let name = local(latin); return .rank(local: name == latin || !chinese ? nil : name, latin: latin) }
        }
        let rows: [(String, FactValue)] = [
            ranked(l.orderName, browser.orderName).map { ("目", $0) },
            ranked(l.family, browser.familyName).map { ("科", $0) },
            clean(l.genus).map { ("属", .italic($0)) },
            ("IUCN", .iucn),
            sources(taxon).isEmpty ? nil : ("来源", .sources(sources(taxon))),
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("分类与保护", "").frame(height: 24)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    let scale: Bool = { if case .iucn = row.1, case .found = iucn { return true }; return false }()
                    HStack(alignment: scale ? .center : .firstTextBaseline, spacing: 10) {
                        Text(row.0).foregroundStyle(AtlasStyle.Palette.soft).frame(width: 64, alignment: .leading)
                        factView(row.1, taxon: taxon).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(AtlasStyle.Scale.body).padding(.horizontal, 14).padding(.vertical, 9)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1).padding(.horizontal, 14) } }
                }
            }
            .padding(.vertical, 6)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            .textSelection(.enabled)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if abs($0 - factsHeight) > 0.5 { factsHeight = $0 } }
        }
    }
    private enum FactValue { case text(String), japanese(String), italic(String), quiet(String), rank(local: String?, latin: String), iucn, sources([FactSource]) }
    private struct FactSource: Identifiable { let name: String; let url: URL; var id: String { name } }
    @ViewBuilder private func factView(_ value: FactValue, taxon: Taxon) -> some View {
        switch value {
        case .text(let text): Text(text)
        case .japanese(let text): Text(text).typesettingLanguage(Locale.Language(identifier: "ja"))
        case .italic(let text): Text(text).italic()
        case .quiet(let text): Text(text).foregroundStyle(AtlasStyle.Palette.soft)
        case .rank(let local, let latin):
            // Orders and families are upright (only genera and species are italic); the Latin first, the name after.
            if let local { Text.run([Text(latin), Text(" · ").foregroundStyle(AtlasStyle.Palette.faint), Text(local).foregroundStyle(AtlasStyle.Palette.soft)]) } else { Text(latin) }
        case .iucn: iucnFact(taxon)
        case .sources(let sources):
            HStack(spacing: 5) {
                ForEach(sources) { source in
                    if source.id != sources.first?.id { Text("·").foregroundStyle(AtlasStyle.Palette.faint) }
                    Link(destination: source.url) { HStack(spacing: 3) { Text(source.name); AtlasIcon(symbol: "arrow.up.right", size: 9) }.contentShape(.rect) }
                        .buttonStyle(.plain).foregroundStyle(AtlasStyle.Palette.blue)
                }
            }
            .font(AtlasStyle.Scale.supporting)
        }
    }
    /// Where the names and classification come from (eBird asks for it, with a link, wherever its data is shown) and,
    /// when there is a status, the Red List: each the species' own page when it is known.
    private func sources(_ taxon: Taxon) -> [FactSource] {
        var sources: [FactSource] = []
        if let page = browser.eBirdPage(taxon) { sources.append(FactSource(name: "eBird", url: page)) }
        if case .found(let status) = iucn, status.isAssessed, let url = status.url ?? IUCNLookup.search(status.listedName ?? taxon.fields.scientificName) {
            sources.append(FactSource(name: "IUCN 红色名录", url: url))
        }
        return sources
    }
    /// The scale with the species' place on it; or why there is none.
    @ViewBuilder private func iucnFact(_ taxon: Taxon) -> some View {
        switch iucn {
        case .loading:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("正在取得…") }.font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        case .noKey: Text("AviList 中没有与此物种对应的评估（eBird 与 BirdLife 的物种划分不同）。可在设置 › 物种资料中填写 IUCN 令牌补全。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                .fixedSize(horizontal: false, vertical: true)
        case .unavailable(let reason): Text(reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        case .found(let status) where !status.isAssessed:
            Text("IUCN 红色名录中未找到此学名。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        case .found(let status):
            VStack(alignment: .leading, spacing: 0) {
                IUCNScale(category: status.category)
                // The category is in the title card; the Red List is named in the row below, AviList on 设置's 关于.
                if let note = iucnNote(status) {
                    Text(note).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
                }
            }
        }
    }

    /// DD and NE, which are not on the scale, by name; a species found under the Red List's own name says that name.
    private func iucnNote(_ status: IUCNStatus) -> String? {
        let parts = [IUCNScale.codes.contains(status.category) ? nil : status.name, status.listedName.map { "IUCN 学名 " + $0 }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// AviList's status or the kept one only: the batch in `IUCNSync` asks the IUCN, so opening a page never reads the keychain.
    private func loadIUCN() async {
        guard let scientific = record?.taxon.fields.scientificName else { return }
        if let kept = await iucnSync.status(scientific) {
            iucn = .found(kept)
            LifeDexDetailCache.content[LifeDexDetailCache.key(taxonID, browser.personID)]?.iucn = iucn
            return
        }
        guard !Task.isCancelled else { return }
        if !IUCNKeychain.hasKey { iucn = .noKey }
        else if iucnSync.running { iucn = .loading }
        else if IUCNStatusStore.canLookUp(scientific) { iucn = .unavailable(iucnSync.problem ?? "尚未取得，下次打开图鉴时将重试。") }
        else { iucn = .unavailable("此学名无法在 IUCN 查询。") }
    }

    private func loadContext() async {
        guard let record else { loading = browser.loading; return }
        // With last time's content on show, reading again stays out of sight.
        if !loaded { loading = true }
        if error != nil { error = nil }
        defer { if loading { loading = false } }
        do {
            let store = try await model.workspace.library()
            var filter = ObservationJournalFilter(); filter.taxonID = taxonID
            filter.personID = model.selectedPersonID; filter.lifeDexEvidenceOnly = true
            let journal = try await store.observationJournal(filter, limit: 200)
            var photos = PhotoBrowseFilter(); photos.taxonID = taxonID; photos.personID = model.selectedPersonID
            photos.mediaRole = .personal; photos.lifeDexEvidenceOnly = true
            let page = try await store.browsePhotos(photos, limit: 200)
            let locations = try await lifeDexFirstLocations(store: store, record: record)
            let owners = Set(record.entries.map(\.owner.id))
            let reidentification = try await store.lifeDexReidentifications().first { owners.contains($0.personID) && ($0.fromTaxonID == taxonID || $0.toTaxonID == taxonID) }
            guard !Task.isCancelled else { return }
            let key = LifeDexDetailCache.key(taxonID, browser.personID)
            var fresh = LifeDexDetailCache.Content(history: journal.entries, sightings: journal.total, works: page.photos, workTotal: page.total,
                                                   firstLocations: locations, carryOver: reidentification, iucn: LifeDexDetailCache.content[key]?.iucn)
            // Set only when something changed, so a page shown from what was kept does not redraw for the same content.
            if !loaded || fresh.signature != LifeDexDetailCache.content[key]?.signature {
                history = journal.entries; sightings = journal.total; loaded = true
                works = page.photos; workTotal = page.total
                firstLocations = locations; carryOver = reidentification
            }
            fresh.iucn = LifeDexDetailCache.content[key]?.iucn
            LifeDexDetailCache.content[key] = fresh
        } catch { if !Task.isCancelled { self.error = model.describe(error) } }
    }
}

/// The months of the year a species was ever recorded in, all years together: twelve numbered squares in order,
/// three a row, the recorded ones blue, so when it is around shows at a glance.
struct SpeciesMonths: View {
    let months: Set<Int>
    /// From the "yyyy-MM" of every outing it was on, and its first date (a first sighting may come from a photo alone).
    nonisolated static func seen(_ months: Set<String>, first: String?) -> Set<Int> {
        Set(months.union(first.map { [$0] } ?? []).compactMap { value in
            let parts = value.split(separator: "-")
            return parts.count >= 2 ? Int(parts[1]).flatMap { (1...12).contains($0) ? $0 : nil } : nil
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("见到的月份").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            VStack(spacing: 4) { row(1...3); row(4...6); row(7...9); row(10...12) }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("见到的月份：" + months.sorted().map { "\($0) 月" }.joined(separator: "、"))
    }
    private func row(_ range: ClosedRange<Int>) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(range), id: \.self) { month in
                let on = months.contains(month)
                Text(verbatim: "\(month)").font(AtlasStyle.Scale.label).monospacedDigit()
                    .foregroundStyle(on ? AtlasStyle.Palette.blue : AtlasStyle.Palette.faint)
                    .frame(width: 26, height: 22)
                    .background(on ? AtlasStyle.Palette.selectedFill : AtlasStyle.Palette.ink.opacity(0.04), in: .rect(cornerRadius: AtlasStyle.Radius.tag))
            }
        }
    }
}

func lifeDexFirstLocations(store: LibraryStore, record: LifeDexCardRecord) async throws -> [UUID: Location] {
    var locations: [UUID: Location] = [:]
    for entry in record.entries {
        guard let discovery = entry.state.discovery else { continue }
        for evidence in discovery.evidence where locations[entry.owner.id] == nil {
            try Task.checkCancellation()
            if evidence.kind == .observation {
                var exact = ObservationJournalFilter(); exact.observationID = evidence.recordID
                if let original = try await store.observationJournal(exact, limit: 1).entries.first,
                   original.observation.fields.observedOn == discovery.firstKnownOn, original.observation.fields.taxonID == record.id,
                   original.observers.contains(where: { $0.id == entry.owner.id }) { locations[entry.owner.id] = original.location }
            } else {
                let photo = try await store.photoDetail(id: evidence.recordID).photo
                if photo.fields.photographerPersonID == entry.owner.id, let id = photo.fields.locationID {
                    locations[entry.owner.id] = try await store.locations(limit: 10_000).first { $0.id == id }
                }
            }
        }
    }
    return locations
}

/// Where a species page's IUCN status stands.
enum IUCNLookup {
    case loading, noKey, unavailable(String), found(IUCNStatus)
    static func search(_ scientific: String) -> URL? {
        var parts = URLComponents(string: "https://www.iucnredlist.org/search"); parts?.queryItems = [URLQueryItem(name: "query", value: scientific)]
        return parts?.url
    }
}

extension IUCNStatus {
    static let names = ["EX": "绝灭", "EW": "野外绝灭", "CR": "极危", "EN": "濒危", "VU": "易危", "NT": "近危", "LC": "无危", "DD": "数据缺乏", "NE": "未收录"]
    var name: String { Self.names[category] ?? category }
    /// "无危": the population trend and the year of assessment are not shown (AviList gives neither).
    var summary: String { name }
    /// The Red List's own colours, so the categories read as they do everywhere else.
    static func colors(_ category: String) -> (fill: Color, text: Color) {
        func rgb(_ hex: Int) -> Color { Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
        let dark = rgb(0x0E2A0B)
        switch category {
        case "EX": return (rgb(0x000000), .white)
        case "EW": return (rgb(0x542344), .white)
        case "CR": return (rgb(0xD81E05), .white)
        case "EN": return (rgb(0xFC7F3F), rgb(0x2A1206))
        case "VU": return (rgb(0xF9E814), rgb(0x2A2600))
        case "NT": return (rgb(0xCCE226), rgb(0x232A06))
        case "LC": return (rgb(0x60C659), dark)
        default: return (rgb(0xD1D1C6), rgb(0x2A2A26))
        }
    }
}

/// The category's code in its colour and its Chinese name: "LC 无危".
struct IUCNBadge: View {
    let status: IUCNStatus
    var body: some View {
        let colors = IUCNStatus.colors(status.category)
        HStack(spacing: 8) {
            Text(status.category).font(AtlasStyle.Scale.supporting.weight(.bold)).foregroundStyle(colors.text)
                .padding(.horizontal, 7).frame(minWidth: 30, minHeight: 22).background(colors.fill, in: .capsule)
            Text(status.name).font(AtlasStyle.Scale.body)
        }
        .accessibilityElement(children: .combine).accessibilityLabel("IUCN " + status.summary)
    }
}

/// The category's code alone in its colour, for the atlas ordered by conservation status; a hollow dash for a species
/// with no category kept (not yet asked about, or not assessed).
struct IUCNCodeChip: View {
    let category: String?
    var body: some View {
        let graded = category.flatMap(IUCNStatus.severity) != nil || category == "DD"
        let colors = IUCNStatus.colors(category ?? "")
        Text(graded ? category ?? "" : "–").font(AtlasStyle.Scale.badge).monospaced()
            .foregroundStyle(graded ? colors.text : AtlasStyle.Palette.faint)
            .padding(.horizontal, 5).frame(minWidth: 24, minHeight: 16)
            .background { if graded { Capsule().fill(colors.fill) } }
            .overlay { if !graded { Capsule().strokeBorder(AtlasStyle.Palette.ink.opacity(0.22), lineWidth: 1) } }
            .fixedSize()
            .accessibilityLabel(graded ? "IUCN " + (IUCNStatus.names[category ?? ""] ?? "") : "IUCN 等级未取得")
    }
}

/// EX to LC as circles, named as the Red List draws its scale: 绝灭, a brace over the three 受威胁 categories and 无危
/// above, 野外绝灭 and 近危 below, each pointed at by a short tick. Only the species' own category is coloured; DD and
/// NE are not on the scale, so none is.
struct IUCNScale: View {
    let category: String
    static let codes = ["EX", "EW", "CR", "EN", "VU", "NT", "LC"]
    private static let size: CGFloat = 26, gap: CGFloat = 6
    private static let circlesTop: CGFloat = 30, height: CGFloat = 86
    private static var width: CGFloat { size * 7 + gap * 6 }
    private static func centre(_ index: Int) -> CGFloat { CGFloat(index) * (size + gap) + size / 2 }

    var body: some View {
        let line = AtlasStyle.Palette.ink.opacity(0.3)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                var path = Path()
                // Ticks above 绝灭 and 无危, below 野外绝灭 and 近危.
                for index in [0, 6] { path.move(to: CGPoint(x: Self.centre(index), y: 18)); path.addLine(to: CGPoint(x: Self.centre(index), y: 25)) }
                let below = Self.circlesTop + Self.size
                for index in [1, 5] { path.move(to: CGPoint(x: Self.centre(index), y: below + 4)); path.addLine(to: CGPoint(x: Self.centre(index), y: below + 11)) }
                // The brace over CR, EN and VU.
                let left = Self.centre(2) - Self.size / 2 + 2, right = Self.centre(4) + Self.size / 2 - 2, middle = (left + right) / 2
                path.move(to: CGPoint(x: left, y: 27))
                path.addQuadCurve(to: CGPoint(x: left + 5, y: 22), control: CGPoint(x: left, y: 22))
                path.addLine(to: CGPoint(x: middle - 4, y: 22))
                path.addQuadCurve(to: CGPoint(x: middle, y: 18), control: CGPoint(x: middle, y: 22))
                path.addQuadCurve(to: CGPoint(x: middle + 4, y: 22), control: CGPoint(x: middle, y: 22))
                path.addLine(to: CGPoint(x: right - 5, y: 22))
                path.addQuadCurve(to: CGPoint(x: right, y: 27), control: CGPoint(x: right, y: 22))
                context.stroke(path, with: .color(line), lineWidth: 1)
            }
            label("绝灭", x: Self.centre(0), y: 7)
            label("受威胁", x: Self.centre(3), y: 7)
            label("无危", x: Self.centre(6), y: 7)
            label("野外绝灭", x: Self.centre(1), y: Self.height - 7)
            label("近危", x: Self.centre(5), y: Self.height - 7)
            HStack(spacing: Self.gap) {
                ForEach(Self.codes, id: \.self) { code in
                    let on = code == category, colors = IUCNStatus.colors(code)
                    Text(code).font(AtlasStyle.Scale.badge).foregroundStyle(on ? colors.text : AtlasStyle.Palette.soft)
                        .frame(width: Self.size, height: Self.size)
                        .background { Circle().fill(on ? colors.fill : .clear) }
                        .overlay { Circle().strokeBorder(on ? colors.fill : AtlasStyle.Palette.ink.opacity(0.25), lineWidth: 1.2) }
                }
            }
            .offset(y: Self.circlesTop)
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore).accessibilityLabel("IUCN 等级 " + (IUCNStatus.names[category] ?? category))
    }
    private func label(_ text: String, x: CGFloat, y: CGFloat) -> some View {
        Text(text).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).fixedSize().position(x: x, y: y)
    }
}
