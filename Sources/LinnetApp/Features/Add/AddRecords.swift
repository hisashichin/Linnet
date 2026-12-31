import AppKit
import LinnetCore
import SwiftUI

/// What one time of adding brought, in outings and photos.
struct AddRecordWords: Equatable {
    let title: String
    let detail: String
    /// It changed nothing: said, but quietly.
    var isQuiet = false

    /// `checklists`: what a checklist import brought; `outings` name the place of a photo's day.
    init(_ entry: OrganizeImportEntry, checklists: [ImportedChecklist], record: PhotoCopyRecord?, outings: [Outing]) {
        switch entry.kind {
        case .csv:
            guard entry.outcome == .done else { title = entry.outcome == .cancelled ? L("已取消") : L("导入失败"); detail = L("未导入任何记录"); isQuiet = entry.outcome == .cancelled; return }
            let new = checklists.filter(\.isNew), changed = checklists.count - new.count
            if new.isEmpty, changed == 0, entry.withdrew { title = L("有记录作废"); detail = L("文件中已没有这些记录"); return }
            if new.isEmpty, changed == 0 { title = L("没有变化", as: "title"); detail = L("文件中的出行均已导入"); isQuiet = true; return }
            title = new.isEmpty ? L("\(changed) 次出行有变更") : L("\(new.count) 次新出行"); detail = Self.places(new.isEmpty ? checklists : new)
        case .photos: title = L("\(entry.count) 张成片", as: "title"); detail = L("导入资料库")
        case .arrival: title = L("\(entry.count) 张成片", as: "title"); detail = L("成片文件夹中新增")
        case .copy:
            title = record?.originals.isEmpty == true ? L("\(entry.count) 张成片", as: "title") : L("\(entry.count) 张照片", as: "title")
            detail = record.map { Self.days($0.originals + $0.works, outings, undated: $0.undated ?? []) } ?? ""
        }
    }
    /// "西京都駅", up to three of them; for more, the days they span.
    static func places(_ checklists: [ImportedChecklist]) -> String {
        let names = checklists.map { shortPlaceName($0.place) }.filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if checklists.count <= 3, !names.isEmpty { return names.joined(separator: L("、")) }
        let days = checklists.map(\.date).sorted()
        guard let first = days.first, let last = days.last else { return "" }
        return first == last ? OutingText.full(first) : OutingText.full(first) + " – " + OutingText.full(last)
    }
    /// "2026年11月30日 · 潮風海岸": the day they were taken, from the folder each lies in, and where; "… 等 3 天" for more. Those
    /// that name no time lie in the folder of another day, and count for none, as when they were checked.
    static func days(_ paths: [String], _ outings: [Outing], undated: [String] = []) -> String {
        let undated = Set(undated), folders: [String] = paths.compactMap { path in undated.contains(path) ? nil : path.split(separator: "/").first.map(String.init) }
        let days: [String] = Set(folders.filter { $0.count == 10 }).sorted(by: >)
        guard let latest = days.first else { return undated.isEmpty ? "" : L("无拍摄时间") }
        if days.count > 1 { return L("\(OutingText.full(latest)) 等 \(days.count) 天") }
        let places: Set<String> = Set(outings.filter { $0.date == latest }.map { shortPlaceName($0.placeName) }).subtracting([""])
        guard places.count == 1, let place = places.first else { return OutingText.full(latest) }
        return OutingText.full(latest) + " · " + place
    }
}

/// Everything that came in, by month: the month in the page's first column, what came in over the other three.
struct AddRecords: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var works = WorksFolderStatus.shared
    @ObservedObject private var copies = PhotoCopyStatus.shared
    private var outings: [Outing] { model.outingsModel.loadedPerson == model.selectedPersonID ? model.outingsModel.outings : [] }

    var body: some View {
        let timeline = OrganizeTimeline(model: model, works: works, copies: copies), months = OrganizeImportEntry.months(timeline.entries, order: timeline.order)
        AddFrame {
            AddTitle(title: L("全部记录")).padding(.bottom, 24)
            if months.isEmpty { Text(L("尚无记录。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft) }
            LazyVStack(spacing: 0) {
                ForEach(months, id: \.month) { month in
                    AddRecordsMonth(month: month.month, entries: month.entries, outings: outings)
                    if month.month != months.last?.month { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.vertical, 24) }
                }
            }
        }
        .atlasRemembersScroll(page: "add", context: "records")
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.records.page")
    }
}

private struct AddRecordsMonth: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copies = PhotoCopyStatus.shared
    let month: String
    let entries: [OrganizeImportEntry]
    let outings: [Outing]
    private static let row: CGFloat = AddMetrics.line, name: CGFloat = 52

    var body: some View {
        let height = CGFloat(entries.count) * Self.row
        AddBeside(count: 1, inset: 0, top: true) {
            VStack(alignment: .leading, spacing: 1) {
                Text(OutingText.month(month)).font(AtlasStyle.Scale.cardTitle).accessibilityAddTraits(.isHeader)
                Text(L("\(entries.count) 次", as: "records")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            }
            // On the lines the words of the first row stand on, and in sight as long as the month is.
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16.5)
            .visualEffect { [room = max(0, height - Self.name)] content, proxy in
                content.offset(y: min(max(0, 12 - proxy.frame(in: .scrollView(axis: .vertical)).minY), room))
            }
            AddRows(items: entries, words: AddMetrics.words) { row($0) }
        }
    }
    private func row(_ entry: OrganizeImportEntry) -> some View {
        let words = AddRecordWords(entry, checklists: model.importedChecklists[entry.id] ?? [], record: copies.records.first { $0.id == entry.id }, outings: outings)
        return Button { model.openOrganize(entry.section) } label: {
            AddRow(detail: words.detail) {
                AddRecordPicture(entry: entry, pixels: 160).opacity(words.isQuiet ? 0.45 : 1)
            } title: {
                Text(words.title).font(AtlasStyle.Scale.body.weight(words.isQuiet ? .regular : .semibold)).foregroundStyle(words.isQuiet ? AtlasStyle.Palette.soft : AtlasStyle.Palette.ink)
                if entry.unfinished { AtlasStatusChip(L("未完成"), tone: .attention) }
            } trailing: {
                Text(L("\(OutingText.dayNumber(entry.day))日 \(OutingText.weekday(entry.day)) \(entry.time)")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize()
                AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
            }
        }
        .buttonStyle(.addRow).accessibilityElement(children: .combine).accessibilityIdentifier("add.record." + entry.id.uuidString)
    }
}

/// What stands for one time of adding: one of its photos, or a checklist.
struct AddRecordPicture: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copies = PhotoCopyStatus.shared
    let entry: OrganizeImportEntry
    let pixels: Int
    /// One of the photos copied into the library, as finished photos once were.
    @State private var kept: UUID?
    /// Of the photos copied, the one that is still where it was put: others may have been thrown out since.
    @State private var still: URL?
    @State private var looked = false
    var body: some View {
        switch entry.kind {
        case .csv: AddSheetMark()
        case .copy:
            let files = copies.records.first { $0.id == entry.id }.map(files) ?? []
            AddPictureView(picture: (still ?? (looked ? files.first : nil)).map(AddPicture.file), pixels: pixels).task(id: files.first) {
                still = await Task.detached { files.first { FileManager.default.fileExists(atPath: $0.path) } }.value; looked = true
            }
        case .arrival: AddPictureView(picture: .work(entry.id), pixels: pixels)
        case .photos:
            AddPictureView(picture: kept.map(AddPicture.work), pixels: pixels).task(id: entry.id) {
                kept = try? await model.workspace.library().photoImportItems(batchID: entry.id, personID: model.selectedPersonID).first { $0.status == "ready" && $0.photoID != nil }?.photoID
            }
        }
    }
    /// From the middle on, then those before it.
    private func files(_ record: PhotoCopyRecord) -> [URL] {
        let root = record.originals.isEmpty ? model.worksFolder(record.personID) : record.originalsRoot.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let paths = record.originals.isEmpty ? record.works : Array(record.originals[(record.originals.count / 2)...] + record.originals[..<(record.originals.count / 2)])
        return root.map { root in paths.prefix(200).map { root.appendingPathComponent($0) } } ?? []
    }
}
/// A checklist too small to be read: a sheet with two lines, on its green.
struct AddSheetMark: View {
    var body: some View {
        AddMetrics.ground.overlay(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(AtlasStyle.Palette.faint).frame(width: 26, height: 2)
                Capsule().fill(AtlasStyle.Palette.faint).frame(width: 15, height: 2)
            }
            .padding(.top, 8).padding(.leading, 5).frame(width: 36, height: 60, alignment: .topLeading)
            .background(AddMetrics.sheet, in: .rect(topLeadingRadius: 4, topTrailingRadius: 4)).padding(.top, 7)
        }
        .clipped().accessibilityHidden(true)
    }
}

// MARK: - One checklist import

/// One checklist import looked back at, as it was checked before: the outings it brought or changed. Its file and every line
/// of it stand at the foot.
struct AddChecklistRecord: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasOpenSettings) private var openSettings
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let id: UUID
    /// The outings of the checklists; nil until read.
    @State private var outings: [UUID: Outing]?
    @State private var lines = false
    @State private var filter = CSVLogFilter.all

    var body: some View {
        let batch = model.csvBatches.first { $0.id == id }, brought = model.importedChecklists[id] ?? []
        let known = outings ?? (model.outingsModel.loadedPerson == model.selectedPersonID ? Self.byChecklist(model.outingsModel.outings) : nil)
        AddFrame {
            if let batch {
                AddTitle(title: title(batch, brought), subtitle: subtitle(batch, brought))
                if !brought.isEmpty {
                    AddRows(items: brought) { item in
                        let outing = known?[item.id]
                        AddOutingRow(date: item.date, place: item.place, detail: outing.map { [L("\($0.speciesCount) 种"), $0.isComplete ? L("完整清单", as: "one") : L("不完整清单", as: "one")].joined(separator: " · ") } ?? (known == nil ? " " : L("已不在资料库中"))) {
                            if !item.isNew { AtlasStatusChip(L("有变更"), tone: .neutral) }
                            if let outing { Button(L("查看出行")) { model.openOuting(outing.id) }.buttonStyle(.addPill(symbol: "arrow.right")) }
                        }
                        .accessibilityElement(children: .contain).accessibilityIdentifier("add.record.outing")
                    }
                    .padding(.top, AddMetrics.lead)
                }
                AddNotes(lead: 16) { VStack(spacing: 0) { notes(batch) } }
                HStack(spacing: 12) {
                    Text(batch.filename).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button(lines ? L("收起") : L("逐条查看", as: "all")) { lines.toggle() }.buttonStyle(.addPill(symbol: lines ? "chevron.up" : "chevron.down")).accessibilityIdentifier("add.record.lines")
                }
                if lines { everyLine(batch) }
            } else { Text(L("此记录已不在列表中。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft) }
        }
        .task(id: "\(id)|\(model.archiveDisplayRevision)") {
            await model.reloadCSVLog()
            guard let person = model.selectedPersonID, let found = try? await model.workspace.library().outings(personID: person), !Task.isCancelled else { return }
            outings = Self.byChecklist(found)
        }
        .task(id: preference) { await model.prepareSpeciesNames(preference) }
        .atlasRemembersScroll(page: "add", context: "csv|\(id)")
        .accessibilityElement(children: .contain).accessibilityIdentifier("import.csv.log")
    }
    private static func byChecklist(_ outings: [Outing]) -> [UUID: Outing] {
        Dictionary(outings.flatMap { outing in outing.checklists.map { ($0.id, outing) } }, uniquingKeysWith: { a, _ in a })
    }
    private func title(_ batch: ObservationImportBatch, _ brought: [ImportedChecklist]) -> String {
        let outcome = OrganizeImportEntry.Outcome(batch.status), new = brought.filter(\.isNew).count
        if outcome != .done { return outcome == .cancelled ? L("已取消") : L("导入失败") }
        return new > 0 ? L("\(new) 次新出行") : !brought.isEmpty ? L("\(brought.count) 次出行有变更") : batch.withdrew ? L("有记录作废") : L("没有变化", as: "title")
    }
    private func subtitle(_ batch: ObservationImportBatch, _ brought: [ImportedChecklist]) -> String {
        let new = brought.filter(\.isNew).count, changed = brought.count - new
        guard batch.status == "completed" else { return ImportStatus.date(batch.createdAt) + " · " + L("未导入任何记录") }
        return [L("\(ImportStatus.date(batch.createdAt)) 导入"),
                new > 0 && changed > 0 ? L("另有 \(changed) 次有变更") : nil, brought.isEmpty && !batch.withdrew ? L("文件中的出行均已导入") : nil].compactMap { $0 }.joined(separator: " · ")
    }
    /// Chosen anew: the file may be gone, or another download by now.
    private var another: some View {
        Button(L("重新选择文件…")) { Task { await model.chooseObservationCSV() } }.buttonStyle(.addPill(.pending)).disabled(model.isBusy).accessibilityIdentifier("add.record.another")
    }
    /// Why it broke off. Older records hold what the library's own workings said of it, which tells nobody anything.
    nonisolated static func reason(_ message: String?) -> String { message.flatMap { $0.isEmpty || $0.hasPrefix("SQLite") ? nil : $0 } ?? L("写入资料库时出错，请重新导入。") }
    @ViewBuilder private func notes(_ batch: ObservationImportBatch) -> some View {
        let names = model.organizeCounts[.pendingMappings] ?? 0
        // None of the same account has gone through since: what is not in the library still is not.
        let isOpen = !model.csvBatches.prefix { $0.id != batch.id }.contains { $0.status == "completed" && $0.sourceAccountID == batch.sourceAccountID }, tint = isOpen ? AtlasStyle.Palette.amber : AtlasStyle.Palette.soft
        VStack(spacing: 0) {
            // What it took out is only noted down; what broke off, or was left out, is brought to its end with the file.
            if batch.status == "completed" {
                if let message = batch.message {
                    ImportNote(icon: "info.circle", tint: AtlasStyle.Palette.soft, text: message) { Button(L("查看")) { openSettings(.library) }.buttonStyle(.addPill(symbol: "arrow.right")) }
                }
                if batch.conflicts > 0 {
                    ImportNote(icon: "exclamationmark.triangle", tint: tint, text: L("\(batch.conflicts) 条与清单不一致，已保留原记录。") + (batch.policy == ObservationChangePolicy.keepExisting.rawValue ? L("如需更新，请以文件为准重新导入。") : L("原因见各条。"))) {
                        if isOpen { another }
                    }
                }
            } else if OrganizeImportEntry.Outcome(batch.status) == .failed {
                ImportNote(icon: "exclamationmark.triangle", tint: tint, text: Self.reason(batch.message)) { if isOpen { another } }
            }
            if names > 0 {
                ImportNote(icon: "link", tint: AtlasStyle.Palette.amber, text: L("\(names) 个名称待对照，对照前相应记录不计入图鉴。")) {
                    Button(L("逐件确认")) { model.askQuestions(.names) }.buttonStyle(.addPill(.pending, symbol: "arrow.right"))
                }
            }
            if let error = model.csvError { ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: error) { EmptyView() } }
        }
    }
    @ViewBuilder private func everyLine(_ batch: ObservationImportBatch) -> some View {
        let options: [(value: CSVLogFilter, title: String, count: Int)] = [(.inserted, L("新增"), batch.inserted), (.updated, L("更新"), batch.updated),
            (.duplicate, L("已存在", as: "title"), batch.duplicates), (.other, L("其他"), model.csvLog.filter { CSVLogFilter.other.matches($0.status) }.count)]
        let total = batch.inserted + batch.updated + batch.duplicates + options[3].count
        let active = ImportFilterBar.active(filter, all: .all, options: options, total: total)
        ImportFilterBar(all: CSVLogFilter.all, total: total, options: options, selection: $filter) { "import.csv.log.\($0)" }.padding(.top, 14)
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) { CSVLogSections(items: model.csvLog.filter { active.matches($0.status) }) }
        if model.csvLogHasMore {
            Button(L("载入更多")) { Task { await model.reloadCSVLog(loadMore: true) } }.buttonStyle(.addPill()).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }
}

// MARK: - One time photos came in

/// Photos that came in, looked back at as they were checked before: by the outing they went to. All of them stand at the foot.
struct AddPhotosRecord: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var works = WorksFolderStatus.shared
    @ObservedObject private var copies = PhotoCopyStatus.shared
    let section: OrganizeSection
    @State private var found: AddedWhereabouts?
    /// The one whose photos are all listed, as it was left: back from the outing one of them opened, they still are.
    @State private var listed = AddPhotosRecord.wasListed
    @MainActor private static var wasListed: OrganizeSection?
    private var all: Bool { listed == section }

    private struct Source { let title: String; let subtitle: String; let added: AddedPhotos; let count: Int }
    private var source: Source? {
        switch section {
        case .photoCopy(let id):
            guard let record = copies.records.first(where: { $0.id == id }) else { return nil }
            let count = record.originalPhotos + record.works.count, folder = record.works.isEmpty ? L("原片文件夹", as: "inline") : record.originals.isEmpty ? L("成片文件夹", as: "inline") : L("照片文件夹", as: "inline")
            return Source(title: record.originals.isEmpty ? L("\(count) 张成片", as: "title") : L("\(count) 张照片", as: "title"),
                          subtitle: [OutingText.fullTime(record.date), record.moved == true ? L("移到\(folder)") : L("复制到\(folder)"), record.bytes > 0 ? WorksFolderText.bytes(record.bytes) : nil].compactMap { $0 }.joined(separator: " · "),
                          added: AddedPhotos(record), count: count)
        case .worksArrival(let key):
            guard let arrival = copies.arrivals(works.arrivals.filter { $0.id == key }).first else { return nil }
            return Source(title: L("\(arrival.works.count) 张成片", as: "title"), subtitle: ImportStatus.date(arrival.latest) + " · " + L("成片文件夹中新增"), added: AddedPhotos(personID: arrival.personID, workIDs: arrival.photoIDs), count: arrival.works.count)
        case .jpegBatch(let id):
            guard let batch = model.importBatches.first(where: { $0.id == id }), let person = model.addingPersonID else { return nil }
            let ids = model.selectedImportBatchID == id ? model.importLogItems.filter { $0.status == "ready" }.compactMap(\.photoID) : []
            let left = [batch.duplicateCount > 0 ? L("\(batch.duplicateCount) 张已存在") : nil, batch.failedCount > 0 ? L("\(batch.failedCount) 张失败") : nil].compactMap { $0 }
            return Source(title: L("\(batch.readyCount) 张成片", as: "title"), subtitle: ([ImportStatus.date(batch.createdAt), L("导入资料库")] + left).joined(separator: " · "), added: AddedPhotos(personID: person, workIDs: ids), count: batch.readyCount)
        default: return nil
        }
    }

    var body: some View {
        AddFrame {
            if let source {
                let stops = found?.stops ?? [], small = stops.count > 3
                AddTitle(title: source.title, subtitle: source.subtitle)
                if found == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40) }
                if case .jpegBatch = section, model.photoRecoveryCount > 0 {
                    ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: L("有 \(model.photoRecoveryCount) 次导入未完成。")) {
                        Button(L("继续检查")) { Task { await model.recoverPhotos() } }.buttonStyle(.addPill(.pending)).disabled(model.isBusy)
                    }
                    .padding(.top, AddMetrics.lead)
                }
                LazyVStack(spacing: small ? 8 : 16) { ForEach(stops) { stop in AddStopCard(stop: stop, small: small) } }.padding(.top, AddMetrics.lead)
                if let found { rest(found, of: source.count) }
            } else { Text(L("此记录已不在列表中。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft) }
        }
        .task(id: section) { if case .jpegBatch = section { await model.reloadImportLog() } }
        .task(id: "\(section)|\(source?.added.workIDs.count ?? 0)|\(model.archiveDisplayRevision)|\(model.originalsRevision)") {
            guard let source, let read = await model.outingsModel.whereabouts(of: source.added, in: model), !Task.isCancelled else { return }
            found = read
        }
        .atlasRemembersScroll(page: "add", context: "photos|\(section)")
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.record.photos")
    }

    @ViewBuilder private func rest(_ found: AddedWhereabouts, of count: Int) -> some View {
        VStack(spacing: 14) {
            if found.elsewhere > 0 {
                AddStrip(title: L("\(found.elsewhere) 张未归入出行", as: "title"), detail: "", waits: true) { EmptyView() } actions: {
                    Button(L("逐件确认")) { model.askQuestions() }.buttonStyle(.addPill(.pending, symbol: "arrow.right"))
                }
            }
            HStack(spacing: 12) {
                if found.pictures.count < count { Text(L("\(count - found.pictures.count) 张已不在原来的位置")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
                Spacer(minLength: 0)
                if !found.pictures.isEmpty {
                    Button(all ? L("收起", as: "less") : L("全部 \(found.pictures.count) 张")) { listed = all ? nil : section; Self.wasListed = listed }.buttonStyle(.addPill(symbol: all ? "chevron.up" : "chevron.down")).accessibilityIdentifier("add.record.all")
                }
            }
            if all { grid(found) }
            if case .jpegBatch = section {
                let left = model.importLogItems.filter { $0.status != "ready" }
                if !left.isEmpty { LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) { ForEach(left) { JPEGLogCell(item: $0) } } }
            }
        }
        .padding(.top, 14)
    }
    /// A finished photo opens large; an original, which no page shows alone, in the outing it went to.
    private func grid(_ found: AddedWhereabouts) -> some View {
        let ids = found.pictures.compactMap { if case .work(let id) = $0 { id } else { nil } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
            ForEach(found.pictures, id: \.self) { picture in
                switch picture {
                case .file(let url):
                    Group {
                        if let outing = found.homes[picture] {
                            Button { model.openOuting(outing) } label: { FileThumbnail(url: url).atlasPhotoHover(radius: AtlasStyle.Radius.photo).contentShape(.rect) }
                                .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel(L("查看出行"))
                        } else { FileThumbnail(url: url) }
                    }
                    .contextMenu { Button(L("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                case .work(let id):
                    Button { Task { await model.viewPhotos(ids, at: id) } } label: {
                        Color.clear.aspectRatio(1, contentMode: .fit).overlay { StoredPhotoImage(photoID: id, fill: true, targetPixelSize: 256).allowsHitTesting(false) }
                            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)).atlasPhotoHover(radius: AtlasStyle.Radius.photo).contentShape(.rect)
                    }
                    .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel(L("查看大图"))
                }
            }
        }
    }
}

/// The photos of one outing among those that came in, as a day's card of the check.
private struct AddStopCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.addIsLow) private var low
    let stop: AddedWhereabouts.Stop
    let small: Bool
    var body: some View {
        AddBeside(count: small ? 1 : 2, inset: small ? AddMetrics.smallInset : AddMetrics.inset) {
            AddMosaic(pictures: stop.pictures).frame(height: small ? 76 : low ? 136 : 172)
            VStack(alignment: .leading, spacing: 0) {
                Text(OutingText.dated(OutingText.full(stop.outing.date), OutingText.weekday(stop.outing.date))).font(small ? AtlasStyle.Scale.body.weight(.semibold) : AtlasStyle.Scale.date)
                Text(shortPlaceName(stop.outing.placeName)).font(small ? AtlasStyle.Scale.body : AtlasStyle.Scale.cardTitle.weight(.medium)).lineLimit(1).padding(.top, 2)
                Text(amount).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 2)
                if !small { button.padding(.top, 12) }
            }
            .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) { if small { button.padding(.trailing, 4) } }
        }
        .padding(small ? AddMetrics.smallInset : AddMetrics.inset).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.record.stop")
    }
    private var button: some View { Button(L("查看出行")) { model.openOuting(stop.id) }.buttonStyle(.addPill(symbol: "arrow.right")) }
    private var amount: String {
        var parts = [L("\(stop.count) 张")]
        if stop.works > 0, stop.originals > 0 { parts.append(L("其中成片 \(stop.works) 张")) }
        if let start = stop.start, let end = stop.end { parts.append(start == end ? start : start + "–" + end) }
        return parts.joined(separator: " · ")
    }
}
