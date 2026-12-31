import LinnetCore
import SwiftUI

/// What 添加 shows besides the page it opens on: a batch on its way in (`photos`, `csv`), everything that came in and one time
/// of it, or something left to look at. Each takes the whole page.
enum OrganizeSection: Hashable {
    /// Works waiting for a species, names of the checklists that match none, imports that broke off, records unlike their checklist.
    case unidentified, mappings, importIssues, sourceConflicts
    /// Photos that went to no outing.
    case unplacedPhotos
    /// Works whose file is not in the works folder any more.
    case missingWorks
    /// What only the person can settle, one thing after another (`AddAsking`).
    case questions
    /// Everything that came in, by month.
    case records
    /// One checklist import, one import of works of the earlier kind (copied into the library).
    case csvBatch(UUID), jpegBatch(UUID)
    /// The works a look through a works folder added on one day (`WorksArrival.id`).
    case worksArrival(String)
    /// A copy into the photo folders (`PhotoCopyRecord.id`).
    case photoCopy(UUID)
    /// The checklist file being checked or imported, and what it brought.
    case csv
    /// The photos being added: which kind they are, their check, the copy and what it did.
    case photos(PhotoCopyStatus.Kind)

    /// Opened from another page and led back to it, which a batch on its way in is not: it is finished or cancelled.
    var isPage: Bool { switch self { case .csv, .photos: false; default: true } }
    /// What the way back to it says.
    var backTitle: String {
        switch self {
        case .unidentified: L("待鉴定成片")
        case .mappings: L("名称待对照")
        case .importIssues: L("未完成的导入")
        case .sourceConflicts: L("与清单不一致")
        case .unplacedPhotos: L("未归入的照片")
        case .missingWorks: L("缺失的成片")
        case .questions: L("逐件确认")
        case .records: L("全部记录")
        case .csvBatch, .csv: L("eBird 清单")
        case .jpegBatch, .worksArrival: L("成片")
        // Not "照片", which is a page of its own.
        case .photoCopy: L("添加记录")
        case .photos: L("照片")
        }
    }
    var inboxCategory: InboxCategory? {
        switch self {
        case .unidentified: .unidentifiedPhotos
        case .mappings: .pendingMappings
        case .importIssues: .importIssues
        case .sourceConflicts: .sourceConflicts
        default: nil
        }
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
    /// The name of its page.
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
    /// The least width of the works to identify, beside the side they are named in.
    static let page: CGFloat = 360
}

/// What is left of an unfinished import or a disagreement with the source: a title row, then a card with a line for each,
/// opening where it can be dealt with.
struct OrganizeEntryList: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    @Environment(\.atlasPageInset) private var pageInset
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.inboxEntries.isEmpty {
                head.padding(.horizontal, pageInset).padding(.top, ImportPageMetrics.top)
                if model.isBrowsingInbox { ProgressView(L("正在读取…")).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { BrowseEmptyState(title: L("此项已处理完毕"), symbol: "checkmark.circle", message: "") { } }
            } else {
                ImportPage { head } content: {
                    AddRows(items: model.inboxEntries) { row($0) }.padding(.top, AddMetrics.leadInPage)
                    if model.inboxEntries.count < model.inboxTotal {
                        Button(L("载入更多")) { Task { await model.reloadInbox(loadMore: true) } }
                            .buttonStyle(.addPill()).disabled(model.isBrowsingInbox).padding(.top, AtlasStyle.Spacing.medium)
                    }
                }
            }
        }
        .task(id: preference) { if model.organizeSection == .sourceConflicts { await model.prepareSpeciesNames(preference) } }
    }
    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            ImportTitleRow(title: model.inboxCategory.organizeTitle, subtitle: L("\(model.inboxTotal) 项")) { EmptyView() }
            if let error = model.inboxError {
                Text(error).foregroundStyle(AtlasStyle.Palette.red).font(AtlasStyle.Scale.supporting).padding(.top, AtlasStyle.Spacing.small)
            }
        }
    }
    /// What it is, when and where, and why. As high as that is: there is no picture, and a reason may take three lines.
    private func row(_ entry: InboxEntry) -> some View {
        let line = entry.source, bird = line.map { model.speciesName(scientific: $0.scientificName, fileName: $0.commonName, preference: preference) } ?? ""
        return Button { Task { await model.openInboxEntry(entry) } } label: {
            HStack(spacing: AtlasStyle.Spacing.small) {
                VStack(alignment: .leading, spacing: 2) {
                    AtlasTypesetting.text(bird.isEmpty ? entry.title : bird).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink).lineLimit(2)
                    Group {
                        if let line { Self.place(line).lineLimit(1) }
                        Text(Self.why(entry)).lineLimit(3)
                    }
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                }
                .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
            }
            .padding(.horizontal, AddMetrics.inset).padding(.vertical, 12).contentShape(.rect)
        }
        .buttonStyle(.addRow).disabled(model.isBusy)
    }
    /// "2026年12月11日 · 台東区--上野恩賜公園": when and where, by which the lines of several checklists are told apart.
    private static func place(_ line: CSVSourceLine) -> Text {
        Text.run([Text(CSVReviewGroup.dayTitle(line.observedOn ?? ""))] + (line.location.map { [AtlasTypesetting.text(locationNameParts($0).primary)] } ?? []), separator: " · ")
    }
    /// The state and the reason; the reason alone where it says as much.
    static func why(_ entry: InboxEntry) -> String {
        let told = ImportStatus.told(entry.detail)
        guard entry.source != nil, let split = told.range(of: " · ") else { return told }
        return String(told[split.upperBound...])
    }
}

/// One import on the timeline, either kind: when it came in (the local day), what it was and what it brought.
struct OrganizeImportEntry: Identifiable, Equatable {
    enum Kind: Equatable { case csv, photos, arrival, copy }
    let id: UUID
    let kind: Kind
    /// The local day it came in, yyyy-MM-dd.
    let day: String
    /// The local time it came in, HH:mm: several imports on one day are told apart by it.
    var time = ""
    var unfinished = false
    /// How a checklist import ended: one given up, or broken off, brought nothing.
    enum Outcome: Equatable {
        case done, cancelled, failed
        init(_ status: String) { self = status == "completed" ? .done : status == "cancelled" ? .cancelled : .failed }
    }
    var outcome = Outcome.done
    /// It took records out.
    var withdrew = false
    /// For new works from a works folder: the arrival they belong to.
    var arrivalKey: String?
    /// The exact moment, as stored, and how many photos it brought.
    var stamp = ""
    var count = 0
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

/// Everything that came in, checklists and photos of every kind, for the member shown.
@MainActor struct OrganizeTimeline {
    let entries: [OrganizeImportEntry]
    /// The exact moment of each, so two on one day keep their order.
    var order: [UUID: String] { Dictionary(entries.map { ($0.id, $0.stamp) }) { a, _ in a } }

    init(model: AppModel, works: WorksFolderStatus, copies: PhotoCopyStatus) {
        let people = Set(model.worksFolderPeople.map(\.id))
        func entry(_ id: UUID, _ kind: OrganizeImportEntry.Kind, _ stamp: String, day: String? = nil, count: Int = 0, unfinished: Bool = false, arrival: String? = nil) -> OrganizeImportEntry {
            OrganizeImportEntry(id: id, kind: kind, day: day ?? OrganizeImportEntry.localDay(stamp), time: OrganizeImportEntry.localTime(stamp), unfinished: unfinished, arrivalKey: arrival, stamp: stamp, count: count)
        }
        entries = model.csvBatches.map { var csv = entry($0.id, .csv, $0.createdAt); csv.outcome = .init($0.status); csv.withdrew = $0.withdrew; return csv }
            + model.importBatches.map { entry($0.id, .photos, $0.createdAt, count: $0.readyCount, unfinished: $0.needsRecovery) }
            + copies.arrivals(works.arrivals).map { entry($0.works[0].id, .arrival, $0.latest, day: $0.day, count: $0.works.count, arrival: $0.id) }
            + copies.records.filter { people.contains($0.personID) }.map { entry($0.id, .copy, Self.stamp.string(from: $0.date), count: $0.originalPhotos + $0.works.count) }
    }
    private static let stamp = ISO8601DateFormatter()
    func newest(_ count: Int) -> [OrganizeImportEntry] { Array(entries.sorted { $0.stamp > $1.stamp }.prefix(count)) }
}
