import AppKit
import NatureAtlasCore
import SwiftUI

/// How a works folder and its looks are written: the path with the home folder as ~, a time as today's or with its day.
enum WorksFolderText {
    static func path(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
    static func time(_ date: Date, now: Date = Date()) -> String {
        let clock = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if Calendar.current.isDate(date, inSameDayAs: now) { return clock }
        return OutingText.full(date) + " " + clock
    }
    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }
}

/// The line at the top of 待鉴定成片: where the works come from and when that folder was last looked through, with
/// 立即扫描 and 在 Finder 中显示; amber, with 选择文件夹…, while the member has none. What a copy or a look just did is
/// said here too.
struct WorksFolderBar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var works = WorksFolderStatus.shared

    var body: some View {
        if let person = model.worksFolderPeople.first?.id {
            HStack(spacing: AtlasStyle.Spacing.xs) {
                if let folder = model.worksFolder(person) { setLine(person, folder) } else { unsetLine(person) }
            }
            .padding(.leading, 12).padding(.trailing, 8).frame(minHeight: 38)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            .accessibilityElement(children: .contain).accessibilityIdentifier("worksFolder.bar")
        }
    }

    @ViewBuilder private func setLine(_ person: UUID, _ folder: URL) -> some View {
        let entry = works.entry(person)
        AtlasIcon(symbol: "folder", size: 13).foregroundStyle(AtlasStyle.Palette.soft)
        Text(line(folder, entry)).font(AtlasStyle.Scale.supporting).monospacedDigit()
            .foregroundStyle(entry.error == nil && entry.result?.unread.isEmpty ?? true ? AtlasStyle.Palette.soft : AtlasStyle.Palette.amberText)
            .lineLimit(1).truncationMode(.middle).help(folder.path)
        Spacer(minLength: 8)
        Button(entry.scanning ? "正在扫描…" : "立即扫描") { Task { await model.scanWorksFolders(people: [person]) } }
            .buttonStyle(SettingsButtonStyle()).disabled(entry.scanning).accessibilityIdentifier("worksFolder.scan")
        Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }.buttonStyle(SettingsButtonStyle())
    }

    @ViewBuilder private func unsetLine(_ person: UUID) -> some View {
        AtlasIcon(symbol: "folder", size: 13).foregroundStyle(AtlasStyle.Palette.amberText)
        Text("尚未设置成片文件夹").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).lineLimit(1)
        Spacer(minLength: 8)
        Button("选择文件夹…") { Task { await model.chooseWorksFolder(for: person) } }.buttonStyle(SettingsButtonStyle(prominent: true))
    }

    /// "来自 ~/Pictures/成片 · 13:19 扫描 · 新增 3 张", or what went wrong; with what a copy just did in front.
    private func line(_ folder: URL, _ entry: WorksFolderStatus.Entry) -> String {
        if let error = entry.error { return error }
        var parts = ["来自 " + WorksFolderText.path(folder)]
        if entry.scanning { parts.append("正在扫描") }
        else if let at = entry.scannedAt { parts.append(WorksFolderText.time(at) + " 扫描") }
        if let message = works.copyMessage { parts.append(message) }
        if let result = entry.result, !entry.scanning {
            if result.added > 0 { parts.append("新增 \(result.added) 张") }
            if result.relinked > 0 { parts.append("找回 \(result.relinked) 张") }
            if result.updated > 0 { parts.append("更新 \(result.updated) 张") }
            if result.adopted > 0 { parts.append("\(result.adopted) 张改为读取此文件夹") }
            if result.missing > 0 { parts.append("\(result.missing) 张找不到") }
            if !result.unread.isEmpty { parts.append("\(result.unread.count) 个子文件夹无法读取") }
        }
        return parts.joined(separator: " · ")
    }
}

/// 整理's 资料库里的旧副本: copies inside the library of works now read from a works folder, to put in the Trash.
struct LeftoverCopiesView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var works = WorksFolderStatus.shared
    @State private var confirmsTrash = false

    var body: some View {
        let bytes = works.leftovers.reduce(Int64(0)) { $0 + $1.byteCount }
        ImportPage(step: nil) {
            ImportTitleRow(title: "资料库里的旧副本", subtitle: "\(works.leftovers.count) 张 · \(WorksFolderText.bytes(bytes)) · 与成片文件夹中的照片内容相同") { EmptyView() }
            if works.leftovers.isEmpty {
                // None to put away, but some just stayed: the notice below says so.
                if works.notice == nil { Text("没有旧副本。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24) }
            } else {
                SettingsGroup(note: "这些成片已改为从成片文件夹读取，资料库里的旧副本不再使用。") {
                    SettingsRow(title: "移到废纸篓", detail: "释放资料库中的 \(WorksFolderText.bytes(bytes))") {
                        Button("移到废纸篓…") { confirmsTrash = true }.buttonStyle(SettingsButtonStyle(destructive: true)).accessibilityIdentifier("worksFolder.trashCopies")
                    }
                }
            }
            if let notice = works.notice { SettingsError(text: notice).padding(.top, 12) }
        }
        .alert("将 \(works.leftovers.count) 张旧副本移到废纸篓？", isPresented: $confirmsTrash) {
            Button("取消", role: .cancel) {}
            Button("移到废纸篓", role: .destructive) { Task { await model.trashLeftoverCopies() } }
        } message: { Text("成片仍从成片文件夹读取，不受影响。") }
        .task { works.notice = nil; await model.reloadWorksFolderInfo() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.leftoverCopies")
    }
}

/// Works whose file is not in the works folder any more: their thumbnail as last read, name and where they were.
struct MissingWorksView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var works = WorksFolderStatus.shared
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    @State private var confirmsRemoveAll = false
    /// The works the person is being asked to mark, as they were when the question came up.
    @State private var marking: Set<UUID> = []
    @State private var confirmsMarking = false
    var body: some View {
        ImportPage(step: nil) {
            ImportTitleRow(title: "找不到的成片", subtitle: subtitle) {
                Button("立即扫描") { Task { await model.scanWorksFolders() } }.buttonStyle(SettingsButtonStyle())
                    .disabled(works.entries.values.contains { $0.scanning })
                if !works.missing.isEmpty {
                    Button("全部移除…") { confirmsRemoveAll = true }.buttonStyle(SettingsButtonStyle())
                        .disabled(model.isBusy).accessibilityIdentifier("missingWorks.removeAll")
                }
            }
            if !works.held.isEmpty {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: MissingWorksView.heldNote(held: works.held.count, standing: works.standing)) {
                    Button("重新扫描") { Task { await model.scanWorksFolders() } }.buttonStyle(SettingsButtonStyle())
                        .disabled(works.entries.values.contains { $0.scanning })
                    Button("标为找不到…") { marking = Set(works.held.map(\.id)); confirmsMarking = true }.buttonStyle(SettingsButtonStyle())
                        .disabled(model.isBusy || works.entries.values.contains { $0.scanning }).accessibilityIdentifier("missingWorks.markHeld")
                }
                .accessibilityIdentifier("missingWorks.held")
                ForEach(works.held) { photo in row(photo, removable: false) }
            }
            if works.missing.isEmpty && works.held.isEmpty {
                Text("没有找不到的成片。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24)
            }
            ForEach(works.missing) { photo in row(photo, removable: true) }
        }
        .task { await model.reloadWorksFolderInfo() }
        .alert("将 \(marking.count) 张成片标为找不到？", isPresented: $confirmsMarking) {
            Button("取消", role: .cancel) {}
            Button("标为找不到") { Task { await model.confirmMissingWorks(marking) } }
        } message: { Text("仍找不到的照片将列在此页，可逐张移除；文件放回成片文件夹后扫描即可找回。") }
        .alert("从资料库移除 \(works.missing.count) 张找不到的成片？", isPresented: $confirmsRemoveAll) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { Task { await model.removeMissingWorks(works.missing.map(\.id)) } }
        } message: { Text(removeAllMessage) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.missingWorks")
    }
    /// The file's name as it was in the works folder (a work first imported into the library keeps the name it had then
    /// in the record, which may differ from the folder's).
    private func row(_ photo: Photo, removable: Bool) -> some View {
        HStack(spacing: AtlasStyle.Spacing.small) {
            StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 120).frame(width: 48, height: 48).clipShape(.rect(cornerRadius: AtlasStyle.Radius.thumbnail))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(MissingWorksView.name(photo)).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.ink)
                    if let identity = identity(photo) { AtlasStatusChip(identity, tone: .done) }
                }
                Text(missingDetail(photo)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if removable {
                Button("移除") { Task { await model.removeMissingWorks([photo.id]) } }.buttonStyle(SettingsButtonStyle())
                    .disabled(model.isBusy).accessibilityIdentifier("missingWorks.remove")
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
    }
    /// "52 张待确认" while a look held back; otherwise the marked works and how they come back.
    private var subtitle: String {
        var parts: [String] = []
        if !works.held.isEmpty { parts.append("\(works.held.count) 张待确认") }
        if !works.missing.isEmpty { parts.append("\(works.missing.count) 张 · 放回成片文件夹（任意位置）后扫描即可找回") }
        return parts.isEmpty ? "0 张" : parts.joined(separator: " · ")
    }
    /// The note above works held back: how many, out of how many, and the likely reasons.
    nonisolated static func heldNote(held: Int, standing: Int) -> String {
        "成片文件夹中 \(held) 张照片暂时找不到" + (standing > 0 ? "（共 \(standing) 张）" : "") + "，未标记。\n可能是磁盘未连接，或文件在 iCloud 云端。"
    }
    static func name(_ photo: Photo) -> String { photo.fields.folderPath.map { ($0 as NSString).lastPathComponent } ?? photo.fields.originalFilename }
    /// "红嘴鸥 · 物种封面": the species this work was identified as, so nothing is taken off unseen.
    private func identity(_ photo: Photo) -> String? {
        let taxa = works.missingTaxa[photo.id] ?? []
        guard !taxa.isEmpty else { return nil }
        let names = taxa.map { SpeciesNamePresentation($0.taxon.fields, preference: preference,
                                                       fallback: model.personalLifeDex.localName(scientific: $0.taxon.fields.scientificName, language: preference.language())).primary }
        return names.joined(separator: "、") + (taxa.contains { $0.link.fields.isRepresentative } ? " · 物种封面" : "")
    }
    /// "其中 2 张已鉴定（1 张是物种封面），鉴定结果会一并取下。可在 设置 → 已作废与已移除 中恢复。"
    private var removeAllMessage: String {
        let taxa = works.missing.map { works.missingTaxa[$0.id] ?? [] }
        let identified = taxa.filter { !$0.isEmpty }.count, covers = taxa.filter { $0.contains { $0.link.fields.isRepresentative } }.count
        var lead = ""
        if identified > 0 {
            lead = identified < taxa.count ? "其中 \(identified) 张已鉴定" : taxa.count == 1 ? "此成片已鉴定" : "这些成片均已鉴定"
            if covers > 0 { lead += taxa.count == 1 ? "并且是物种封面" : "（\(covers) 张是物种封面）" }
            lead += "，鉴定结果会一并取下。"
        }
        return lead + "可在 设置 → 已作废与已移除 中恢复。"
    }
    /// "原位置 2026-11-18/DSC_0001.jpg · 2026年11月18日拍摄"
    private func missingDetail(_ photo: Photo) -> String {
        var parts = ["原位置 " + (photo.fields.folderPath ?? photo.fields.originalFilename)]
        if let captured = PhotoTimeline.captured(photo) { parts.append(OutingText.full(String(captured.prefix(10))) + "拍摄") }
        if model.worksFolderPeople.count > 1, let name = model.worksFolderPeople.first(where: { $0.id == photo.fields.photographerPersonID })?.displayName { parts.insert(name, at: 0) }
        return parts.joined(separator: " · ")
    }
}

/// The works a look through a works folder added on one day, written as an earlier import is: the three numbers, then
/// the works as a square grid; a click opens one large.
struct WorksArrivalView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var works = WorksFolderStatus.shared
    let key: String
    @State private var photos: [Photo] = []
    @State private var identified = 0

    var body: some View {
        let arrival = works.arrivals.first { $0.id == key }
        ImportPage(step: nil) {
            if let arrival {
                let waiting = max(0, arrival.photoIDs.count - identified)
                ImportTitleRow(title: CSVReviewGroup.dayTitle(arrival.day) + "新增的成片", subtitle: OrganizeImportEntry.localTime(arrival.latest) + " · 新增 \(arrival.photoIDs.count) 张 · 成片文件夹") { EmptyView() }
                ImportCardRow {
                    ImportCard(label: "新增", value: arrival.photoIDs.count.formatted(.number.grouping(.never)), detail: "张成片", valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() }
                    ImportCard(label: "已鉴定", value: identified.formatted(.number.grouping(.never)), detail: "张已有物种") { _ in EmptyView() }
                    ImportCard(label: "待鉴定", value: waiting.formatted(.number.grouping(.never)), detail: "张在“待鉴定成片”中", valueColor: waiting > 0 ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.ink) { _ in EmptyView() }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 4)], spacing: 4) {
                    ForEach(arrival.photoIDs, id: \.self) { id in
                        Button { open(id, arrival) } label: {
                            Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                                GeometryReader { proxy in
                                    StoredPhotoImage(photoID: id, fill: true, targetPixelSize: Int(ceil(proxy.size.width * (NSScreen.main?.backingScaleFactor ?? 2))))
                                        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .task(id: arrival.id + "|\(model.organizeCounts[.unidentifiedPhotos] ?? 0)") { await load(arrival) }
            } else {
                Text("这批成片已不在列表中。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.worksArrival")
    }

    private func load(_ arrival: WorksArrival) async {
        guard let library = try? await model.workspace.library() else { return }
        identified = (try? await library.identifiedWorkCount(arrival.photoIDs)) ?? 0
        let found = (try? await library.photos(ids: Set(arrival.photoIDs))) ?? []
        let order = Dictionary(uniqueKeysWithValues: arrival.photoIDs.enumerated().map { ($1, $0) })
        photos = found.sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
    }

    private func open(_ id: UUID, _ arrival: WorksArrival) {
        guard !photos.isEmpty else { return }
        model.openPhotoBrowser(id, photos: photos, backTitle: CSVReviewGroup.dayTitle(arrival.day) + "新增的成片")
    }
}
