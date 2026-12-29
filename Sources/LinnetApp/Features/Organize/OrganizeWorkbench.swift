import LinnetCore
import SwiftUI

/// What 整理's right side shows. The left column lists them as the outings page lists outings: what is left to do,
/// then the two kinds of import with their latest batches.
enum OrganizeSection: Hashable {
    case unidentified, mappings, importIssues, sourceConflicts
    /// Photos that went to no outing (listed only while there are some).
    case unplacedPhotos
    /// What could still be entered on eBird (listed only while there is something).
    case eBirdGaps
    /// Works whose file is not in the works folder any more (listed only while there are some).
    case missingWorks
    /// The library's copies of works now read from a works folder (listed only while there are some).
    case leftoverCopies
    /// A checklist import itself: the check of the file being imported, or the way to start one.
    case csv
    case csvBatch(UUID), jpegBatch(UUID)
    /// The works a look through a works folder added on one day (`WorksArrival.id`).
    case worksArrival(String)
    /// Adding photos: the way to start (originals or works), their check, the copy and what it did.
    case photos(PhotoCopyStatus.Kind)
    /// A copy into the photo folders looked back at (`PhotoCopyRecord.id`).
    case photoCopy(UUID)

    var inboxCategory: InboxCategory? {
        switch self {
        case .unidentified: .unidentifiedPhotos
        case .mappings: .pendingMappings
        case .importIssues: .importIssues
        case .sourceConflicts: .sourceConflicts
        default: nil
        }
    }

    /// The most pressing item, shown when none is picked. With nothing left, the works: then the latest imported
    /// works with their species, for a last look.
    static func first(counts: [InboxCategory: Int], unplacedPhotos: Int = 0, missingWorks: Int = 0, leftoverCopies: Int = 0) -> Self {
        // In the column's own order: the works, photos of no outing, works not found, old copies, then the names and the checklists.
        if (counts[.unidentifiedPhotos] ?? 0) > 0 { return .unidentified }
        if unplacedPhotos > 0 { return .unplacedPhotos }
        if missingWorks > 0 { return .missingWorks }
        if leftoverCopies > 0 { return .leftoverCopies }
        let rest: [(InboxCategory, Self)] = [(.pendingMappings, .mappings), (.importIssues, .importIssues), (.sourceConflicts, .sourceConflicts)]
        return rest.first { (counts[$0.0] ?? 0) > 0 }?.1 ?? .unidentified
    }

    /// What a drop on the page does: one CSV is a checklist file to import; pictures (`WorkFormats`) or folders are offered to be copied into
    /// the works folder; anything else is refused.
    enum Drop: Equatable { case csv(URL), photos([URL]) }
    static func drop(_ urls: [URL]) -> Drop? {
        if urls.count == 1, ["csv", "zip"].contains(urls[0].pathExtension.lowercased()) { return .csv(urls[0]) }
        let photos = urls.filter { url in
            let kind = url.pathExtension.lowercased()
            return WorkFormats.extensions.contains(kind) || OriginalScanner.rawExtensions.contains(kind) || OriginalScanner.cameraExtensions.contains(kind)
                || OriginalsCopier.sidecarExtensions.contains(kind) || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        return photos.isEmpty || photos.count != urls.count ? nil : .photos(photos)
    }
}

extension InboxCategory {
    /// The name of an item in 整理's left column.
    var organizeTitle: String {
        switch self {
        case .unidentifiedPhotos: L("待鉴定成片")
        case .pendingMappings: L("名称待对照")
        case .importIssues: L("未完成的导入")
        case .sourceConflicts: L("与清单不一致")
        default: title
        }
    }
}

extension ImportStatus {
    /// The day of an import, as the app writes dates: 2026年12月4日.
    static func day(_ timestamp: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp) else { return String(timestamp.prefix(10)) }
        return OutingText.full(date)
    }
}

enum OrganizeMetrics {
    /// The least widths of the page's two columns; in the smallest window they stand beside the narrowest inspector.
    static let list: CGFloat = 260, detail: CGFloat = 340
    static var page: CGFloat { list + detail }
    static let rowHeight: CGFloat = 34
}

/// 整理: one page, as 出行 is. The left column says what is left and what came in; the right side does it — identify the
/// works, match the names, check a file and import it, or look back at an import. A file dropped anywhere on the page
/// opens its check.
struct InboxView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic
    /// Read for the item shown when none is picked (`shownOrganizeSection`): not found, old copies. Watched here as the
    /// left column watches it, or after switching members the column moved on and the right side stayed on the last one.
    @ObservedObject private var works = WorksFolderStatus.shared
    @ObservedObject private var unplaced = UnplacedStatus.shared
    @State private var targeted = false

    var body: some View {
        HSplitView {
            OrganizeSidebar(csvBatches: model.csvBatches, photoBatches: model.importBatches)
                // As wide as the outings' list, so the line between the columns stays put when switching.
                .atlasPane(minWidth: OrganizeMetrics.list, idealWidth: 300, maxWidth: 360).atlasKeepsItsWidth(360, leaving: OrganizeMetrics.detail)
            OrganizeDetail(section: model.shownOrganizeSection)
                .atlasPane(minWidth: OrganizeMetrics.detail)
        }
        // The list of imports and the open item come back where they were, for the same item.
        .atlasRemembersScroll(page: "organize", context: "\(model.shownOrganizeSection)")
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: AtlasStyle.Radius.card, style: .continuous)
                    .strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2)
                    .background(AtlasStyle.Palette.blue.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.card))
                    .padding(6).allowsHitTesting(false)
                    .overlay {
                        Text(dropHint).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 32).background(AtlasStyle.Palette.blue, in: .capsule)
                    }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.isBusy else { return false }
            guard let drop = OrganizeSection.drop(urls) else {
                // Refused: say why, rather than letting the files slide back with no word.
                let csv = urls.contains { ["csv", "zip"].contains($0.pathExtension.lowercased()) }
                PhotoCopyStatus.shared.show(csv && urls.count > 1 ? L("请将 eBird 清单和照片分开拖入，每次导入一份清单文件。") : L("仅支持 eBird 导出的 CSV、照片和照片文件夹。"))
                return false
            }
            switch drop {
            case .csv(let url): Task { await model.prepareObservationCSV(url) }
            case .photos(let urls):
                // On 原片's or 成片's own page a drop is that; anywhere else the app sorts it.
                let kind: PhotoCopyStatus.Kind = { if case .photos(let kind) = model.shownOrganizeSection, kind != .dropped { return kind }; return .dropped }()
                Task { await model.offerPhotoCopy(urls, kind: kind) }
            }
            return true
        } isTargeted: { targeted = $0 && !model.isBusy }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.inbox")
        .task(id: "\(model.shownOrganizeSection)|\(model.selectedPersonID?.uuidString ?? "")|\(namePreference.rawValue)") { await model.reloadInbox() }
        .task(id: model.selectedPersonID) { await model.reloadWorksFolderInfo() }
        .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)|\(model.originalsRevision)") { await model.outingsModel.readUnplaced(model) }
    }
}

extension InboxView {
    /// What a drop does here, said while the files are held over the page.
    var dropHint: String {
        switch model.shownOrganizeSection {
        case .photos(.originals): L("松开以添加原片")
        case .photos(.works): L("松开以添加成片")
        default: L("松开以添加清单或照片")
        }
    }
}

/// The right side: the item picked on the left.
private struct OrganizeDetail: View {
    @EnvironmentObject private var model: AppModel
    let section: OrganizeSection
    var body: some View {
        switch section {
        case .unidentified:
            // Named in the inspector beside the works, so the works keep the page's whole height.
            PhotoLibraryView(isInbox: true)
        case .mappings: TaxonMappingView()
        case .importIssues, .sourceConflicts: OrganizeEntryList()
        case .csv, .csvBatch: ObservationImportView()
        case .jpegBatch: JPEGImportView()
        case .unplacedPhotos: UnplacedPhotosView()
        case .eBirdGaps: EBirdGapsView()
        case .missingWorks: MissingWorksView()
        case .leftoverCopies: LeftoverCopiesView()
        case .worksArrival(let key): WorksArrivalView(key: key)
        case .photos(let kind): PhotoCopyPage(kind: kind).environmentObject(model.outingsModel)
        case .photoCopy(let id): PhotoCopyRecordPage(id: id).environmentObject(model.outingsModel)
        }
    }
}

/// The imports, or records from them, still to look at; each opens where it can be dealt with.
/// What is left of an unfinished import or a disagreement with the source: written as the other lists of 整理 are — the
/// title row every page of 整理 starts with, then rows of a title and a line under it, hairlines between, each opening what it is about.
private struct OrganizeEntryList: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasPageInset) private var pageInset
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ImportTitleRow(title: model.inboxCategory.organizeTitle, subtitle: L("\(model.inboxTotal) 项")) { EmptyView() }
                .padding(.horizontal, pageInset).padding(.top, 20)
            if let error = model.inboxError {
                Text(error).foregroundStyle(AtlasStyle.Palette.red).font(AtlasStyle.Scale.supporting).padding(.horizontal, pageInset).padding(.top, AtlasStyle.Spacing.small)
            }
            if model.isBrowsingInbox && model.inboxEntries.isEmpty {
                ProgressView(L("正在读取…")).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.inboxEntries.isEmpty {
                BrowseEmptyState(title: L("此项已处理完毕"), symbol: "checkmark.circle", message: "") { }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.inboxEntries) { entry in
                            Button { Task { await model.openInboxEntry(entry) } } label: {
                                HStack(alignment: .center, spacing: AtlasStyle.Spacing.small) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.title).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.ink).lineLimit(2)
                                        Text(entry.detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(3)
                                    }
                                    Spacer(minLength: 8)
                                    AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }
                            .buttonStyle(AtlasButtonStyle(kind: .row)).disabled(model.isBusy)
                            .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, 10) }
                        }
                        if model.inboxEntries.count < model.inboxTotal {
                            Button(L("载入更多")) { Task { await model.reloadInbox(loadMore: true) } }
                                .buttonStyle(AtlasButtonStyle(kind: .secondary)).disabled(model.isBrowsingInbox).padding(.vertical, AtlasStyle.Spacing.medium)
                        }
                    }
                    .padding(.horizontal, pageInset - 10).padding(.bottom, AtlasStyle.Spacing.medium)
                }
            }
        }
    }
}

// MARK: - The left column

/// One import on the timeline, either kind: when it came in (the local day), what it was and what it brought.
struct OrganizeImportEntry: Identifiable, Equatable {
    enum Kind: Equatable { case csv, photos, arrival, copy }
    let id: UUID
    let kind: Kind
    /// The local day it came in, yyyy-MM-dd.
    let day: String
    let detail: String
    /// The local time it came in, HH:mm: several imports on one day are told apart by it.
    var time = ""
    var unfinished = false
    /// For new works from a works folder: the arrival they belong to.
    var arrivalKey: String?
    /// For a copy into the photo folders: what it brought (原片, 照片).
    var copyTitle: String?
    /// The three import buttons' names: what came in, whichever way (where from is said in the detail).
    var title: String { switch kind { case .csv: L("eBird 清单"); case .photos, .arrival: L("成片"); case .copy: copyTitle ?? L("原片") } }
    var section: OrganizeSection {
        switch kind { case .csv: .csvBatch(id); case .photos: .jpegBatch(id); case .arrival: .worksArrival(arrivalKey ?? ""); case .copy: .photoCopy(id) }
    }

    /// The day of a stored timestamp in this Mac's time zone, as the outings list writes its days.
    static func localDay(_ timestamp: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp) else { return String(timestamp.prefix(10)) }
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    /// The time of a stored timestamp in this Mac's time zone, 14:14.
    static func localTime(_ timestamp: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp) else { return "" }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
    /// What a checklist import brought, in the import card's words: what is new first, every number with its unit.
    static func checklistDetail(inserted: Int, updated: Int, existing: Int) -> String {
        var parts: [String] = []
        if inserted > 0 { parts.append(L("新增 \(inserted) 条")) }
        if updated > 0 { parts.append(L("更新 \(updated) 条")) }
        if parts.isEmpty { parts.append(L("无新增")) }
        if existing > 0 { parts.append(L("已存在 \(existing) 条")) }
        return parts.joined(separator: " · ")
    }
    /// What a works import of the earlier kind brought (copied into the library), and that it came in that way.
    static func photoDetail(ready: Int, duplicates: Int, failed: Int) -> String {
        var parts = [ready > 0 ? L("新增 \(ready) 张") : L("无新增")]
        if duplicates > 0 { parts.append(L("已存在 \(duplicates) 张")) }
        if failed > 0 { parts.append(L("失败 \(failed) 张")) }
        parts.append(L("导入资料库"))
        return parts.joined(separator: " · ")
    }
    /// Both kinds on one timeline, newest first, in months (yyyy-MM), as the outings list groups its days.
    static func months(_ entries: [OrganizeImportEntry], order: [UUID: String]) -> [(month: String, entries: [OrganizeImportEntry])] {
        let sorted = entries.sorted { (order[$0.id] ?? $0.day) > (order[$1.id] ?? $1.day) }
        var months: [(month: String, entries: [OrganizeImportEntry])] = []
        for entry in sorted {
            let month = String(entry.day.prefix(7))
            if months.last?.month == month { months[months.count - 1].entries.append(entry) } else { months.append((month, [entry])) }
        }
        return months
    }
}

/// 待处理 (each thing to do with its count), a line across, and 导入: its two ways
/// in and every import so far on one timeline in months, written as the outings list writes its days.
private struct OrganizeSidebar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var works = WorksFolderStatus.shared
    @ObservedObject private var copies = PhotoCopyStatus.shared
    @ObservedObject private var gaps = EBirdGapsStatus.shared
    @ObservedObject private var unplaced = UnplacedStatus.shared
    let csvBatches: [ObservationImportBatch]
    let photoBatches: [PhotoImportBatch]

    private var entries: [OrganizeImportEntry] {
        csvBatches.map { OrganizeImportEntry(id: $0.id, kind: .csv, day: OrganizeImportEntry.localDay($0.createdAt),
                                             detail: OrganizeImportEntry.checklistDetail(inserted: $0.inserted, updated: $0.updated, existing: $0.duplicates),
                                             time: OrganizeImportEntry.localTime($0.createdAt)) }
        + photoBatches.map { OrganizeImportEntry(id: $0.id, kind: .photos, day: OrganizeImportEntry.localDay($0.createdAt),
                                                 detail: OrganizeImportEntry.photoDetail(ready: $0.readyCount, duplicates: $0.duplicateCount, failed: $0.failedCount),
                                                 time: OrganizeImportEntry.localTime($0.createdAt), unfinished: $0.needsRecovery) }
        + arrivals.map { OrganizeImportEntry(id: $0.photoIDs[0], kind: .arrival, day: $0.day, detail: arrivalDetail($0),
                                             time: OrganizeImportEntry.localTime($0.latest), arrivalKey: $0.id) }
        + copyRecords.map { OrganizeImportEntry(id: $0.id, kind: .copy, day: Self.day($0.date), detail: $0.detail, time: Self.time($0.date), copyTitle: $0.title) }
    }
    private var copyRecords: [PhotoCopyRecord] { copies.records.filter { model.worksFolderPeople.map(\.id).contains($0.personID) } }
    private static func day(_ date: Date) -> String { let p = Calendar.current.dateComponents([.year, .month, .day], from: date); return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0) }
    private static func time(_ date: Date) -> String { let p = Calendar.current.dateComponents([.hour, .minute], from: date); return String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0) }
    private static let stamp: ISO8601DateFormatter = ISO8601DateFormatter()
    private var arrivals: [WorksArrival] { works.arrivals.filter { !$0.photoIDs.isEmpty } }
    /// "新增 3 张 · 成片文件夹", with whose folder when several people are shown.
    private func arrivalDetail(_ arrival: WorksArrival) -> String {
        let name = model.worksFolderPeople.count > 1 ? (model.worksFolderPeople.first { $0.id == arrival.personID }?.displayName) ?? "" : ""
        return name.isEmpty ? L("新增 \(arrival.photoIDs.count) 张 · 成片文件夹") : L("新增 \(arrival.photoIDs.count) 张 · \(name) 的成片文件夹")
    }
    /// The exact moment of each import, so two on one day keep their order.
    private var order: [UUID: String] {
        Dictionary(csvBatches.map { ($0.id, $0.createdAt) } + photoBatches.map { ($0.id, $0.createdAt) } + arrivals.map { ($0.photoIDs[0], $0.latest) }
                   + copyRecords.map { ($0.id, Self.stamp.string(from: $0.date)) }) { a, _ in a }
    }
    private var missingCount: Int { works.summaries.values.reduce(0) { $0 + $1.missing } }
    /// Works a look held back from marking, waiting for the person (see `WorksFolderStatus.held`).
    private var heldCount: Int { works.held.count }
    /// Photos being checked or copied: the row above the timeline, as a CSV being checked has.
    private var copyingKind: PhotoCopyStatus.Kind? {
        if let pending = copies.pending { return pending.kind }
        return nil
    }
    private var checkingCSV: Bool { model.csvFile != nil || model.isPreparingCSV || model.isImportingCSV }

    /// Takes ↑ ↓ once a row is clicked (`atlasListKeys`).
    @FocusState private var keysFocused: Bool
    @State private var places = AtlasListPlaces()
    /// The rows from top to bottom, as ↑ ↓ walk them: the things to do, a file being checked, then the imports.
    private func rowOrder(_ counts: [InboxCategory: Int]) -> [OrganizeSection] {
        var rows: [OrganizeSection] = [.unidentified]
        if showsUnplaced(model.shownOrganizeSection) { rows.append(.unplacedPhotos) }
        if missingCount > 0 || heldCount > 0 { rows.append(.missingWorks) }
        if !works.leftovers.isEmpty { rows.append(.leftoverCopies) }
        rows.append(.mappings)
        if (counts[.importIssues] ?? 0) > 0 { rows.append(.importIssues) }
        if (counts[.sourceConflicts] ?? 0) > 0 { rows.append(.sourceConflicts) }
        if showsGaps(model.shownOrganizeSection) { rows.append(.eBirdGaps) }
        if checkingCSV { rows.append(.csv) }
        if let kind = copyingKind { rows.append(.photos(kind)) }
        return rows + OrganizeImportEntry.months(entries, order: order).flatMap { $0.entries.map(\.section) }
    }
    private func choose(_ section: OrganizeSection) { model.openOrganize(section); keysFocused = true }

    var body: some View {
        let counts = model.organizeCounts, shown = model.shownOrganizeSection
        // No numbers on top: 待处理 already says what is left, each with its own count.
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    // 导入 on top: the three ways in, side by side (each says what comes in); a drop on the page does the same.
                    section(L("导入"))
                    // In a narrow column the longer words of English and Japanese are a size smaller rather than cut off.
                    ViewThatFits(in: .horizontal) { ways(shown, AtlasStyle.Scale.body, 8); ways(shown, AtlasStyle.Scale.supporting, 4) }
                    .padding(.horizontal, 10)
                    // What is being checked or copied sits with the buttons that started it, above 待处理.
                    VStack(spacing: 0) {
                        if checkingCSV { checkingRow(.csv, title: L("eBird 清单"), detail: model.csvFile?.filename ?? L("正在读取文件"), shown: shown) }
                        if let kind = copyingKind, let pending = copies.pending {
                            checkingRow(.photos(kind), title: kind == .originals ? L("原片") : kind == .works ? L("成片") : L("照片"),
                                        detail: copies.run.map { $0.finished ? $0.summary : $0.moving ? L("正在移动") : L("正在复制") } ?? pending.amount, shown: shown,
                                        status: copies.run.map { !$0.finished ? ($0.moving ? L("移动中") : L("复制中")) : $0.failures.isEmpty ? L("已完成") : $0.moving ? L("未全部移动") : L("未全部复制") } ?? L("核对中"),
                                        tone: copies.run?.failures.isEmpty == false ? .attention : .done)
                        }
                    }
                    .padding(.top, checkingCSV || copyingKind != nil ? 8 : 0)
                    divider
                    section(L("待处理"))
                    // The works first (to name, not found, old copies), then the names and the checklists.
                    taskRow(.unidentified, .unidentifiedPhotos, icon: "photo", counts, shown)
                    if showsUnplaced(shown) { unplacedRow(shown) }
                    if missingCount > 0 || heldCount > 0 { missingRow(shown) }
                    if !works.leftovers.isEmpty { leftoverRow(shown) }
                    taskRow(.mappings, .pendingMappings, icon: "link", counts, shown)
                    if (counts[.importIssues] ?? 0) > 0 { taskRow(.importIssues, .importIssues, icon: "doc.badge.exclamationmark", counts, shown) }
                    if (counts[.sourceConflicts] ?? 0) > 0 { taskRow(.sourceConflicts, .sourceConflicts, icon: "doc.badge.arrow.triangle", counts, shown) }
                    if showsGaps(shown) { gapsRow(shown) }
                    divider
                    // 记录: what came in, a file being checked first, then every import on one timeline.
                    section(L("记录")).padding(.bottom, AtlasStyle.Spacing.xs)
                    let months = OrganizeImportEntry.months(entries, order: order)
                    if months.isEmpty && !checkingCSV {
                        Text(L("尚无记录。"))
                            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                            .padding(.horizontal, 10).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(months, id: \.month) { month in
                        Section {
                            ForEach(Array(month.entries.enumerated()), id: \.element.id) { index, entry in
                                let next = index + 1 < month.entries.count ? month.entries[index + 1] : nil
                                let firstOfDay = index == 0 || month.entries[index - 1].day != entry.day
                                importRow(entry, showsDay: firstOfDay, shown: shown).overlay(alignment: .bottom) {
                                    if let next, shown != entry.section, shown != next.section {
                                        Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.leading, 54).padding(.trailing, 10).offset(y: 0.5)
                                    }
                                }
                            }
                        } header: { monthHeader(month.month, count: month.entries.count) }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 12)
            }
            .atlasListPlaces(places, space: "organize.sidebar")
            // ↑ ↓ open the row above or below and keep it in view.
            .atlasListKeys(focused: $keysFocused) { offset in
                guard let next = AtlasListKeys.step(rowOrder(counts), from: shown, by: offset) else { return false }
                if next != shown { model.openOrganize(next) }
                places.reveal(next, with: proxy)
                return true
            }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("organize.sidebar")
    }

    /// A block's title: 13 semibold, as the side panels title their blocks.
    private func section(_ title: String) -> some View {
        Text(title).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink)
            .padding(.leading, 10).padding(.top, 14).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
    }

    /// A thing to do and how many are left: an amber count while something is, a blue ticked circle when done.
    private func taskRow(_ section: OrganizeSection, _ category: InboxCategory, icon: String, _ counts: [InboxCategory: Int], _ shown: OrganizeSection) -> some View {
        let count = counts[category] ?? 0
        // Nothing has come in yet: neither something to do nor something done.
        let untouched = count == 0 && (category == .unidentifiedPhotos ? model.snapshot?.inventory.photoRecords == 0 : category == .pendingMappings && model.snapshot?.inventory.observations == 0)
        return row(section, shown: shown, identifier: "organize.item." + category.rawValue) {
            AtlasIcon(symbol: icon, size: 15).foregroundStyle(shown == section ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).frame(width: 18)
            // Done keeps its full colour: the blue tick says it, the row stays as readable as the others.
            Text(category.organizeTitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink)
            Spacer(minLength: 4)
            if count > 0 { AtlasStatusChip(count.grouped, tone: .attention).monospacedDigit() }
            // Done is blue, as everywhere: a complete checklist, a finished step, a full progress bar.
            else if !untouched { AtlasIcon(symbol: "checkmark.circle", size: 15).foregroundStyle(AtlasStyle.Palette.blue).accessibilityHidden(true) }
        }
        .frame(height: OrganizeMetrics.rowHeight)
        .accessibilityLabel(category.organizeTitle + (count > 0 ? L("，\(count)") : untouched ? "" : L("，已处理完毕")))
    }

    /// The line between two blocks, across the whole panel.
    private var divider: some View {
        Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, -10).padding(.top, 12)
    }

    private func ways(_ shown: OrganizeSection, _ font: Font, _ inset: CGFloat) -> some View {
        HStack(spacing: 5) {
            importButton("eBird", font, inset, selected: shown == .csv, identifier: "organize.import.csv") { model.openOrganize(.csv) }
            importButton(L("原片"), font, inset, selected: shown == .photos(.originals), identifier: "organize.import.originals") { model.openOrganize(.photos(.originals)) }
            importButton(L("成片", as: "short"), font, inset, selected: shown == .photos(.works), identifier: "organize.import.jpeg") { model.openOrganize(.photos(.works)) }
        }
    }
    /// A way in: a blue-tinted button, a third of the column wide or as wide as its word needs, a little deeper while its first step is shown.
    private func importButton(_ title: String, _ font: Font, _ inset: CGFloat, selected: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                AtlasIcon(symbol: "plus", size: 12)
                Text(title).font(font.weight(.medium)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(AtlasStyle.Palette.blue).padding(.horizontal, inset)
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(AtlasStyle.Palette.blue.opacity(selected ? 0.22 : 0.10), in: .rect(cornerRadius: AtlasStyle.Radius.control))
            .atlasHover(enabled: !selected)
            .contentShape(.rect(cornerRadius: AtlasStyle.Radius.control))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title == "eBird" ? L("导入 eBird 清单") : identifier.hasSuffix("jpeg") ? L("添加成片") : L("添加原片")).accessibilityIdentifier(identifier)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// A file being looked at, above the timeline until it is imported or let go: the same size as an import's row (12
    /// above and below, 4 between its two lines), the icon where the day sits, the capsule level with the first line.
    private func checkingRow(_ section: OrganizeSection, title: String, detail: String, shown: OrganizeSection, status: String = L("核对中"), tone: AtlasStatusTone = .done) -> some View {
        Button { choose(section) } label: {
            HStack(alignment: .top, spacing: 12) {
                AtlasIcon(symbol: section == .csv ? "tablecells" : "photo", size: 15).foregroundStyle(AtlasStyle.Palette.blue)
                    .frame(width: 32).padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(title).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.ink)
                        Spacer(minLength: 4)
                        AtlasStatusChip(status, tone: tone)
                    }
                    Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 12).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(selected: shown == section, kind: .row))
        .accessibilityAddTraits(shown == section ? .isSelected : [])
        .accessibilityIdentifier(section == .csv ? "organize.checking.csv" : "organize.checking.photos")
        .id(section).atlasListPlace(section, in: places, space: "organize.sidebar")
        .padding(.bottom, 4)
    }

    /// Works not found in their folder: an amber count, as something to do, only while there are some.
    /// Photos of no outing: listed while there are some, and while its page is open, where the last ones were just dealt with.
    private func showsGaps(_ shown: OrganizeSection) -> Bool { gaps.found.count > 0 || shown == .eBirdGaps }
    /// Grey like the finished photos of no outing: entering them is up to the person, nothing here waits for it.
    private func gapsRow(_ shown: OrganizeSection) -> some View {
        let count = gaps.found.count
        return row(.eBirdGaps, shown: shown, identifier: "organize.item.eBirdGaps") {
            AtlasIcon(symbol: "pencil", size: 15).foregroundStyle(shown == .eBirdGaps ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).frame(width: 18)
            Text(L("待补记到 eBird")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink)
            Spacer(minLength: 4)
            if count > 0 { AtlasStatusChip(count.grouped, tone: .neutral).monospacedDigit() }
            else { AtlasIcon(symbol: "checkmark.circle", size: 15).foregroundStyle(AtlasStyle.Palette.blue).accessibilityHidden(true) }
        }
        .frame(height: OrganizeMetrics.rowHeight)
        .accessibilityLabel(L("待补记到 eBird") + (count > 0 ? L("，\(count)") : L("，已处理完毕")))
    }
    private func showsUnplaced(_ shown: OrganizeSection) -> Bool { unplaced.found.count > 0 || shown == .unplacedPhotos }
    private func unplacedRow(_ shown: OrganizeSection) -> some View {
        let count = unplaced.found.count
        return row(.unplacedPhotos, shown: shown, identifier: "organize.item.unplacedPhotos") {
            AtlasIcon(symbol: "camera", size: 15).foregroundStyle(shown == .unplacedPhotos ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).frame(width: 18)
            Text(L("未归入的照片")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink)
            Spacer(minLength: 4)
            if count > 0 { AtlasStatusChip(count.grouped, tone: unplaced.found.tone).monospacedDigit() }
            else { AtlasIcon(symbol: "checkmark.circle", size: 15).foregroundStyle(AtlasStyle.Palette.blue).accessibilityHidden(true) }
        }
        .frame(height: OrganizeMetrics.rowHeight)
        .accessibilityLabel(L("未归入的照片") + (count > 0 ? L("，\(count)") : L("，已处理完毕")))
    }

    private func missingRow(_ shown: OrganizeSection) -> some View {
        row(.missingWorks, shown: shown, identifier: "organize.item.missingWorks") {
            AtlasIcon(symbol: "photo.badge.exclamationmark", size: 15).foregroundStyle(shown == .missingWorks ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).frame(width: 18)
            Text(L("缺失的成片")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink)
            Spacer(minLength: 4)
            AtlasStatusChip(heldCount > 0 ? L("\(heldCount) 张待确认") : "\(missingCount)", tone: .attention).monospacedDigit()
        }
        .frame(height: OrganizeMetrics.rowHeight)
        .accessibilityLabel(heldCount > 0 ? L("缺失的成片，\(heldCount) 张待确认") : L("缺失的成片，\(missingCount)"))
    }

    /// The library's old copies: a grey count (nothing is wrong, it is only tidying up), only while there are some.
    private func leftoverRow(_ shown: OrganizeSection) -> some View {
        row(.leftoverCopies, shown: shown, identifier: "organize.item.leftoverCopies") {
            AtlasIcon(symbol: "photo.badge.minus", size: 15).foregroundStyle(shown == .leftoverCopies ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).frame(width: 18)
            Text(L("资料库中的旧副本")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink)
            Spacer(minLength: 4)
            AtlasStatusChip(works.leftovers.count.grouped, tone: .neutral).monospacedDigit()
        }
        .frame(height: OrganizeMetrics.rowHeight)
        .accessibilityLabel(L("资料库中的旧副本，\(works.leftovers.count)"))
    }

    /// A month, as the outings list heads its months: the month, how many, a line under; it stays up while its days scroll.
    private func monthHeader(_ month: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(OutingText.month(month)).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink)
            Spacer()
            Text(L("\(count) 次")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
        }
        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.12)).frame(height: 1).padding(.horizontal, 10) }
        .padding(.bottom, 4).background(AtlasStyle.Palette.content)
    }

    /// One import, as an outing row: the day and weekday on the left (only on a day's first import, so a busy day reads as
    /// one day), what it was and what it brought, and the time it came in on the right.
    private func importRow(_ entry: OrganizeImportEntry, showsDay: Bool, shown: OrganizeSection) -> some View {
        Button { choose(entry.section) } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    if showsDay {
                        Text(OutingText.dayNumber(entry.day)).font(AtlasStyle.Scale.date)
                        Text(OutingText.weekday(entry.day)).font(.system(size: 10.5)).foregroundStyle(AtlasStyle.Palette.soft)
                    }
                }
                .frame(width: 32).foregroundStyle(AtlasStyle.Palette.ink)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.title).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.ink)
                        if entry.unfinished { AtlasStatusChip(L("未完成"), tone: .attention) }
                        Spacer(minLength: 4)
                        Text(entry.time).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.faint)
                    }
                    Text(entry.detail).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                }
                // The text sits level with the day's number, not at the top of its taller column.
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 12).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(selected: shown == entry.section, kind: .row))
        .accessibilityLabel([OutingText.full(entry.day), entry.time, entry.title, entry.detail].filter { !$0.isEmpty }.joined(separator: L("，")))
        .accessibilityAddTraits(shown == entry.section ? .isSelected : [])
        .accessibilityIdentifier("organize.batch." + entry.id.uuidString)
        .id(entry.section).atlasListPlace(entry.section, in: places, space: "organize.sidebar")
    }

    private func row<Content: View>(_ section: OrganizeSection, shown: OrganizeSection, identifier: String, @ViewBuilder content: () -> Content) -> some View {
        Button { choose(section) } label: {
            HStack(spacing: AtlasStyle.Spacing.xs) { content() }
                .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(selected: shown == section, kind: .row))
        .accessibilityAddTraits(shown == section ? .isSelected : [])
        .accessibilityIdentifier(identifier)
        .id(section).atlasListPlace(section, in: places, space: "organize.sidebar")
    }
}
