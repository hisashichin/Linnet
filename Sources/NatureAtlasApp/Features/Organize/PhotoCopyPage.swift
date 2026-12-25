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
            return NSImage(cgImage: OriginalScanner.rawExtensions.contains(url.pathExtension.lowercased()) ? cg : withoutBars(cg, of: source), size: .zero)
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
    /// A camera's JPEG carries a small copy of 4:3 whatever its own shape, with black bars above and below: only the picture.
    nonisolated static func withoutBars(_ small: CGImage, of source: CGImageSource) -> CGImage {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], var w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, var h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return small }
        if let turn = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue, turn >= 5 { swap(&w, &h) }
        let sw = Double(small.width), sh = Double(small.height), aspect = w / h
        guard abs(sw / sh / aspect - 1) > 0.03 else { return small }
        let cw = min(sw, sh * aspect), ch = min(sh, sw / aspect)
        return small.cropping(to: CGRect(x: ((sw - cw) / 2).rounded(.up), y: ((sh - ch) / 2).rounded(.up), width: cw.rounded(.down), height: ch.rounded(.down))) ?? small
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
                    AtlasPhotoTag(on: AtlasStyle.Radius.photo) { Text(kind == "JPEG" ? "JPG" : kind) }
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
    @EnvironmentObject private var outings: OutingsModel
    let kind: PhotoCopyStatus.Kind
    /// Where the photos of the finished copy went.
    @State private var whereabouts: OriginalsWhereabouts?
    @State private var unidentified = 0

    var body: some View {
        Group {
            if copy.reading == kind, copy.pending?.kind != kind || copy.run?.finished == true {
                ImportPage(titles: ImportSteps.photos()) { EmptyView() } content: { ProgressView(L("正在读取所选照片…")).controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40) }
            } else if let pending = copy.pending, pending.kind == kind {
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
                                title: kind == .originals ? L("拖入原片或整张存储卡") : L("拖入成片或所在文件夹"),
                                message: kind == .originals ? L("支持 RAW 及相机直出的 JPEG、HEIF，按拍摄日期存入原片文件夹。")
                                                            : L("支持 \(WorkFormats.names)，按拍摄日期存入成片文件夹。"),
                                choose: L("选择文件…"), identifier: kind == .originals ? "import.originals.choose" : "import.works.choose",
                                perform: { Task { if kind == .originals { await model.chooseOriginalsToAdd() } else { await model.chooseWorksToAdd() } } },
                                titles: ImportSteps.photos()) {
            HStack(spacing: AtlasStyle.Spacing.xs) {
                AtlasIcon(symbol: "folder", size: 12).foregroundStyle(folder == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft)
                Text((kind == .originals ? L("原片文件夹：") : L("成片文件夹：")) + (folder.map(WorksFolderText.path) ?? L("未设置")))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(folder == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if let person {
                    Button(folder == nil ? L("选择文件夹…") : L("更改…")) {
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
        let left = p.alreadyIn + p.skippedEdited + p.skippedRaws + p.sorted.leftOut.count
        return ImportPage(step: 2, titles: ImportSteps.photos(moving: p.moves)) {
            ImportTitleRow(title: p.onlySidecars ? p.amount : L("\(p.photoCount) 张照片"), subtitle: subtitle(p)) {
                Button(L("取消")) { copy.pending = nil }.buttonStyle(AtlasButtonStyle(kind: .secondary))
                Button(p.onlySidecars ? L("补全 \(p.amount)") : p.moves ? L("移动 \(p.amount)") : L("复制 \(p.amount)")) { model.startPendingCopy() }.buttonStyle(AtlasButtonStyle(kind: .primary))
                    .disabled(copy.replans || missingFolder || (p.total == 0 && p.sidecars.isEmpty)).accessibilityIdentifier("photoCopy.copy")
            }
        } content: {
            // Only the numbers there are: a card for nothing (成片 0) is not shown.
            ImportCardRow {
                if needsOriginals || (!needsWorks && p.kind == .originals && !p.onlySidecars) {
                    ImportCard(label: L("原片"), value: (p.originals.items.count - p.pairedFiles).grouped, detail: originalsDetail(p), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() }
                }
                if !p.sidecars.isEmpty { ImportCard(label: L("补全"), value: p.sidecars.count.grouped, detail: sidecarsDetail(p), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() } }
                if needsWorks || (!needsOriginals && p.kind == .works) {
                    ImportCard(label: L("成片"), value: p.worksCount.grouped, detail: L("张"), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() }
                }
                if left > 0 { ImportCard(label: L("不添加"), value: left.grouped, detail: leftDetail(p)) { _ in EmptyView() } }
            }
            if p.kind == .dropped, p.looseCount > 0 { looseChoice(p) }
            if p.total > 0 {
                ImportChoiceRow(title: L("导入方式"), detail: PhotoCopyStatus.moveNote(p.places, moving: p.moves, present: p.alreadyIn),
                                items: [(false, L("复制")), (true, L("移动"))], selection: Binding(get: { p.moves }, set: { copy.choose(moving: $0) }), enabled: p.canMove) { $0 ? "photoCopy.way.move" : "photoCopy.way.copy" }
            }
            if needsOriginals, let originalsRoot, let room = OriginalsCopier.available(at: originalsRoot), room < p.originals.bytes {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber,
                           text: L("原片文件夹所在磁盘剩余 \(WorksFolderText.bytes(room))，不足以存放全部照片（\(WorksFolderText.bytes(p.originals.bytes))）。")) { EmptyView() }
                    .padding(.top, AtlasStyle.Spacing.small)
            }
            if needsOriginals, originalsRoot == nil { missing(L("原片文件夹")) { Task { await model.chooseOriginalsFolder(for: p.personID); await model.refreshPendingCopy() } } }
            if needsWorks, worksRoot == nil { missing(L("成片文件夹")) { Task { await model.chooseWorksFolder(for: p.personID, scan: false); await model.refreshPendingCopy() } } }
            if needsOriginals, !p.cameras.isEmpty { CaptureClocks(cameras: p.cameras) }
            // Each group is its own (destination and day): two groups of one day, or the next batch's, never share a place.
            if needsOriginals {
                let pairs = Set(p.sorted.pairs)
                ForEach(groups(p.originals), id: \.folder) { group in
                    // Counted in photos: a RAW and its JPEG of the same name are one.
                    section(L("原片 · ") + group.folder + "/", detail: folderDetail(group.files.count - group.files.filter(pairs.contains).count, group.folder, in: originalsRoot, undated: group.undated), files: group.files)
                        .id("o-" + group.folder)
                }
            }
            if needsWorks {
                ForEach(worksGroups(p.works), id: \.folder) { group in
                    section(L("成片 · ") + group.folder + "/", detail: folderDetail(group.files.count, group.folder, in: worksRoot, undated: 0), files: group.files)
                        .id("w-" + group.folder)
                }
            }
            if p.skippedEdited > 0 {
                section(L("不添加 · 不是相机直出"), detail: L("\(p.skippedEdited) 张 · 经过软件处理或不含相机信息 · 可用“＋ 成片”添加"), files: p.sorted.editedPictures, dimmed: true).id("skip-edited")
            }
            if p.skippedRaws > 0 { section(L("不添加 · RAW"), detail: L("\(p.skippedRaws) 个 · 可用“＋ 原片”添加"), files: p.sorted.raws, dimmed: true).id("skip-raw") }
            if !p.sorted.videos.isEmpty { names(L("不添加 · 视频"), detail: L("\(p.sorted.videos.count) 个 · 请另行保存"), files: p.sorted.videos).id("skip-videos") }
            if !p.sorted.unsupported.isEmpty { names(L("不添加 · 不支持的格式"), detail: L("\(p.sorted.unsupported.count) 个 · 请另行保存"), files: p.sorted.unsupported).id("skip-unsupported") }
            if !p.sorted.empty.isEmpty { names(L("不添加 · 空文件"), detail: L("\(p.sorted.empty.count) 个 · 文件大小为 0，无法打开"), files: p.sorted.empty).id("skip-empty") }
            if p.sorted.others > 0 {
                Text(L("另有 \(p.sorted.others) 个其他文件（\(p.sorted.otherKinds.prefix(4).joined(separator: L("、")))）已忽略。") + (p.sorted.otherKinds.contains(".csv") ? L("eBird 清单请单独拖入或用“＋ eBird”导入。") : ""))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, AtlasStyle.Spacing.medium)
            }
        }
        // A new batch is a new page: nothing of the previous one's groups or thumbnails is kept.
        .id(p.id)
    }

    /// "张 · 59 MB", with what travels along: the same-named JPEG of a RAW, its edit settings.
    private func originalsDetail(_ p: PhotoCopyStatus.Pending) -> String {
        var parts = [L("张 · ") + WorksFolderText.bytes(p.originals.bytes)]
        if p.pairedFiles > 0 { parts.append(L("\(p.pairedFiles) 张带同名 JPEG")) }
        let edited = p.originals.items.filter { !$0.sidecars.isEmpty }.count
        if edited > 0 { parts.append(L("\(edited) 张带 .xmp/.acr")) }
        return parts.joined(separator: " · ")
    }

    /// "个 .xmp · 原片已在目录中"
    private func sidecarsDetail(_ p: PhotoCopyStatus.Pending) -> String {
        PhotoCopyStatus.sidecarKinds(p.sidecars) + L(" · 原片已存在")
    }

    private func subtitle(_ p: PhotoCopyStatus.Pending) -> String {
        if p.onlySidecars { return L("与相应原片存放在一起") }
        let both = !p.originals.items.isEmpty && p.worksCount > 0
        let target = both ? L("原片存入原片文件夹，成片存入成片文件夹") : !p.originals.items.isEmpty ? L("存入原片文件夹") : L("存入成片文件夹")
        let files = p.pairedFiles > 0 ? L("共 \(p.total) 个文件 · ") : ""
        let renamed = Self.renamedShots(p.originals)
        return files + target + L(" · 按拍摄日期分文件夹") + (renamed > 0 ? L(" · \(renamed) 张与已有照片同名但内容不同，加编号") : "")
    }
    /// Shots that take a number because their name is another shot's in the originals folder (a RAW and its JPEG count once).
    nonisolated static func renamedShots(_ plan: OriginalsCopyPlan) -> Int {
        Set(plan.items.filter { $0.name != $0.source.lastPathComponent }.map { $0.folder + "/" + ($0.name as NSString).deletingPathExtension.lowercased() }).count
    }
    private func leftDetail(_ p: PhotoCopyStatus.Pending) -> String {
        var parts: [String] = []
        if p.alreadyIn > 0 { parts.append(L("\(p.alreadyIn) 张已添加过")) }
        if p.skippedEdited > 0 { parts.append(L("\(p.skippedEdited) 张不是相机直出")) }
        if p.skippedRaws > 0 { parts.append(L("\(p.skippedRaws) 个 RAW")) }
        if let more = PhotoCopyStatus.leftOut(p.sorted) { parts.append(more) }
        return parts.isEmpty ? L("张") : parts.joined(separator: " · ")
    }

    /// A drop's JPEG/HEIF with no RAW beside them: the person says what they are; preset from what they look like.
    private func looseChoice(_ p: PhotoCopyStatus.Pending) -> some View {
        let camera = p.sorted.cameraPictures.count, edited = p.sorted.editedPictures.count
        let reason: String = {
            if edited == 0 { return camera == 1 ? L("相机直出，未经软件处理") : L("\(camera) 张均为相机直出，未经软件处理") }
            if camera == 0 { return edited == 1 ? L("经过软件处理或不含相机信息") : L("\(edited) 张均经过软件处理或不含相机信息") }
            return L("其中 \(camera) 张疑似相机直出，\(edited) 张经过软件处理；不确定时选择成片")
        }()
        return ImportChoiceRow(title: p.sorted.raws.isEmpty ? L("这些照片是") : L("另外 \(p.looseCount) 张照片是"), detail: reason, items: [(false, L("成片")), (true, L("原片"))], selection: Binding(
            get: { copy.pending?.looseAsOriginals ?? false }, set: { copy.pending?.looseAsOriginals = $0 })) { $0 ? "photoCopy.loose.originals" : "photoCopy.loose.works" }
    }

    private func missing(_ what: String, choose: @escaping () -> Void) -> some View {
        ImportNote(icon: "folder", tint: AtlasStyle.Palette.amber, text: L("尚未设置\(what)")) {
            Button(L("选择文件夹…"), action: choose).buttonStyle(AtlasTintedButtonStyle(role: .pending))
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
        var text = L("\(count) 张")
        if let root, !day.isEmpty {
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: root.appendingPathComponent(day).path, isDirectory: &isDirectory) && isDirectory.boolValue
            text += exists ? L(" · 已有文件夹") : L(" · 新文件夹")
        }
        if undated > 0 { text += L(" · 其中 \(undated) 张缺少拍摄时间，按文件日期归入") }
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

    /// Files there is no picture of, by name (the first dozen), under the same kind of heading.
    private func names(_ title: String, detail: String, files: [URL]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
                Spacer()
                Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(height: 1) }
            Text(files.prefix(12).map(\.lastPathComponent).joined(separator: L("、")) + (files.count > 12 ? L(" 等 \(files.count) 个") : ""))
                .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, AtlasStyle.Spacing.medium)
    }

    // MARK: The copy, and step 3

    private func progress(_ run: PhotoCopyStatus.Run) -> some View {
        ImportPage(step: 2, titles: ImportSteps.photos(moving: run.moving)) {
            ImportTitleRow(title: run.moving ? L("正在移动…") : L("正在复制…"), subtitle: progressLine(run)) {
                Button(L("停止")) { model.stopPhotoCopy() }.buttonStyle(AtlasButtonStyle(kind: .secondary))
            }
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(run.progress?.bytesDone ?? 0), total: Double(max(1, run.progress?.bytesTotal ?? 1)))
                Text(run.progress?.current ?? L("准备中…")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle)
            }
        }
    }
    private func progressLine(_ run: PhotoCopyStatus.Run) -> String {
        guard let p = run.progress else { return L("正在准备") }
        return L("原片 \(p.done) / \(p.total) · ") + WorksFolderText.bytes(p.bytesDone) + " / " + WorksFolderText.bytes(p.bytesTotal)
    }

    private func done(_ run: PhotoCopyStatus.Run) -> some View {
        let title = run.moving ? (run.stopped ? L("已停止移动") : run.failures.isEmpty ? L("移动完成") : L("\(run.failures.count) 张未能移动"))
            : run.stopped ? L("已停止复制") : run.failures.isEmpty ? L("复制完成") : L("\(run.failures.count) 张未能复制")
        return ImportPage(step: 3, titles: ImportSteps.photos(moving: run.moving)) {
            ImportTitleRow(title: title, subtitle: run.summary) {
                Button(L("完成")) { copy.pending = nil; copy.run = nil }.buttonStyle(AtlasButtonStyle(kind: .secondary))
                if !run.failures.isEmpty { Button(L("重试")) { Task { await model.retryFailedCopy() } }.buttonStyle(AtlasButtonStyle(kind: .primary)).accessibilityIdentifier("photoCopy.retry") }
                else if let next = whereTo(run) { Button(next.title, action: next.go).buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right", height: 32)).accessibilityIdentifier("photoCopy.next") }
            }
        } content: {
            if !run.failures.isEmpty { PhotoCopyFailures(failures: run.failures, moving: run.moving) }
            if let left = copy.pending.flatMap({ PhotoCopyStatus.leftOut($0.sorted) }) {
                ImportNote(icon: "info.circle", tint: AtlasStyle.Palette.amber, text: L("另有 \(left) 未添加，请另行保存。")) { EmptyView() }
            }
            if let record = run.record { PhotoCopyRecordContent(record: record, whereabouts: whereabouts, unidentified: unidentified) }
        }
        .task(id: "\(run.record?.id.uuidString ?? "")|\(outings.originalsSeen)|\(model.archiveDisplayRevision)") { await look(run.record) }
    }

    /// The one next step: the outing the photos went to (the first of the list when there are several), or the works
    /// that wait for a species.
    private func whereTo(_ run: PhotoCopyStatus.Run) -> (title: String, go: () -> Void)? {
        if let first = whereabouts?.stops.first { return (L("查看出行"), { model.openOuting(first.outing.id) }) }
        if unidentified > 0 { return (L("前往鉴定"), { model.openOrganize(.unidentified) }) }
        return nil
    }
    private func look(_ record: PhotoCopyRecord?) async {
        guard let record else { whereabouts = nil; unidentified = 0; return }
        if let root = record.originalsRoot, !record.originals.isEmpty {
            // The camera's JPEG of a RAW is the same photo; the scan leaves it out by itself.
            let found = await outings.whereabouts(of: record.originals, in: URL(fileURLWithPath: root, isDirectory: true), person: record.personID)
            guard !Task.isCancelled else { return }
            whereabouts = found
        } else { whereabouts = nil }
        unidentified = record.works.isEmpty ? 0 : (try? await model.workspace.library().unidentifiedWorkCount(personID: record.personID, paths: record.works)) ?? 0
    }
}

/// The photos that did not get across: which, and why, above those that did.
private struct PhotoCopyFailures: View {
    let failures: [PhotoCopyFailure]
    let moving: Bool
    private static let folded = 50
    @State private var all = false
    var body: some View {
        let shown = all ? failures : Array(failures.prefix(Self.folded))
        return VStack(alignment: .leading, spacing: 0) {
            ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: moving ? L("以下照片未能移动，保留在原位置。") : L("以下照片未能复制，请先不要清空存储卡。")) { EmptyView() }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, failure in
                    HStack(spacing: 10) {
                        Text(failure.name).font(AtlasStyle.Scale.body).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Text(PhotoCopyStatus.text(failure.reason)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).lineLimit(1)
                    }
                    .help(failure.source.path)
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { if index + 1 < shown.count { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) } }
                }
                if shown.count < failures.count { Button(L("全部 \(failures.count) 张")) { all = true }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down")).padding(.vertical, 8) }
            }
            .padding(.horizontal, 14).padding(.bottom, AtlasStyle.Spacing.medium)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("photoCopy.failed")
    }
}

/// What a copy brought: where it went (just after the copy) or the numbers (looked back at), then the copies themselves by
/// folder (read where they now are).
struct PhotoCopyRecordContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var outings: OutingsModel
    let record: PhotoCopyRecord
    var whereabouts: OriginalsWhereabouts?
    var unidentified = 0
    var body: some View {
        let worksRoot = model.worksFolder(record.personID)
        if whereabouts != nil || unidentified > 0 { destinations } else { numbers }
        let originals = Dictionary(grouping: record.originals) { String($0.split(separator: "/").first ?? "") }
        ForEach(originals.keys.sorted(), id: \.self) { day in
            group(L("原片 · \(day)/"), files: originals[day]!.compactMap { path in record.originalsRoot.map { URL(fileURLWithPath: $0).appendingPathComponent(path) } })
                .id("o-" + day)
        }
        let works = Dictionary(grouping: record.works) { String($0.split(separator: "/").first ?? "") }
        ForEach(works.keys.sorted(), id: \.self) { day in
            group(L("成片 · \(day)/"), files: works[day]!.compactMap { path in worksRoot?.appendingPathComponent(path) })
                .id("w-" + day)
        }
    }
    private var numbers: some View {
        ImportCardRow {
            if !record.originals.isEmpty || record.works.isEmpty {
                ImportCard(label: L("原片"), value: record.originalPhotos.grouped,
                           detail: L("张 · ") + WorksFolderText.bytes(record.bytes) + ((record.pairedFiles ?? 0) > 0 ? L(" · \(record.pairedFiles ?? 0) 张带同名 JPEG") : ""), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() }
            }
            if !record.works.isEmpty { ImportCard(label: L("成片"), value: record.works.count.grouped, detail: L("张"), valueColor: AtlasStyle.Palette.blue) { _ in EmptyView() } }
        }
    }
    /// One row for each outing, then what went to none, and the works waiting for a species.
    private var destinations: some View {
        let stops = whereabouts?.stops ?? [], elsewhere = whereabouts?.elsewhere ?? 0
        return VStack(spacing: 0) {
            ForEach(stops) { stop in
                let busy = outings.selectedID == stop.id && outings.isProcessing
                PhotoCopyDestination(title: OutingText.day(stop.outing.date) + " · " + shortPlaceName(stop.outing.placeName),
                                     detail: L("\(stop.count) 张") + (busy ? " · " + (outings.identifying ? L("正在识别") : L("正在自动评星")) : "")) { model.openOuting(stop.id) }
                    .overlay(alignment: .bottom) { if stop.id != stops.last?.id || elsewhere > 0 || unidentified > 0 { line } }
            }
            if elsewhere > 0 {
                PhotoCopyDestination(title: L("\(elsewhere) 张未归入出行"), detail: L("缺少拍摄时间，或当天没有出行"), tint: AtlasStyle.Palette.amberText) { model.openOrganize(.unplacedPhotos) }
                    .overlay(alignment: .bottom) { if unidentified > 0 { line } }
            }
            if unidentified > 0 { PhotoCopyDestination(title: L("\(unidentified) 张成片待鉴定"), detail: "") { model.openOrganize(.unidentified) } }
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .padding(.bottom, AtlasStyle.Spacing.medium)
        .accessibilityElement(children: .contain).accessibilityIdentifier("photoCopy.destinations")
    }
    private var line: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
    private func group(_ title: String, files: [URL]) -> some View {
        // Counted in photos: a camera JPEG/HEIF beside a RAW of the same name is that photo's second file.
        let rawStems = Set(files.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) }.map { $0.deletingPathExtension().lastPathComponent.lowercased() })
        let photos = files.filter { OriginalScanner.rawExtensions.contains($0.pathExtension.lowercased()) || !rawStems.contains($0.deletingPathExtension().lastPathComponent.lowercased()) }.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
                Spacer()
                Text(L("\(photos) 张")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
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

/// A place the copied photos went to: one line, the whole of it opening the place.
private struct PhotoCopyDestination: View {
    let title: String
    let detail: String
    var tint: Color = AtlasStyle.Palette.ink
    let go: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: go) {
            HStack(spacing: AtlasStyle.Spacing.small) {
                Text(title).font(AtlasStyle.Scale.body).foregroundStyle(tint).lineLimit(1)
                Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                Spacer(minLength: 8)
                AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(hovered ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
            }
            .padding(.vertical, 10).padding(.horizontal, 8).atlasHover().contentShape(.rect).padding(.horizontal, -8)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
    }
}

/// A copy into the photo folders looked back at from 记录.
struct PhotoCopyRecordPage: View {
    @ObservedObject private var copy = PhotoCopyStatus.shared
    let id: UUID
    var body: some View {
        ImportPage(step: nil) {
            if let record = copy.records.first(where: { $0.id == id }) {
                ImportTitleRow(title: record.moved == true ? L("\(CSVReviewGroup.dayTitle(Self.day(record.date)))移动的\(record.title)") : L("\(CSVReviewGroup.dayTitle(Self.day(record.date)))复制的\(record.title)"),
                               subtitle: record.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) + " · " + record.detail) { EmptyView() }
            }
        } content: {
            if let record = copy.records.first(where: { $0.id == id }) {
                PhotoCopyRecordContent(record: record)
            } else {
                Text(L("此记录已不在列表中。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24)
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
                AtlasIcon(symbol: "info.circle", size: 12).foregroundStyle(AtlasStyle.Palette.blue)
                Text(notice).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink).fixedSize(horizontal: false, vertical: true)
                AtlasCloseButton(title: L("关闭提示")) { copy.notice = nil }.padding(.vertical, -4).padding(.trailing, -6)
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 560)
            .modifier(AtlasFloatingSurface(radius: AtlasStyle.Radius.card))
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine).accessibilityIdentifier("photoCopy.notice")
        }
    }
}
