import AppKit
import ImageIO
import NatureAtlasCore
import SwiftUI

/// A picture file's thumbnail, read once and kept: photos about to be copied are not in the library yet.
@MainActor enum FileThumbnails {
    private static let cache = NSCache<NSURL, NSImage>()
    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }
    static func load(_ url: URL, size: Int) async -> NSImage? {
        if let image = cache.object(forKey: url as NSURL) { return image }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                           kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: .zero)
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

/// One square of a file about to be (or just) copied: its picture, the format in the corner for RAW, dimmed when left out.
struct FileThumbnail: View {
    let url: URL
    var dimmed = false
    @State private var image: NSImage?
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = image ?? FileThumbnails.cached(url) { Image(nsImage: image).resizable().scaledToFill() }
                else { AtlasStyle.Palette.card }
            }
            .clipped().clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
            .overlay(alignment: .bottomLeading) {
                // Every file says its format (NEF, JPG, HIF, TIF, ...), so a RAW and its JPEG are told apart.
                let kind = url.pathExtension.uppercased()
                if !kind.isEmpty {
                    Text(kind == "JPEG" ? "JPG" : kind).font(AtlasStyle.Scale.badge).foregroundStyle(.white)
                        .padding(.horizontal, 4).frame(height: 14).background(.black.opacity(0.5), in: .rect(cornerRadius: AtlasStyle.Radius.mark)).padding(4)
                }
            }
            .opacity(dimmed ? 0.35 : 1)
            .help(url.lastPathComponent)
            .task(id: url) { image = await FileThumbnails.load(url, size: 256) }
    }
}

/// 整理's page for adding photos: step 1 chooses or takes the files (原片 or 成片), step 2 checks where each goes, step 3
/// says what the copy did. A drop anywhere starts at step 2 with the photos sorted.
struct PhotoCopyPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    let kind: PhotoCopyStatus.Kind

    var body: some View {
        Group {
            if let pending = copy.pending, pending.kind == kind {
                if let run = copy.run {
                    if run.finished { done(run) } else { progress(run) }
                } else { check(pending) }
            } else if kind == .dropped {
                Color.clear.onAppear { model.organizeSection = nil }
            } else { start }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.photoCopy")
    }

    // MARK: Step 1

    private var start: some View {
        let person = model.addingPersonID
        let folder = person.flatMap { kind == .originals ? model.originalsFolder($0) : model.worksFolder($0) }
        return ImportStartPanel(icon: kind == .originals ? "camera" : "photo",
                                title: kind == .originals ? "拖入原片或整张存储卡" : "拖入成片或所在文件夹",
                                message: kind == .originals ? "支持 RAW 及相机直出的 JPEG、HEIF，按拍摄日期放进原片总目录。"
                                                            : "支持 \(WorkFormats.names)，按拍摄日期放进成片文件夹。",
                                choose: "选择文件…", identifier: kind == .originals ? "import.originals.choose" : "import.works.choose",
                                perform: { Task { if kind == .originals { await model.chooseOriginalsToAdd() } else { await model.chooseWorksToAdd() } } },
                                titles: ImportSteps.photos) {
            HStack(spacing: AtlasStyle.Spacing.xs) {
                AtlasIcon(symbol: "folder", size: 13).foregroundStyle(folder == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft)
                Text((kind == .originals ? "原片总目录：" : "成片文件夹：") + (folder.map(WorksFolderText.path) ?? "未设置"))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(folder == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if let person {
                    Button(folder == nil ? "选择文件夹…" : "更改…") {
                        Task { if kind == .originals { await model.chooseOriginalsFolder(for: person) } else { await model.chooseWorksFolder(for: person) } }
                    }.buttonStyle(SettingsButtonStyle(compact: true))
                }
            }
        }
    }

    // MARK: Step 2

    private func check(_ p: PhotoCopyStatus.Pending) -> some View {
        let originalsRoot = model.originalsFolder(p.personID), worksRoot = model.worksFolder(p.personID)
        let needsOriginals = !p.originals.items.isEmpty, needsWorks = p.worksCount > 0
        let missingFolder = (needsOriginals && originalsRoot == nil) || (needsWorks && worksRoot == nil)
        let left = p.alreadyIn + p.skippedEdited + p.skippedRaws
        return ImportPage(step: 2, titles: ImportSteps.photos) {
            ImportTitleRow(title: p.onlySidecars ? p.amount : "\(p.photoCount) 张照片", subtitle: subtitle(p)) {
                Button("取消") { copy.pending = nil }.buttonStyle(AtlasButtonStyle(kind: .secondary))
                Button((p.onlySidecars ? "补上 " : "复制 ") + p.amount) { model.startPendingCopy() }.buttonStyle(AtlasButtonStyle(kind: .primary))
                    .disabled(missingFolder || (p.total == 0 && p.sidecars.isEmpty)).accessibilityIdentifier("photoCopy.copy")
            }
            // Only the numbers there are: a card for nothing (成片 0) is not shown.
            ImportCardRow {
                if needsOriginals || (!needsWorks && p.kind == .originals && !p.onlySidecars) {
                    ImportCard(label: "原片", value: (p.originals.items.count - p.pairedFiles).formatted(.number.grouping(.never)), detail: originalsDetail(p), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() }
                }
                if !p.sidecars.isEmpty { ImportCard(label: "补上", value: p.sidecars.count.formatted(.number.grouping(.never)), detail: sidecarsDetail(p), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() } }
                if needsWorks || (!needsOriginals && p.kind == .works) {
                    ImportCard(label: "成片", value: p.worksCount.formatted(.number.grouping(.never)), detail: "张", valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() }
                }
                if left > 0 { ImportCard(label: "不复制", value: left.formatted(.number.grouping(.never)), detail: leftDetail(p)) { _ in EmptyView() } }
            }
            if p.kind == .dropped, p.looseCount > 0 { looseChoice(p) }
            if needsOriginals, originalsRoot == nil { missing("原片总目录") { Task { await model.chooseOriginalsFolder(for: p.personID); await model.refreshPendingCopy() } } }
            if needsWorks, worksRoot == nil { missing("成片文件夹") { Task { await model.chooseWorksFolder(for: p.personID, scan: false); await model.refreshPendingCopy() } } }
            // Each group is its own (destination and day): two groups of one day, or the next batch's, never share a place.
            if needsOriginals {
                let pairs = Set(p.sorted.pairs)
                ForEach(groups(p.originals), id: \.folder) { group in
                    // Counted in photos: a RAW and its JPEG of the same name are one.
                    section("原片 · " + group.folder + "/", detail: folderDetail(group.files.count - group.files.filter(pairs.contains).count, group.folder, in: originalsRoot, undated: group.undated), files: group.files)
                        .id("o-" + group.folder)
                }
            }
            if needsWorks {
                ForEach(worksGroups(p.works), id: \.folder) { group in
                    section("成片 · " + group.folder + "/", detail: folderDetail(group.files.count, group.folder, in: worksRoot, undated: 0), files: group.files)
                        .id("w-" + group.folder)
                }
            }
            if p.skippedEdited > 0 {
                section("不复制 · 不是相机直出", detail: "\(p.skippedEdited) 张 · 经过软件处理或不含相机信息 · 可用“＋ 成片”添加", files: p.sorted.editedPictures, dimmed: true).id("skip-edited")
            }
            if p.skippedRaws > 0 { section("不复制 · RAW", detail: "\(p.skippedRaws) 个 · 可用“＋ 原片”添加", files: p.sorted.raws, dimmed: true).id("skip-raw") }
            if p.sorted.others > 0 {
                Text("另有 \(p.sorted.others) 个不是照片的文件（\(p.sorted.otherKinds.prefix(4).joined(separator: "、"))）已忽略" + (p.sorted.otherKinds.contains(".csv") ? "；eBird 清单请单独拖入或用“＋ eBird”导入。" : "。"))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, AtlasStyle.Spacing.medium)
            }
        }
        // A new batch is a new page: nothing of the previous one's groups or thumbnails is kept.
        .id(p.id)
    }

    /// "张 · 59 MB", with what travels along: the same-named JPEG of a RAW, its edit settings.
    private func originalsDetail(_ p: PhotoCopyStatus.Pending) -> String {
        var parts = ["张 · " + WorksFolderText.bytes(p.originals.bytes)]
        if p.pairedFiles > 0 { parts.append("\(p.pairedFiles) 张带同名 JPEG") }
        let edited = p.originals.items.filter { !$0.sidecars.isEmpty }.count
        if edited > 0 { parts.append("\(edited) 张带 .xmp/.acr") }
        return parts.joined(separator: " · ")
    }

    /// "个 .xmp · 原片已在目录中"
    private func sidecarsDetail(_ p: PhotoCopyStatus.Pending) -> String {
        PhotoCopyStatus.sidecarCount(p.sidecars).drop { $0.isNumber || $0 == " " } + " · 原片已在目录中"
    }

    private func subtitle(_ p: PhotoCopyStatus.Pending) -> String {
        if p.onlySidecars { return "放到原片总目录中各自的原片旁" }
        let both = !p.originals.items.isEmpty && p.worksCount > 0
        let target = both ? "原片放进原片总目录，成片放进成片文件夹" : !p.originals.items.isEmpty ? "放进原片总目录" : "放进成片文件夹"
        let files = p.pairedFiles > 0 ? "共 \(p.total) 个文件 · " : ""
        let renamed = Self.renamedShots(p.originals)
        return files + target + " · 按拍摄日期分文件夹" + (renamed > 0 ? " · \(renamed) 张与目录中已有的同名照片不同，加编号" : "")
    }
    /// Shots that take a number because their name is another shot's in the originals folder (a RAW and its JPEG count once).
    nonisolated static func renamedShots(_ plan: OriginalsCopyPlan) -> Int {
        Set(plan.items.filter { $0.name != $0.source.lastPathComponent }.map { $0.folder + "/" + ($0.name as NSString).deletingPathExtension.lowercased() }).count
    }
    private func leftDetail(_ p: PhotoCopyStatus.Pending) -> String {
        var parts: [String] = []
        if p.alreadyIn > 0 { parts.append("\(p.alreadyIn) 张已添加过") }
        if p.skippedEdited > 0 { parts.append("\(p.skippedEdited) 张不是相机直出") }
        if p.skippedRaws > 0 { parts.append("\(p.skippedRaws) 个 RAW") }
        return parts.isEmpty ? "张" : parts.joined(separator: " · ")
    }

    /// A drop's JPEG/HEIF with no RAW beside them: the person says what they are; preset from what they look like.
    private func looseChoice(_ p: PhotoCopyStatus.Pending) -> some View {
        let camera = p.sorted.cameraPictures.count, edited = p.sorted.editedPictures.count
        let reason: String = {
            if edited == 0 { return camera == 1 ? "由相机直接拍摄、没有经过软件处理" : "\(camera) 张都由相机直接拍摄、没有经过软件处理" }
            if camera == 0 { return edited == 1 ? "经过软件处理或不含相机信息" : "\(edited) 张都经过软件处理或不含相机信息" }
            return "其中 \(camera) 张像相机直出，\(edited) 张经过软件处理；拿不准时按成片放"
        }()
        return HStack(spacing: AtlasStyle.Spacing.small) {
            Text(p.sorted.raws.isEmpty ? "这些照片是" : "另外 \(p.looseCount) 张照片是").font(AtlasStyle.Scale.body)
            Text(reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2)
            Spacer(minLength: 8)
            AtlasSegmentedControl(items: [(false, "成片"), (true, "原片")], selection: Binding(
                get: { copy.pending?.looseAsOriginals ?? false }, set: { copy.pending?.looseAsOriginals = $0 })) { $0 ? "photoCopy.loose.originals" : "photoCopy.loose.works" }
                .fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .padding(.top, AtlasStyle.Spacing.small)
    }

    private func missing(_ what: String, choose: @escaping () -> Void) -> some View {
        ImportNote(icon: "folder", tint: AtlasStyle.Palette.amber, text: "尚未选择\(what)，选择后才能复制。") {
            Button("选择文件夹…", action: choose).buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber))
        }
        .padding(.top, AtlasStyle.Spacing.small)
    }

    private func groups(_ plan: OriginalsCopyPlan) -> [(folder: String, files: [URL], undated: Int)] {
        Dictionary(grouping: plan.items, by: \.folder).map { ($0.key, $0.value.map(\.source), $0.value.filter(\.undated).count) }.sorted { $0.folder < $1.folder }
    }
    private func worksGroups(_ plan: WorksFolderCopyPlan) -> [(folder: String, files: [URL])] {
        Dictionary(grouping: plan.files, by: \.folder).map { ($0.key, $0.value.map(\.url)) }.sorted { $0.folder < $1.folder }
    }
    private func folderDetail(_ count: Int, _ day: String, in root: URL?, undated: Int) -> String {
        var text = "\(count) 张"
        if let root, !day.isEmpty {
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: root.appendingPathComponent(day).path, isDirectory: &isDirectory) && isDirectory.boolValue
            text += exists ? " · 已有文件夹" : " · 新文件夹"
        }
        if undated > 0 { text += " · 其中 \(undated) 张没有拍摄时间，按文件日期" }
        return text
    }

    /// A day folder's heading (a line under it, as 出行 heads its days) and its photos as squares.
    private func section(_ title: String, detail: String, files: [URL], dimmed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
                Spacer()
                Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(height: 1) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 3)], spacing: 3) {
                ForEach(files, id: \.self) { FileThumbnail(url: $0, dimmed: dimmed) }
            }
        }
        .padding(.top, AtlasStyle.Spacing.medium)
    }

    // MARK: The copy, and step 3

    private func progress(_ run: PhotoCopyStatus.Run) -> some View {
        ImportPage(step: 2, titles: ImportSteps.photos) {
            ImportTitleRow(title: "正在复制…", subtitle: progressLine(run)) {
                Button("停止") { model.stopPhotoCopy() }.buttonStyle(AtlasButtonStyle(kind: .secondary))
            }
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(run.progress?.bytesDone ?? 0), total: Double(max(1, run.progress?.bytesTotal ?? 1)))
                Text(run.progress?.current ?? "准备中…").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle)
            }
        }
    }
    private func progressLine(_ run: PhotoCopyStatus.Run) -> String {
        guard let p = run.progress else { return "正在准备" }
        return "原片 \(p.done) / \(p.total) · " + WorksFolderText.bytes(p.bytesDone) + " / " + WorksFolderText.bytes(p.bytesTotal)
    }

    private func done(_ run: PhotoCopyStatus.Run) -> some View {
        ImportPage(step: 3, titles: ImportSteps.photos) {
            ImportTitleRow(title: run.stopped ? "已停止复制" : "复制完成", subtitle: run.summary) {
                Button("完成") { copy.pending = nil; copy.run = nil }.buttonStyle(AtlasButtonStyle(kind: .secondary))
            }
            if let record = run.record { PhotoCopyRecordContent(record: record) }
        }
    }
}

/// What a copy brought: the numbers, then the copies themselves by folder (read where they now are).
struct PhotoCopyRecordContent: View {
    @EnvironmentObject private var model: AppModel
    let record: PhotoCopyRecord
    var body: some View {
        let worksRoot = model.worksFolder(record.personID)
        ImportCardRow {
            if !record.originals.isEmpty || record.works.isEmpty {
                ImportCard(label: "原片", value: record.originalPhotos.formatted(.number.grouping(.never)),
                           detail: "张 · " + WorksFolderText.bytes(record.bytes) + ((record.pairedFiles ?? 0) > 0 ? " · \(record.pairedFiles ?? 0) 张带同名 JPEG" : ""), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() }
            }
            if !record.works.isEmpty { ImportCard(label: "成片", value: record.works.count.formatted(.number.grouping(.never)), detail: "张", valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() } }
        }
        let originals = Dictionary(grouping: record.originals) { String($0.split(separator: "/").first ?? "") }
        ForEach(originals.keys.sorted(), id: \.self) { day in
            group("原片 · \(day)/", files: originals[day]!.compactMap { path in record.originalsRoot.map { URL(fileURLWithPath: $0).appendingPathComponent(path) } })
                .id("o-" + day)
        }
        let works = Dictionary(grouping: record.works) { String($0.split(separator: "/").first ?? "") }
        ForEach(works.keys.sorted(), id: \.self) { day in
            group("成片 · \(day)/", files: works[day]!.compactMap { path in worksRoot?.appendingPathComponent(path) })
                .id("w-" + day)
        }
    }
    private func group(_ title: String, files: [URL]) -> some View {
        // Counted in photos: a camera JPEG/HEIF beside a RAW of the same name is that photo's second file.
        let rawStems = Set(files.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) }.map { $0.deletingPathExtension().lastPathComponent.lowercased() })
        let photos = files.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) || !rawStems.contains($0.deletingPathExtension().lastPathComponent.lowercased()) }.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
                Spacer()
                Text("\(photos) 张").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(height: 1) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 3)], spacing: 3) {
                ForEach(files, id: \.self) { FileThumbnail(url: $0) }
            }
        }
        .padding(.top, AtlasStyle.Spacing.medium)
    }
}

/// A copy into the photo folders looked back at from 记录.
struct PhotoCopyRecordPage: View {
    @ObservedObject private var copy = PhotoCopyStatus.shared
    let id: UUID
    var body: some View {
        ImportPage(step: nil) {
            if let record = copy.records.first(where: { $0.id == id }) {
                ImportTitleRow(title: CSVReviewGroup.dayTitle(Self.day(record.date)) + "复制的" + record.title,
                               subtitle: record.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) + " · " + record.detail) { EmptyView() }
                PhotoCopyRecordContent(record: record)
            } else {
                Text("这条记录已不在列表中。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.photoCopyRecord")
    }
    private static func day(_ date: Date) -> String { let p = Calendar.current.dateComponents([.year, .month, .day], from: date); return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0) }
}

/// The short message after adding photos added nothing, at the window's foot for a few seconds.
struct PhotoCopyNotice: View {
    @ObservedObject private var copy = PhotoCopyStatus.shared
    var body: some View {
        if let notice = copy.notice {
            HStack(spacing: 8) {
                AtlasIcon(symbol: "info.circle", size: 13).foregroundStyle(AtlasStyle.Palette.blue)
                Text(notice).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink).fixedSize(horizontal: false, vertical: true)
                Button { copy.notice = nil } label: { AtlasIcon(symbol: "xmark", size: 10).foregroundStyle(AtlasStyle.Palette.soft) }
                    .buttonStyle(.plain).accessibilityLabel("关闭提示")
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 560)
            .background(.regularMaterial, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(AtlasStyle.Palette.ink.opacity(0.1)) }
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine).accessibilityIdentifier("photoCopy.notice")
        }
    }
}
