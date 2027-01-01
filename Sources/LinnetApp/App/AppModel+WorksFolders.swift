import AppKit
import UniformTypeIdentifiers
import Combine
import Foundation
import LinnetCore

/// Each person's works folder (成片文件夹) as last looked through: when, what changed, and whether it is being read now.
@MainActor final class WorksFolderStatus: ObservableObject {
    static let shared = WorksFolderStatus()
    struct Entry: Equatable {
        var scanning = false
        var scannedAt: Date?
        var result: WorksFolderScan?
        var error: String?
    }
    @Published private(set) var entries: [UUID: Entry] = [:]
    /// For 整理: each person's folder works and missing count, the days new works came in, the works not found, and
    /// the library's copies of works now read from a folder.
    @Published var summaries: [UUID: WorksFolderSummary] = [:]
    @Published var arrivals: [WorksArrival] = []
    @Published var missing: [Photo] = []
    /// The species each missing work was identified as (and whether it is that species' cover), shown before removing it.
    @Published var missingTaxa: [UUID: [IdentifiedPhotoTaxon]] = [:]
    @Published var leftovers: [LeftoverLibraryCopy] = []
    /// Works the last look did not find but held back from marking (so many went at once that it asks first), shown on
    /// 找不到的成片 as 待确认 until a look finds them again or the person marks them.
    @Published var held: [Photo] = []
    /// Works found in the folders at the last look (not counting those already marked not found): "共 N 张".
    var standing: Int { summaries.values.reduce(0) { $0 + $1.works - $1.missing } }
    @Published var copyMessage: String?
    /// A failure reading the works folders' state or moving copies away, shown on 整理's works folder page.
    @Published var notice: String?
    fileprivate var activation: AnyCancellable?
    fileprivate var disks: AnyCancellable?
    /// The look a library starts with; called off when another library is opened.
    fileprivate(set) var firstLook: Task<Void, Never>?
    /// A look when the app comes to the front waits at least this long after the last one.
    static let activationInterval: TimeInterval = 60

    func entry(_ person: UUID) -> Entry { entries[person] ?? Entry() }
    fileprivate func update(_ person: UUID, _ change: (inout Entry) -> Void) { var entry = entries[person] ?? Entry(); change(&entry); entries[person] = entry }
    /// Nothing of the library shown before stays on 整理.
    fileprivate func reset() {
        firstLook?.cancel(); firstLook = nil
        entries = [:]; summaries = [:]; arrivals = []; missing = []; missingTaxa = [:]; leftovers = []; held = []
        copyMessage = nil; notice = nil
    }
}

extension AppModel {
    /// The works folder set for a person on this Mac, if any.
    func worksFolder(_ person: UUID) -> URL? {
        UserDefaults.standard.string(forKey: Self.worksKey(library: snapshot?.manifest.libraryID, person: person)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Sets (or clears) a person's works folder on this Mac, then looks through it.
    func setWorksFolder(_ url: URL?, for person: UUID, scan: Bool = true) async {
        let key = Self.worksKey(library: snapshot?.manifest.libraryID, person: person)
        if let url { UserDefaults.standard.set(url.standardizedFileURL.path, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        guard let library = try? await workspace.library() else { return }
        await syncWorksFolders(library)
        WorksFolderStatus.shared.update(person) { $0 = .init() }
        objectWillChange.send()
        if url != nil, scan { await scanWorksFolders(people: [person]) } else { await reloadWorksFolderInfo() }
    }

    /// Chooses a person's works folder on this Mac (Settings and 整理 both offer it).
    func chooseWorksFolder(for person: UUID, scan: Bool = true) async {
        let panel = NSOpenPanel()
        let name = snapshot?.people.first { $0.id == person }?.displayName ?? ""
        panel.title = L("选择 \(name) 的成片文件夹")
        panel.message = L("其中的照片按拍摄时间和 GPS 归入出行。")
        panel.prompt = L("使用此文件夹")
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        guard await panel.begin() == .OK, let url = panel.url else { return }
        if let snapshot, url.standardizedFileURL.path.hasPrefix(snapshot.root.standardizedFileURL.path + "/") || url.standardizedFileURL == snapshot.root.standardizedFileURL {
            let alert = NSAlert.atlas(); alert.messageText = L("不能使用此文件夹"); alert.informativeText = L("成片文件夹不能在资料库之内。"); alert.runModal(); return
        }
        await setWorksFolder(url, for: person, scan: scan)
    }

    /// Looks through the works folders (everyone's, or the people given) and shows what changed. Run when the library
    /// opens, when the app comes back to the front (at most once a minute) and from 立即扫描. A look overtaken meanwhile,
    /// by another folder chosen for that person or another library opened, says nothing on 整理.
    func scanWorksFolders(people: [UUID]? = nil, markingMissing approved: Set<UUID> = []) async {
        guard let library = try? await workspace.library() else { return }
        let status = WorksFolderStatus.shared
        // A later look replaces what an earlier copy said in 待鉴定成片's folder line.
        status.copyMessage = nil
        var changed = false
        for person in people ?? (snapshot?.people.map(\.id) ?? []) {
            guard let folder = worksFolder(person), !status.entry(person).scanning else { continue }
            status.update(person) { $0.scanning = true }
            do {
                let result = try await library.scanWorksFolder(personID: person, markingMissing: approved)
                guard await isOpen(library) else { return }
                // Finished just before another folder was chosen, it still changed the library: the pages are read again.
                if result.added + result.relinked + result.adopted + result.updated + result.missing > 0 { changed = true }
                PhotoContents.shared.changed(result.updatedIDs)
                guard worksFolder(person) == folder else { continue }
                status.update(person) { $0 = .init(scanning: false, scannedAt: Date(), result: result, error: nil) }
            } catch {
                guard await isOpen(library) else { return }
                guard worksFolder(person) == folder, !(error is CancellationError) else { continue }
                let message = describe(error)
                status.update(person) { $0.scanning = false; $0.error = message; $0.scannedAt = Date() }
            }
        }
        if changed {
            // A work exported again stands for its species again only once it has been confirmed anew (its content is part of
            // what was confirmed): without this the species lost its photo, and with it its date, until the next refresh.
            await admitNewSpecies(library)
            await reloadPhotoLibrary()
            await reloadSpecies()
            await reloadReviewData()
            archiveDisplayRevision = UUID()
        }
        await reloadWorksFolderInfo()
    }

    private func isOpen(_ library: LibraryStore) async -> Bool { (try? await workspace.library()) === library }

    /// The people whose works folders 整理 shows: the member whose atlas is open (each member sees only their own).
    var worksFolderPeople: [Person] { currentPerspectivePerson.map { [$0] } ?? perspectivePeople }

    func reloadWorksFolderInfo() async {
        guard let library = try? await workspace.library() else { return }
        let people = worksFolderPeople.map(\.id), status = WorksFolderStatus.shared
        do {
            let summaries = try await library.worksFolderSummaries(personIDs: people)
            status.summaries = Dictionary(uniqueKeysWithValues: summaries.map { ($0.personID, $0) })
            status.arrivals = try await library.worksArrivals(personIDs: people)
            let missing = try await library.missingWorks(personIDs: people)
            var taxa: [UUID: [IdentifiedPhotoTaxon]] = [:]
            for photo in missing { taxa[photo.id] = try await library.photoDetail(id: photo.id).taxa }
            status.missing = missing
            status.missingTaxa = taxa
            let held = Set(people.flatMap { status.entry($0).result?.held ?? [] })
            status.held = held.isEmpty ? [] : try await library.photos(ids: held).filter { $0.metadata.deletedAt == nil }
                .sorted { (PhotoTimeline.captured($0) ?? "", $0.id.uuidString) > (PhotoTimeline.captured($1) ?? "", $1.id.uuidString) }
            // Each member sees only the copies of their own works.
            status.leftovers = try await library.leftoverLibraryCopies().filter { $0.personID.map(people.contains) ?? false }
        } catch { WorksFolderStatus.shared.notice = describe(error) }
    }

    /// Marks the works a look held back as not found, after the person confirmed: those they were shown and no others, and
    /// after a fresh look, so works back by now stay.
    func confirmMissingWorks(_ shown: Set<UUID>) async {
        let people = worksFolderPeople.map(\.id).filter { !(WorksFolderStatus.shared.entry($0).result?.held.isEmpty ?? true) }
        await scanWorksFolders(people: people, markingMissing: shown)
    }

    /// Moves the library's copies of works now read from a works folder to the Trash; says how many stayed because the
    /// folder's own file is not there, or not the same, any more.
    func trashLeftoverCopies() async {
        guard let library = try? await workspace.library() else { return }
        let paths = WorksFolderStatus.shared.leftovers.map(\.relativePath)
        WorksFolderStatus.shared.notice = nil
        do {
            let moved = try await library.trashLeftoverCopies(paths)
            if moved < paths.count { WorksFolderStatus.shared.notice = L("\(paths.count - moved) 张未移到废纸篓：成片文件夹中的照片已移动或有改动。") }
        } catch { WorksFolderStatus.shared.notice = describe(error) }
        await reloadWorksFolderInfo()
    }

    /// Takes works whose file is gone out of the library, the way 照片 removes photos: their species and covers come off
    /// with them, and 设置 → 已作废与已移除 brings them back. A later scan leaves a removed work's file alone.
    func removeMissingWorks(_ ids: [UUID]) async {
        guard !ids.isEmpty, !isBusy, let library = try? await workspace.library() else { return }
        // A long name is shortened in the middle, so the notice stays on one line ("20261118…DSC_1780.jpg").
        let names: [String] = WorksFolderStatus.shared.missing.filter { ids.contains($0.id) }.map { photo in
            let name = MissingWorksView.name(photo)
            return name.count > 24 ? "\(name.prefix(8))…\(name.suffix(12))" : name
        }
        isEditingArchive = true
        do {
            var tokens: [PhotoEditToken] = []
            for id in ids { tokens.append(try await library.photoDetail(id: id).editToken) }
            try await library.removePhotos(tokens, reason: L("找不到成片文件"))
            PhotoCopyStatus.shared.show((ids.count == 1 ? L("已移除 \(names.first ?? L("1 张成片"))") : L("已移除 \(ids.count) 张缺失的成片")) + L(" · 可在“设置 › 资料库”中恢复"))
        } catch { WorksFolderStatus.shared.notice = describe(error) }
        isEditingArchive = false
        await reloadWorksFolderInfo()
        await refresh()
    }

    /// The works folder of the person photos are added for: the member whose atlas is open, else the only member.
    var addingPersonID: UUID? { selectedPersonID ?? (perspectivePeople.count == 1 ? perspectivePeople.first?.id : nil) ?? defaultPhotographerID }


    /// The first step after a library becomes the open one, however it was opened (at launch, from 打开资料库…, a restored
    /// backup, the setup assistant), before any page reads it: it is told this Mac's works folders, so the works kept
    /// there can be read, and what 整理 said of the library before is gone. `watchPhotoFolders` follows once the pages
    /// are read.
    func connectLibrary() async throws -> LibraryStore {
        let library = try await workspace.library()
        // What is read of the originals is kept in the library that is open.
        OriginalsCache.keep(in: snapshot?.root)
        PlaceFinder.shared.offline = { [weak self] in (try? await self?.workspace.library().taxonomySyncSettings().offlineOnly) ?? true }
        WorksFolderStatus.shared.reset()
        PhotoCopyStatus.shared.loadRecords(library: snapshot?.manifest.libraryID)
        await syncWorksFolders(library)
        _ = try? await library.followNonBirdOriginals()
        return library
    }

    /// Looks through every member's originals folder, so photos put there in Finder show up by themselves.
    private func lookForOriginals() async {
        guard let snapshot else { return }
        await outingsModel.lookForOriginals(library: snapshot.manifest.libraryID, people: snapshot.people.map(\.id))
    }

    /// Called once the library is open: a first look through the works and originals folders now, and again whenever the
    /// app comes to the front, each at most once a minute.
    func watchPhotoFolders() {
        let status = WorksFolderStatus.shared
        if status.activation == nil {
            status.activation = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in
                guard let self else { return }
                let interval = WorksFolderStatus.activationInterval
                func due(_ last: Date?) -> Bool { last.map { Date().timeIntervalSince($0) >= interval } ?? true }
                if due(status.entries.values.compactMap(\.scannedAt).max()) { Task { await self.scanWorksFolders() } }
                if due(self.outingsModel.originalsLookedAt) { Task { await self.lookForOriginals() } }
                Task { await self.outingsModel.foldersMayHaveChanged() }
            }
            let disks = NSWorkspace.shared.notificationCenter
            status.disks = disks.publisher(for: NSWorkspace.didMountNotification).merge(with: disks.publisher(for: NSWorkspace.didUnmountNotification)).receive(on: RunLoop.main).sink { [weak self] _ in
                // Pictures of any page: the works' folder may be on it, whatever the open outing needs.
                PhotoContents.shared.disksChanged()
                guard let self else { return }
                Task { await self.outingsModel.foldersMayHaveChanged() }
                Task { await CardWatch.shared.look(in: self) }
            }
        }
        // One may have been put in before the app was opened.
        Task { await CardWatch.shared.look(in: self, counts: true) }
        status.firstLook = Task { await scanWorksFolders() }
        Task { await lookForOriginals() }
    }
}
