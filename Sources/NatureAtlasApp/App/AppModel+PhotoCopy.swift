import AppKit
import Combine
import Foundation
import NatureAtlasCore
import UniformTypeIdentifiers

/// Photos added from outside the photo folders: chosen with 添加原片… / 添加成片…, or dropped on the app. They are
/// copied into the member's originals folder (原片总目录) or works folder (成片文件夹) by the day they were taken.
@MainActor final class PhotoCopyStatus: ObservableObject {
    static let shared = PhotoCopyStatus()

    /// How the photos came: the button says what they are; a drop is sorted by the app, the loose JPEG/HEIF chosen in
    /// the window.
    enum Kind: Hashable { case originals, works, dropped }

    struct Pending: Identifiable {
        let id = UUID()
        let personID: UUID
        let kind: Kind
        let sorted: DroppedPhotos
        /// RAW files with their camera pictures (and, for 添加原片…, the loose camera pictures too).
        let originalsFixed: OriginalsCopyPlan
        /// The same with the loose camera pictures added (a drop whose loose pictures are taken as originals).
        let originalsWithLoose: OriginalsCopyPlan
        /// The pictures that would go to the works folder.
        let works: WorksFolderCopyPlan
        /// A drop: whether its loose JPEG/HEIF go to the originals (else the works), preset from what they look like.
        var looseAsOriginals: Bool
        var originals: OriginalsCopyPlan { kind == .dropped && looseAsOriginals ? originalsWithLoose : originalsFixed }
        var worksCount: Int { kind == .originals || (kind == .dropped && looseAsOriginals) ? 0 : works.files.count }
        var looseCount: Int { sorted.cameraPictures.count + sorted.editedPictures.count }
        /// Pictures left out: edited ones when they would go to the originals; RAW when adding works.
        var skippedEdited: Int { kind == .originals || (kind == .dropped && looseAsOriginals) ? sorted.editedPictures.count : 0 }
        var skippedRaws: Int { kind == .works ? sorted.raws.count : 0 }
        /// Whether the works folder takes anything: 添加成片…, or a drop whose loose pictures are works.
        var usesWorks: Bool { kind == .works || (kind == .dropped && !looseAsOriginals) }
        var alreadyIn: Int { originals.alreadyIn + (usesWorks ? works.alreadyIn : 0) }
        var total: Int { originals.items.count + worksCount }
        /// Sidecars to bring to RAW files that are there already without them.
        var sidecars: [String] { originals.sidecars.map(\.name) }
        /// Nothing but those: the page speaks of them instead of photos.
        var onlySidecars: Bool { total == 0 && !sidecars.isEmpty }
        /// "12 张", or "3 个 .xmp" when only those are missing.
        var amount: String { onlySidecars ? PhotoCopyStatus.sidecarCount(sidecars) : "\(photoCount) 张" }
        /// A RAW and its camera JPEG/HEIF of the same name are one photo in two files.
        var pairedFiles: Int { let pairs = Set(sorted.pairs); return originals.items.filter { pairs.contains($0.source) }.count }
        var photoCount: Int { total - pairedFiles }
    }

    struct Run: Equatable {
        var progress: OriginalsCopyProgress?
        var finished = false
        var stopped = false
        var summary = ""
        /// What was copied, once finished (also kept as a record when originals were among them).
        var record: PhotoCopyRecord?
    }

    /// "3 个 .xmp", "2 个 .acr/.xmp": sidecars counted, with the kinds among them.
    nonisolated static func sidecarCount(_ names: [String]) -> String {
        "\(names.count) 个 " + Set(names.map { "." + ($0 as NSString).pathExtension.lowercased() }).sorted().joined(separator: "/")
    }
    /// What a copy did, in one line. A sidecar that stayed behind is said apart from photos that did: adding the same
    /// photos again brings it.
    nonisolated static func summary(originals: Int, works: Int, sidecarsBrought: [String], stopped: Bool, failed: Int, sidecarsFailed: [String]) -> String {
        var parts: [String] = []
        if originals > 0 { parts.append("原片 \(originals) 张") }
        if works > 0 { parts.append("成片 \(works) 张") }
        var text = parts.isEmpty ? "" : "已复制" + parts.joined(separator: "、")
        if !sidecarsBrought.isEmpty { text += (text.isEmpty ? "" : " · ") + "已补上 " + sidecarCount(sidecarsBrought) }
        if text.isEmpty { text = "没有复制照片" }
        if stopped { text += " · 已停止，其余未复制" }
        if failed > 0 { text += " · \(failed) 个未能复制" }
        if !sidecarsFailed.isEmpty { text += " · " + sidecarCount(sidecarsFailed) + " 未能复制，再次添加这些原片可补上" }
        return text
    }

    @Published var pending: Pending?
    /// A short message after a drop or a choice that adds nothing (already added, no photos, ...): shown at the window's
    /// foot for a few seconds instead of an alert, which held the dragged files on screen until it was closed.
    @Published var notice: String?
    private var noticeTask: Task<Void, Never>?
    func show(_ message: String) {
        notice = message; noticeTask?.cancel()
        noticeTask = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { notice = nil } }
    }
    @Published var run: Run?
    /// Bumped when a copy finishes, so the background list knows it finished (rather than was dropped).
    @Published private(set) var completed = 0
    fileprivate let stop = StopFlag()
    /// Copies that brought originals, newest first: 整理's 记录 lists them (works alone show as 成片 already).
    @Published private(set) var records: [PhotoCopyRecord] = []
    private var recordsKey = ""
    func loadRecords(library: UUID?) {
        recordsKey = "photoCopies." + (library?.uuidString ?? "")
        records = UserDefaults.standard.data(forKey: recordsKey).flatMap { try? JSONDecoder().decode([PhotoCopyRecord].self, from: $0) } ?? []
    }
    fileprivate func finish(_ summary: String, stopped: Bool, record: PhotoCopyRecord?) {
        run?.finished = true; run?.stopped = stopped; run?.summary = summary; run?.record = record; completed += 1
        if let record, !record.originals.isEmpty {
            records.insert(record, at: 0); records = Array(records.prefix(100))
            if !recordsKey.isEmpty, let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: recordsKey) }
        }
    }
}

/// One copy into the photo folders: when, whose, where the copies went (paths inside each folder) and how big.
struct PhotoCopyRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let personID: UUID
    let originalsRoot: String?
    let originals: [String]
    let works: [String]
    let bytes: Int64
    /// Of the originals, the camera JPEG/HEIF copied beside their RAW: one photo in two files, counted once.
    var pairedFiles: Int? = nil
    var originalPhotos: Int { originals.count - (pairedFiles ?? 0) }
    var title: String { works.isEmpty ? "原片" : originals.isEmpty ? "成片" : "照片" }
    /// As 整理's other records: what is new first, then where it went.
    var detail: String {
        if works.isEmpty { return "新增 \(originalPhotos) 张 · 复制进原片总目录 · " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        if originals.isEmpty { return "新增 \(works.count) 张 · 复制进成片文件夹" }
        return "新增 原片 \(originalPhotos) 张、成片 \(works.count) 张"
    }
}

/// Asked from the main actor, read by the copy between files.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock(); private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ new: Bool) { lock.lock(); value = new; lock.unlock() }
}

extension AppModel {
    /// The originals folder set for a person on this Mac, if any.
    func originalsFolder(_ person: UUID) -> URL? {
        UserDefaults.standard.string(forKey: OutingsModel.originalsKey(library: snapshot?.manifest.libraryID, person: person)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Chooses a person's originals folder on this Mac (Settings and the copy window both offer it).
    func chooseOriginalsFolder(for person: UUID) async {
        let panel = NSOpenPanel()
        let name = snapshot?.people.first { $0.id == person }?.displayName ?? ""
        panel.title = "选择 \(name) 的原片总目录"
        panel.message = "原片按拍摄时间和 GPS 归入出行。"
        panel.prompt = "使用此目录"
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        guard await panel.begin() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: OutingsModel.originalsKey(library: snapshot?.manifest.libraryID, person: person))
        originalsRevision += 1
        if let store = try? await workspace.library() { await personalLifeDex.refreshOriginalCovers(store: store) }
        objectWillChange.send()
    }

    /// 添加原片…: choose RAW files, a card or folders; they all go to the originals folder (edited pictures are left out).
    func chooseOriginalsToAdd() async {
        let panel = NSOpenPanel()
        panel.title = "添加原片"
        panel.message = "复制到" + (currentPerspectivePerson.map { " \($0.displayName) 的" } ?? "") + "原片总目录，按拍摄日期分文件夹。可选择整张存储卡。"
        panel.prompt = "添加"
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        guard await panel.begin() == .OK else { return }
        await offerPhotoCopy(panel.urls, kind: .originals)
    }

    /// 添加成片…: choose pictures or folders; they all go to the works folder (RAW files are left out).
    func chooseWorksToAdd() async {
        let panel = NSOpenPanel()
        panel.title = "添加成片"
        panel.message = "复制到" + (currentPerspectivePerson.map { " \($0.displayName) 的" } ?? "") + "成片文件夹，按拍摄日期分文件夹。"
        panel.prompt = "添加"
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.allowedContentTypes = WorkFormats.typeIdentifiers.compactMap { UTType($0) } + [.folder]
        guard await panel.begin() == .OK else { return }
        await offerPhotoCopy(panel.urls, kind: .works)
    }

    /// Sorts the photos and asks before copying anything, saying where each group goes.
    func offerPhotoCopy(_ urls: [URL], kind: PhotoCopyStatus.Kind) async {
        guard let person = addingPersonID, let library = try? await workspace.library() else { return }
        let status = PhotoCopyStatus.shared
        guard status.run == nil || status.run?.finished == true else {
            status.show("正在复制上一批照片，请等它完成，或在左下角的后台任务里停止。"); return
        }
        let root = originalsFolder(person)
        let sorted = await Task.detached(priority: .userInitiated) { DroppedPhotos.sort(urls) }.value
        // 添加成片… takes no originals at all (its RAW files are only listed as left out).
        let fixed = kind == .originals ? sorted.originals + sorted.cameraPictures : kind == .works ? [] : sorted.originals
        let withLoose = sorted.originals + sorted.cameraPictures
        let worksFiles = kind == .works ? sorted.pairs + sorted.cameraPictures + sorted.editedPictures : sorted.cameraPictures + sorted.editedPictures
        let (plans, works): ((OriginalsCopyPlan, OriginalsCopyPlan), WorksFolderCopyPlan)
        do {
            plans = await Task.detached(priority: .userInitiated) { () -> (OriginalsCopyPlan, OriginalsCopyPlan) in
                (OriginalsCopier.plan(fixed, into: root), OriginalsCopier.plan(withLoose, into: root))
            }.value
            works = kind == .originals || worksFiles.isEmpty ? WorksFolderCopyPlan() : try await library.planWorksFolderCopy(worksFiles)
        } catch { status.show("无法读取所选照片：" + describe(error)); return }
        // A drop's loose pictures are taken as originals only when they all look like the camera's own.
        let looseAsOriginals = !sorted.cameraPictures.isEmpty && sorted.editedPictures.isEmpty
        let pending = PhotoCopyStatus.Pending(personID: person, kind: kind, sorted: sorted, originalsFixed: plans.0, originalsWithLoose: plans.1,
                                              works: works, looseAsOriginals: kind == .dropped && looseAsOriginals)
        guard pending.total > 0 || !pending.sidecars.isEmpty || (kind == .dropped && pending.looseCount > 0) else {
            let already = pending.alreadyIn
            if already > 0 { status.show(already == 1 ? "此照片已添加过，无需再复制。" : "这 \(already) 张照片都已添加过，无需再复制。") }
            else if kind == .originals, !sorted.editedPictures.isEmpty { status.show("所选照片都经过软件处理或不是相机直出，不算原片；可用“＋ 成片”添加。") }
            else if kind == .works, !sorted.raws.isEmpty { status.show("所选文件是 RAW，不是成片；可用“＋ 原片”添加。") }
            else { status.show(kind == .originals ? "所选文件中没有原片（RAW 或相机直出的 JPEG、HEIF）。" : "所选文件中没有可作成片的照片（支持 \(WorkFormats.names)）。") }
            return
        }
        status.run = nil; status.pending = pending
        openOrganize(.photos(kind))
    }

    /// Plans again after a folder was chosen in the window.
    func refreshPendingCopy() async {
        guard let pending = PhotoCopyStatus.shared.pending else { return }
        let choice = pending.looseAsOriginals
        let urls = pending.sorted.raws + pending.sorted.pairs + pending.sorted.cameraPictures + pending.sorted.editedPictures
        await offerPhotoCopy(urls, kind: pending.kind)
        if pending.kind == .dropped { PhotoCopyStatus.shared.pending?.looseAsOriginals = choice }
    }

    /// Copies what the window lists: originals first (they may be many GB; progress is shown, it can be stopped between
    /// files), then the works; then the originals folder is read again and the works folder looked through.
    func startPendingCopy() {
        let status = PhotoCopyStatus.shared
        // One copy at a time: a second start (a click passing through as the window comes forward) ran the same plan
        // twice side by side, each counting the other's files as 未能复制.
        guard let pending = status.pending, status.run == nil else { return }
        let person = pending.personID, originalsRoot = originalsFolder(person)
        let originals = pending.originals
        let worksFiles = pending.worksCount > 0 ? pending.works.files.map(\.url) : []
        status.stop.set(false)
        status.run = PhotoCopyStatus.Run()
        let stop = status.stop
        Task {
            var copied = OriginalsCopyResult(), failed: [String] = [], stopped = false, workPaths: [String] = []
            if let originalsRoot, !originals.isEmpty {
                copied = await Task.detached(priority: .userInitiated) {
                    OriginalsCopier.copy(originals, into: originalsRoot, progress: { progress in
                        Task { @MainActor in PhotoCopyStatus.shared.run?.progress = progress }
                    }, isCancelled: { stop.isSet })
                }.value
                failed = copied.failed; stopped = copied.stopped
                if copied.copied > 0 || !copied.sidecarsBrought.isEmpty { outingsModel.originalsAdded(to: originalsRoot) }
            }
            let originalPaths = copied.items.map { $0.folder + "/" + $0.name }
            var copiedWorks = 0
            if !stopped, !worksFiles.isEmpty, let library = try? await workspace.library() {
                do {
                    let result = try await library.copyIntoWorksFolder(worksFiles, personID: person)
                    copiedWorks = result.copied.count; failed += result.skipped; workPaths = result.copied
                    await scanWorksFolders(people: [person])
                } catch { failed.append(describe(error)) }
            }
            let pairs = Set(pending.sorted.pairs), pairedCopied = copied.items.filter { pairs.contains($0.source) }.count
            let summary = PhotoCopyStatus.summary(originals: copied.copied - pairedCopied, works: copiedWorks, sidecarsBrought: copied.sidecarsBrought,
                                                  stopped: stopped, failed: failed.count, sidecarsFailed: copied.sidecarsFailed)
            if copiedWorks > 0 { WorksFolderStatus.shared.copyMessage = "已复制 \(copiedWorks) 张" }
            // Sidecars alone bring no photo to look back at.
            let record = originalPaths.isEmpty && workPaths.isEmpty ? nil : PhotoCopyRecord(id: UUID(), date: Date(), personID: person, originalsRoot: originalsRoot?.path, originals: originalPaths, works: workPaths,
                                         bytes: copied.items.reduce(0) { $0 + $1.size },
                                         pairedFiles: pairedCopied)
            status.finish(summary, stopped: stopped, record: record)
        }
    }

    func stopPhotoCopy() { PhotoCopyStatus.shared.stop.set(true) }

}
