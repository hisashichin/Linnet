import AppKit
import Combine
import Foundation
import LinnetCore
import UniformTypeIdentifiers

/// Photos added from outside the photo folders: chosen or dropped on 添加, or chosen by a button elsewhere. They are copied or
/// moved into the member's originals folder (原片文件夹) or works folder (成片文件夹) by the day they were taken.
@MainActor final class PhotoCopyStatus: ObservableObject {
    static let shared = PhotoCopyStatus()

    /// How the photos came: a button elsewhere says what they are; on 添加 they are sorted by the app, and only JPEG/HEIF
    /// it cannot tell apart are asked about.
    enum Kind: Hashable { case originals, works, dropped }

    struct Pending: Identifiable {
        let id = UUID()
        let personID: UUID
        let kind: Kind
        let sorted: DroppedPhotos
        /// RAW files with their camera pictures (and, for 添加原片…, the loose camera pictures too).
        fileprivate(set) var originalsFixed: OriginalsPlan
        /// The same with the loose camera pictures added (a drop whose loose pictures are taken as originals).
        fileprivate(set) var originalsWithLoose: OriginalsPlan
        /// What the clocks of their cameras are put right to.
        fileprivate(set) var corrections: CaptureCorrections
        /// The pictures that would go to the works folder: all loose ones, or only the edited ones where the camera's own are
        /// taken as originals.
        fileprivate let allWorks: WorksFolderCopyPlan
        fileprivate let editedWorks: WorksFolderCopyPlan
        var works: WorksFolderCopyPlan { kind == .dropped && looseAsOriginals ? editedWorks : allWorks }
        /// Sorted by the app: whether the camera's own JPEG/HEIF without a RAW go to the originals (else the works).
        var looseAsOriginals: Bool
        /// Whether they are is asked first: nothing in the files tells a camera's JPEG to identify from one that is finished.
        var asksKind = false
        /// What becomes of the photos of a day (`AddedDay.id`) that belong to no outing by themselves, where the person chose.
        var choices: [String: AddedDay.Choice] = [:]
        /// Where the photos were taken an outing is made of.
        var spots = SpotPlaces()
        /// How the files could leave where they are, for each of the two folders they may go to.
        var originalsPlaces: Set<SourceDisposal> = []
        var worksPlaces: Set<SourceDisposal> = []
        /// 移动 is chosen (as the last time); it is only done where it can be.
        var wantsMove = false
        var places: Set<SourceDisposal> { (originals.items.isEmpty ? [] : originalsPlaces).union(worksCount > 0 ? worksPlaces : []) }
        /// Some of them are on a camera's memory card, which must stay in until they are copied.
        var isFromCard: Bool { places.contains(.card) }
        var canMove: Bool { places.contains(where: \.canMove) }
        var moves: Bool { wantsMove && canMove && !onlySidecars }
        private var plan: OriginalsPlan { kind == .dropped && looseAsOriginals ? originalsWithLoose : originalsFixed }
        var originals: OriginalsCopyPlan { plan.copy }
        /// The cameras of the originals to be added, the one with most photos first, and the time they span.
        var cameras: [CameraTimes] { plan.cameras }
        var worksCount: Int { works.files.count }
        var looseCount: Int { sorted.cameraPictures.count + sorted.editedPictures.count }
        /// Pictures left out where a button said what they are: edited ones among originals, RAW among finished photos.
        var skippedEdited: Int { kind == .originals ? sorted.editedPictures.count : 0 }
        var skippedRaws: Int { kind == .works ? sorted.raws.count : 0 }
        /// Photos there already, a RAW and its camera JPEG as one.
        var alreadyIn: Int { PhotoCopyStatus.shots(originals.present) + works.alreadyIn }
        /// Camera pictures left out as their RAW lies in a folder of the person's own.
        var withoutRaw: Int { originals.withoutRaw.count }
        var total: Int { originals.items.count + worksCount }
        /// Sidecars to bring to RAW files that are there already without them.
        var sidecars: [String] { originals.sidecars.map(\.name) }
        /// Nothing but those: the page speaks of them instead of photos.
        var onlySidecars: Bool { total == 0 && !sidecars.isEmpty }
        /// "12 张", or "3 个 .xmp" when only those are missing.
        var amount: String { onlySidecars ? PhotoCopyStatus.sidecarCount(sidecars) : L("\(photoCount) 张") }
        /// A RAW and its camera JPEG/HEIF of the same name are one photo in two files.
        var pairedFiles: Int { originals.companions(among: sorted.pairs).count }
        var photoCount: Int { total - pairedFiles }
    }

    /// A plan with what its page says of the cameras, worked out once.
    struct OriginalsPlan: Sendable {
        let copy: OriginalsCopyPlan
        let cameras: [CameraTimes]
        /// `after`: an earlier one of the same photos, which has read them.
        init(_ files: [URL], into root: URL?, corrections: CaptureCorrections, after: OriginalsPlan? = nil, progress: (@Sendable (Int, Int) -> Void)? = nil, isCancelled: @Sendable () -> Bool = { false }) {
            copy = OriginalsCopier.plan(files, into: root, corrections: corrections, known: after?.copy.facts ?? [:], found: after?.copy.found ?? .init(), progress: progress, isCancelled: isCancelled)
            cameras = CameraTimes.of(copy)
        }
    }

    struct Run: Equatable {
        var progress: OriginalsCopyProgress?
        var finished = false
        var stopped = false
        var summary = ""
        /// The photos that did not get across, to say which and why, and to try again.
        var failures: [PhotoCopyFailure] = []
        /// What was copied, once finished (also kept as a record when originals were among them).
        var record: PhotoCopyRecord?
        /// Where they went, known before the page says that they are in, or its list would come in a moment after it.
        var found: AddedWhereabouts?
        /// Moved rather than copied.
        var moving = false
        /// All are across, and are being put into their outings.
        var sorting = false
    }

    /// The photos waiting to be added by the day they were taken, with the outings they are told of by; nil while it is worked out.
    struct Days: Equatable {
        var days: [AddedDay]
        var outings: [OutingKey: Outing]
        /// The member's places so far, and the province and city each of `AddedDay.spots` is in by its position.
        var known: [PhotoPlace] = []
        var regions: [String: String] = [:], cities: [String: String] = [:]
        var count: Int { days.reduce(0) { $0 + $1.count } }
        /// Every place an outing could be made at, whatever is chosen for its day.
        var spots: [PhotoSpot] { days.filter(\.makesOuting).flatMap(\.spots) }
    }
    @Published fileprivate(set) var days: Days?
    var isAdding: Bool { run?.finished == false }
    func place(of spot: PhotoSpot) -> PhotoPlace { (pending?.spots ?? SpotPlaces()).place(of: spot, known: days?.known ?? [], mapped: days?.regions[spot.id], city: days?.cities[spot.id]) }
    /// Chosen for one, and for the others of the same place.
    func choose(_ place: PhotoPlace, better: (@MainActor () async -> PhotoPlace)?, for spot: PhotoSpot) {
        pending?.spots.choose(place, for: spot, among: days?.spots ?? [])
        guard let better, let id = pending?.id else { return }
        Task { let place = (place, await better()); if pending?.id == id { pending?.spots.refine(place.0, to: place.1) } }
    }
    /// The cities of the places that have no name from before, asked once for each place.
    fileprivate func readCities() async {
        guard let id = pending?.id, let days else { return }
        var asked: [PhotoSpot] = []
        for spot in days.spots where days.cities[spot.id] == nil && SpotPlaces.nearest(days.known, to: spot) == nil {
            guard let here = spot.position, !asked.contains(where: { $0.isSame(as: spot) }) else { continue }
            asked.append(spot)
            guard let city = await PlaceFinder.shared.city(here.0, here.1), pending?.id == id, run == nil else { continue }
            for one in [spot] + SpotPlaces.alike(spot, among: days.spots) { self.days?.cities[one.id] = city }
        }
    }

    /// How many photos these files are, a RAW and its camera JPEG as one.
    nonisolated static func shots(_ items: [OriginalsCopyPlan.Item]) -> Int { Set(items.map { $0.folder + "/" + ($0.name as NSString).deletingPathExtension.lowercased() }).count }
    /// "3 个 .xmp", "2 个 .acr/.xmp": sidecars counted, with the kinds among them.
    nonisolated static func sidecarCount(_ names: [String]) -> String {
        L("\(names.count) 个 \(sidecarKinds(names))")
    }
    /// Why photos did not get across, one line for each reason.
    nonisolated static func text(_ reason: PhotoCopyFailure.Reason) -> String {
        switch reason {
        case .noSpace: L("磁盘空间不足")
        case .sourceGone: L("找不到文件，存储卡或磁盘可能已断开")
        case .unreadable: L("无法读取文件")
        case .folderNotWritable: L("目标文件夹无法写入")
        case .nameTaken: L("目标文件夹中已有同名文件")
        case .other: L("写入时出错")
        }
    }
    /// "2 个视频（.mp4） · 1 个不支持的格式（.x3f） · 1 个空文件"; nil when nothing of the kind was among the files.
    nonisolated static func leftOut(_ sorted: DroppedPhotos) -> String? {
        var parts: [String] = []
        if !sorted.videos.isEmpty { parts.append(L("\(sorted.videos.count) 个视频（\(sidecarKinds(sorted.videos.map(\.path)))）")) }
        if !sorted.unsupported.isEmpty { parts.append(L("\(sorted.unsupported.count) 个不支持的格式（\(sidecarKinds(sorted.unsupported.map(\.path)))）")) }
        if !sorted.empty.isEmpty { parts.append(L("\(sorted.empty.count) 个空文件")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    nonisolated static func sidecarKinds(_ names: [String]) -> String {
        Set(names.map { "." + ($0 as NSString).pathExtension.lowercased() }).sorted().joined(separator: "/")
    }
    /// Where the sources are and what becomes of them, beside the choice 复制 | 移动. `present`: photos added before, whose
    /// sources go too.
    nonisolated static func moveNote(_ places: Set<SourceDisposal>, moving: Bool, present: Int = 0) -> String {
        guard places.contains(where: \.canMove) else {
            guard places.count == 1, let only = places.first else { return L("所在位置仅支持复制") }
            return switch only {
            case .card: L("相机存储卡仅支持复制")
            case .readOnly: L("所在磁盘为只读，仅支持复制")
            case .noTrash: L("所在磁盘没有废纸篓，仅支持复制")
            default: L("照片已位于照片文件夹中，仅支持复制")
            }
        }
        guard moving else { return L("原文件保留在原位置") }
        var text = places.contains(.trash) ? L("复制并校验后，原文件移到废纸篓") : L("直接移至目标文件夹，不占用额外空间")
        if present > 0 { text += L("；已添加过的 \(present) 张，原文件移到废纸篓") }
        if places.contains(where: { !$0.canMove }) { text += L("；部分照片所在位置仅支持复制") }
        return text
    }
    /// What a copy did, in one line. A sidecar that stayed behind is said apart from photos that did: adding the same
    /// photos again brings it. `kept`: photos that were to be moved and are in their folder, but whose source stays.
    nonisolated static func summary(originals: Int, works: Int, sidecarsBrought: [String], stopped: Bool, failed: Int, sidecarsFailed: [String],
                                    moving: Bool = false, trashed: Bool = false, kept: Int = 0) -> String {
        var parts: [String] = []
        if originals > 0 { parts.append(L("原片 \(originals) 张")) }
        if works > 0 { parts.append(L("成片 \(works) 张")) }
        let brought = parts.joined(separator: L("、"))
        var text = parts.isEmpty ? "" : moving ? L("已移动\(brought)") : L("已复制\(brought)")
        if !sidecarsBrought.isEmpty { text += (text.isEmpty ? "" : " · ") + L("已补全 \(sidecarCount(sidecarsBrought))") }
        if text.isEmpty { text = moving ? L("没有移动照片") : L("没有复制照片") }
        if trashed { text += L(" · 原文件已移到废纸篓") }
        if kept > 0 { text += L(" · 其中 \(kept) 张的原文件保留在原位置") }
        if stopped { text += moving ? L(" · 已停止，其余未移动") : L(" · 已停止，其余未复制") }
        if failed > 0 { text += moving ? L(" · \(failed) 个未能移动") : L(" · \(failed) 个未能复制") }
        if !sidecarsFailed.isEmpty { text += " · " + (moving ? L("\(sidecarCount(sidecarsFailed)) 未能移动，保留在原位置") : L("\(sidecarCount(sidecarsFailed)) 未能复制，重新添加这些原片即可补全")) }
        return text
    }

    @Published var pending: Pending? { didSet { if pending?.id != oldValue?.id { days = nil }; if pending == nil, readsAgain { cancelReading() } } }
    /// Photos just chosen are being read, to sort them and plan where they go.
    @Published private(set) var reading: Kind? { didSet { if reading == nil { compared = nil } } }
    /// Set when that reading is given up: whatever still comes of it is not wanted.
    private var readingStop: StopFlag?
    /// Its page was opened, or was the one the photos were chosen on.
    fileprivate var showsReading = false
    /// They were chosen on the page of the batch before them, which is there again where nothing comes of these.
    fileprivate var followsBatch = false
    /// They are the batch that waits, read once more for the folder just chosen: given up with it.
    fileprivate(set) var readsAgain = false
    func beginReading(_ kind: Kind, followsBatch: Bool = false, again: Bool = false) -> StopFlag {
        let stop = StopFlag(); readingStop = stop; reading = kind; showsReading = false; self.followsBatch = followsBatch; readsAgain = again; return stop
    }
    /// Another may have begun since, after this one was given up.
    func endReading(_ stop: StopFlag) { if readingStop === stop { readingStop = nil; reading = nil; readsAgain = false } }
    func cancelReading() { readingStop?.set(true); readingStop = nil; readsAgain = false; if reading != nil { reading = nil } }
    /// While they are read: how many of those that may be in the originals folder already were compared with what is there.
    @Published fileprivate(set) var compared: Compared?
    struct Compared: Equatable { let done: Int, total: Int }
    /// Told from wherever they are compared, about a hundred times in all.
    fileprivate nonisolated static let compares: @Sendable (Int, Int) -> Void = { done, total in
        guard done == total || done % max(1, total / 100) == 0 else { return }
        Task { @MainActor in if shared.reading != nil, done >= shared.compared?.done ?? 0 || total != shared.compared?.total { shared.compared = .init(done: done, total: total) } }
    }
    /// 复制 or 移动 as last chosen, kept apart for originals and works.
    static func movesKey(_ originals: Bool) -> String { originals ? "import.moves.originals" : "import.moves.works" }
    func choose(moving: Bool) {
        guard let pending else { return }
        self.pending?.wantsMove = moving
        if !pending.originals.items.isEmpty { UserDefaults.standard.set(moving, forKey: Self.movesKey(true)) }
        if pending.worksCount > 0 { UserDefaults.standard.set(moving, forKey: Self.movesKey(false)) }
    }
    /// A short message after a drop or a choice that adds nothing (already added, no photos, ...): shown at the window's
    /// foot for a few seconds instead of an alert, which held the dragged files on screen until it was closed.
    @Published var notice: String?
    private var noticeTask: Task<Void, Never>?
    private var noticeStays = false
    /// `stays`: until it is closed, for something that must not be missed.
    func show(_ message: String, stays: Bool = false) {
        // One that must not be missed gives way only to another such.
        guard stays || !noticeStays || notice == nil else { return }
        notice = message; noticeStays = stays; noticeTask?.cancel()
        guard !stays else { return }
        noticeTask = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { notice = nil } }
    }
    /// A clock was just put right, and where each photo goes is worked out again: nothing is copied until it is.
    @Published fileprivate(set) var replans = false
    @Published var run: Run?
    /// Bumped when a copy finishes, so the background list knows it finished (rather than was dropped).
    @Published private(set) var completed = 0
    fileprivate let stop = StopFlag()
    /// Copies that brought originals, newest first: 整理's 记录 lists them (works alone show as 成片 already).
    @Published private(set) var records: [PhotoCopyRecord] = [] {
        didSet { worksToldOf = Dictionary(records.map { ($0.personID, Set($0.works.map(\.precomposedStringWithCanonicalMapping))) }) { $0.union($1) } }
    }
    /// The finished photos that came in with them, by member.
    private var worksToldOf: [UUID: Set<String>] = [:]
    /// Finished photos new in the works folders, without those told of with the originals they came in with.
    func arrivals(_ all: [WorksArrival]) -> [WorksArrival] { all.compactMap { $0.without(worksToldOf[$0.personID] ?? []) } }
    private var recordsKey = ""
    func loadRecords(library: UUID?) {
        recordsKey = "photoCopies." + (library?.uuidString ?? "")
        records = UserDefaults.standard.data(forKey: recordsKey).flatMap { try? JSONDecoder().decode([PhotoCopyRecord].self, from: $0) } ?? []
    }
    /// The finished batch is put away, for the next one.
    /// Nothing waits to be confirmed or is being read or added; a batch that is through is only there to be looked at.
    var isFree: Bool { reading == nil && (pending == nil || run?.finished == true) }
    func clearFinished() { if run?.finished == true { pending = nil; run = nil } }
    /// As Finder lists them, so that one can be looked up; they come in the order in which the files were found and copied.
    nonisolated static func inOrder(_ failures: [PhotoCopyFailure]) -> [PhotoCopyFailure] {
        failures.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.source.path < $1.source.path : order == .orderedAscending
        }
    }
    fileprivate func finish(_ summary: String, stopped: Bool, failures: [PhotoCopyFailure], record: PhotoCopyRecord?) {
        run?.finished = true; run?.stopped = stopped; run?.summary = summary; run?.failures = Self.inOrder(failures); run?.record = record
        // With photos left behind it is no finished task: no blue check for it.
        if failures.isEmpty { completed += 1 }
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
    /// Moved into the folders rather than copied.
    var moved: Bool? = nil
    /// Of both, those that name no shooting time: the folder each lies in is not the day it was taken.
    var undated: [String]? = nil
    var originalPhotos: Int { originals.count - (pairedFiles ?? 0) }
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
        panel.title = L("选择 \(name) 的原片文件夹")
        panel.message = L("原片按拍摄时间和 GPS 归入出行。")
        panel.prompt = L("使用此文件夹")
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        guard await panel.begin() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: OutingsModel.originalsKey(library: snapshot?.manifest.libraryID, person: person))
        originalsRevision += 1
        if let store = try? await workspace.library() { await personalLifeDex.refreshOriginalCovers(store: store) }
        objectWillChange.send()
    }

    /// 选择照片…: a card, folders or photos of either kind; the app tells which is which.
    func choosePhotosToAdd() async {
        let panel = NSOpenPanel()
        panel.title = L("添加照片")
        panel.message = L("可选择存储卡、文件夹，或几张照片。")
        panel.prompt = L("添加")
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        guard await panel.begin() == .OK else { return }
        await offerPhotoCopy(panel.urls, kind: .dropped)
    }

    /// 添加原片…: choose RAW files, a card or folders; they all go to the originals folder (edited pictures are left out).
    func chooseOriginalsToAdd() async {
        let panel = NSOpenPanel()
        panel.title = L("添加原片")
        panel.message = (currentPerspectivePerson.map { L("添加到 \($0.displayName) 的原片文件夹，按拍摄日期分文件夹。可选择整张存储卡。") } ?? L("添加到原片文件夹，按拍摄日期分文件夹。可选择整张存储卡。"))
        panel.prompt = L("添加")
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        guard await panel.begin() == .OK else { return }
        await offerPhotoCopy(panel.urls, kind: .originals)
    }

    /// 添加成片…: choose pictures or folders; they all go to the works folder (RAW files are left out).
    func chooseWorksToAdd() async {
        let panel = NSOpenPanel()
        panel.title = L("添加成片")
        panel.message = (currentPerspectivePerson.map { L("添加到 \($0.displayName) 的成片文件夹，按拍摄日期分文件夹。") } ?? L("添加到成片文件夹，按拍摄日期分文件夹。"))
        panel.prompt = L("添加")
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.allowedContentTypes = WorkFormats.typeIdentifiers.compactMap { UTType($0) } + [.folder]
        guard await panel.begin() == .OK else { return }
        await offerPhotoCopy(panel.urls, kind: .works)
    }

    /// Sorts the photos and asks before copying anything, saying where each group goes.
    /// `goesOn`: the page already says that they are being read (`addPhotos(from:)`). `again`: they are the batch that waits.
    /// False where these are not what waits after it: given up, all there already, or nothing that can be added.
    @discardableResult func offerPhotoCopy(_ urls: [URL], kind: PhotoCopyStatus.Kind, goesOn: StopFlag? = nil, again: Bool = false) async -> Bool {
        guard let person = addingPersonID, let library = try? await workspace.library() else { return false }
        let status = PhotoCopyStatus.shared
        guard status.run == nil || status.run?.finished == true else {
            status.show(L("正在添加上一批照片，请待其完成或在后台任务中停止。")); return false
        }
        // A second batch waits for the first to be read: one place to look through and confirm them.
        guard goesOn != nil || status.reading == nil else { status.show(L("正在读取所选照片，请稍候。")); return false }
        var kind = kind
        let stop = goesOn ?? status.beginReading(kind, followsBatch: showsPhotosFlow, again: again); defer { status.endReading(stop) }
        status.showsReading = goesOn != nil || showsPhotosFlow
        // A card takes a while to read. Until then nothing moved, and it looked as if the click had done nothing.
        let waiting = Task { [kind] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled, !stop.isSet, !status.showsReading { openOrganize(.photos(kind)); status.showsReading = true }
        }
        defer { waiting.cancel() }
        let compares: @Sendable (Int, Int) -> Void = { if !stop.isSet { PhotoCopyStatus.compares($0, $1) } }
        let root = originalsFolder(person)
        let sorted = await Task.detached(priority: .userInitiated) { DroppedPhotos.sort(urls) { stop.isSet } }.value
        guard !stop.isSet else { return false }
        // Only photos of the other kind than the button said: they are taken for what they are.
        if kind == .originals ? sorted.originals.isEmpty && sorted.cameraPictures.isEmpty && !sorted.editedPictures.isEmpty
            : kind == .works && !sorted.raws.isEmpty && sorted.pairs.isEmpty && sorted.cameraPictures.isEmpty && sorted.editedPictures.isEmpty { kind = .dropped }
        // 添加成片 takes no originals at all (its RAW files are only listed as left out).
        let fixed = kind == .originals ? sorted.originals + sorted.cameraPictures : kind == .works ? [] : sorted.originals
        let withLoose = sorted.originals + sorted.cameraPictures
        let worksFiles = kind == .works ? sorted.pairs + sorted.cameraPictures + sorted.editedPictures : sorted.cameraPictures + sorted.editedPictures
        let (plans, works): ((PhotoCopyStatus.OriginalsPlan, PhotoCopyStatus.OriginalsPlan), WorksFolderCopyPlan)
        let corrections: CaptureCorrections
        do {
            corrections = try await library.captureCorrections(personID: person)
            plans = await Task.detached(priority: .userInitiated) {
                let first = PhotoCopyStatus.OriginalsPlan(fixed, into: root, corrections: corrections, progress: compares) { stop.isSet }
                return (first, fixed == withLoose ? first : PhotoCopyStatus.OriginalsPlan(withLoose, into: root, corrections: corrections, after: first, progress: compares) { stop.isSet })
            }.value
            guard !stop.isSet else { return false }
            works = kind == .originals || worksFiles.isEmpty ? WorksFolderCopyPlan() : try await library.planWorksFolderCopy(worksFiles) { stop.isSet }
        } catch { if !stop.isSet { status.show(L("无法读取所选照片：") + describe(error)) }; return false }
        let keeping = await photoFolders(), worksRoot = worksFolder(person)
        let places = await Task.detached(priority: .userInitiated) { () -> (Set<SourceDisposal>, Set<SourceDisposal>) in
            (SourcePlaces(destination: root, keeping: keeping).disposals(of: withLoose), SourcePlaces(destination: worksRoot, keeping: keeping).disposals(of: worksFiles))
        }.value
        guard !stop.isSet else { return false }
        // The camera's own pictures are originals beside RAW files and on a card; on their own they may as well be finished ones.
        let edited = Set(sorted.editedPictures)
        var editedWorks = works; editedWorks.files.removeAll { !edited.contains($0.url) }; editedWorks.present.removeAll { !edited.contains($0.url) }
        var pending = PhotoCopyStatus.Pending(personID: person, kind: kind, sorted: sorted, originalsFixed: plans.0, originalsWithLoose: plans.1, corrections: corrections,
                                              allWorks: works, editedWorks: editedWorks, looseAsOriginals: kind == .dropped && !sorted.cameraPictures.isEmpty, originalsPlaces: places.0, worksPlaces: places.1)
        pending.asksKind = kind == .dropped && !sorted.cameraPictures.isEmpty && sorted.originals.isEmpty && !places.0.contains(.card)
        pending.wantsMove = UserDefaults.standard.bool(forKey: PhotoCopyStatus.movesKey(!pending.originals.items.isEmpty))
        // Which kind loose pictures are matters no more once the very same files are in one folder or the other.
        let loose = sorted.cameraPictures + sorted.editedPictures, there = Set(plans.1.copy.present.map(\.source) + works.present.map(\.url))
        let hasAll = kind == .dropped && plans.0.copy.isEmpty && !loose.isEmpty && loose.allSatisfy(there.contains)
        guard !hasAll, pending.total > 0 || !pending.sidecars.isEmpty || (kind == .dropped && pending.looseCount > 0) else {
            let already = hasAll ? PhotoCopyStatus.shots(plans.0.copy.present) + loose.count : pending.alreadyIn
            // Said with it, or a card with only these left would look as if everything on it were safe.
            let left = (PhotoCopyStatus.leftOut(sorted).map { L("另有 \($0) 未添加，请另行保存。") } ?? "") + (pending.withoutRaw > 0 ? L("另有 \(pending.withoutRaw) 个 JPEG、HEIF 未添加，RAW 已在原片文件夹中。") : "")
            if already > 0 { status.show(already == 1 ? L("此照片已添加过，无需再次添加。") + left : L("此 \(already) 张照片均已添加过，无需再次添加。") + left) }
            else { status.show((urls.count == 1 && MemoryCard(at: urls[0]) != nil ? L("存储卡中没有照片。") : L("所选文件中没有可添加的照片。")) + left) }
            // All of the waiting batch turned out to be in the folder just chosen for it: it waits no more, or it would be copied beside itself.
            if again { status.pending = nil }
            // Shown while the files were read; with nothing to add there is nothing to show.
            if showsPhotosFlow, status.pending == nil || !status.followsBatch { leaveBatch() }
            return false
        }
        status.run = nil; status.pending = pending
        // Gone to another page while they were read: that one stays, and they wait on 添加.
        if status.showsReading, !showsPhotosFlow {
            if selection != .inbox || organizeSection != nil { status.show(L("\(pending.photoCount) 张照片等待添加，可在“添加”中继续。")) }
        } else { openOrganize(.photos(kind)) }
        return true
    }
    /// The page of the photos on their way in is the one in sight.
    var showsPhotosFlow: Bool { if selection == .inbox, case .photos = organizeSection { true } else { false } }
    /// The photos just chosen are given up while they are read. Chosen on the page of a batch before them, as those that failed and
    /// are tried again, that one is there to look at once more.
    func cancelPhotoReading() {
        let status = PhotoCopyStatus.shared, returns = status.followsBatch && status.pending != nil
        status.cancelReading()
        if !returns, showsPhotosFlow { leaveBatch() }
    }

    /// Puts one camera's clock right for the photos about to be added (0 takes it back), and works out again where they go.
    func correctPendingClock(_ camera: String, by seconds: Int) async {
        let status = PhotoCopyStatus.shared
        guard var pending = status.pending, status.run == nil, !status.replans else { return }
        status.replans = true; defer { status.replans = false }
        pending.corrections.shifts[camera] = seconds
        let corrections = pending.corrections, root = originalsFolder(pending.personID), sorted = pending.sorted, before = pending.originalsWithLoose
        let fixed = pending.kind == .originals ? sorted.originals + sorted.cameraPictures : pending.kind == .works ? [] : sorted.originals, withLoose = sorted.originals + sorted.cameraPictures
        let plans = await Task.detached(priority: .userInitiated) {
            let first = PhotoCopyStatus.OriginalsPlan(fixed, into: root, corrections: corrections, after: before)
            return (first, fixed == withLoose ? first : PhotoCopyStatus.OriginalsPlan(withLoose, into: root, corrections: corrections, after: before))
        }.value
        guard status.pending?.id == pending.id, status.run == nil else { return }
        status.pending?.corrections = corrections; status.pending?.originalsFixed = plans.0; status.pending?.originalsWithLoose = plans.1
        await sortPendingDays()
    }

    /// Sorts the waiting photos by day and finds the outings they go to.
    func sortPendingDays() async {
        let status = PhotoCopyStatus.shared
        guard let pending = status.pending, status.run == nil, !pending.asksKind, let library = try? await workspace.library() else { return }
        let outings = (try? await library.outings(personID: pending.personID)) ?? []
        let originals = pending.originals, pairs = pending.sorted.pairs, works = pending.works.files.map(\.url), today = OutingsModel.today()
        let days = await Task.detached(priority: .userInitiated) { AddedDay.sort(originals: originals, pairs: pairs, works: works, outings: outings, today: today) }.value
        guard status.pending?.id == pending.id, status.pending?.looseAsOriginals == pending.looseAsOriginals, status.run == nil, !Task.isCancelled else { return }
        let spots = days.filter(\.makesOuting).flatMap(\.spots)
        let regions = await Task.detached(priority: .userInitiated) { spots.reduce(into: [String: String]()) { found, spot in found[spot.id] = spot.position.flatMap { ProvinceShapes.code(latitude: $0.0, longitude: $0.1) }.map(OutingRegions.eBirdCode(shape:)) } }.value
        guard status.pending?.id == pending.id, status.pending?.looseAsOriginals == pending.looseAsOriginals, status.run == nil, !Task.isCancelled else { return }
        status.days = .init(days: days, outings: Dictionary(outings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), known: PhotoPlace.known(from: outings), regions: regions, cities: status.days?.cities ?? [:])
        Task { await status.readCities() }
    }

    /// Plans again after a folder was chosen in the window.
    func refreshPendingCopy() async {
        let status = PhotoCopyStatus.shared
        guard let pending = status.pending else { return }
        // Another folder chosen while they are read for the one before.
        if status.readsAgain { status.cancelReading() }
        let choice = pending.looseAsOriginals, asks = pending.asksKind, moving = pending.wantsMove, shifts = pending.corrections.shifts, choices = pending.choices, spots = pending.spots
        let urls = pending.sorted.raws + pending.sorted.pairs + pending.sorted.cameraPictures + pending.sorted.editedPictures
        // Given up meanwhile, what was set for them is not for whatever waits now.
        guard await offerPhotoCopy(urls, kind: pending.kind, again: true) else { return }
        if pending.kind == .dropped { status.pending?.looseAsOriginals = choice; status.pending?.asksKind = asks }
        status.pending?.choices = choices; status.pending?.spots = spots
        status.pending?.wantsMove = moving
        for (camera, seconds) in shifts { await correctPendingClock(camera, by: seconds) }
    }

    /// Every folder the app reads photos from, and the library: files in them stay where they are when they are added
    /// somewhere else.
    private func photoFolders() async -> [URL] {
        let people = snapshot?.people.map(\.id) ?? []
        let chosen = people.flatMap { outingsModel.allFolders($0).values.flatMap { $0 } }.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        let library = snapshot.map { [$0.root] } ?? []
        return people.compactMap(originalsFolder) + people.compactMap(worksFolder) + chosen + library
    }

    /// Tries the photos that did not get across once more, from where they came: planned again, so what is there by now is left alone.
    func retryFailedCopy() async {
        let status = PhotoCopyStatus.shared
        guard let pending = status.pending, let failures = status.run?.failures, !failures.isEmpty else { return }
        guard await offerPhotoCopy(failures.map(\.source), kind: pending.kind) else { return }
        if pending.kind == .dropped { status.pending?.looseAsOriginals = pending.looseAsOriginals; status.pending?.asksKind = false }
        status.pending?.choices = pending.choices; status.pending?.spots = pending.spots
    }

    /// Copies what the window lists: originals first (they may be many GB; progress is shown, it can be stopped between
    /// files), then the works; then the originals folder is read again and the works folder looked through.
    func startPendingCopy() {
        let status = PhotoCopyStatus.shared
        // One copy at a time: a second start (a click passing through as the window comes forward) ran the same plan
        // twice side by side, each counting the other's files as 未能复制.
        // Nor while photos are read: what comes of that takes this batch's place.
        guard let pending = status.pending, status.run == nil, status.reading == nil, !status.replans else { return }
        let person = pending.personID, originalsRoot = originalsFolder(person)
        let originals = pending.originals
        let worksFiles = pending.worksCount > 0 ? pending.works.files.map(\.url) : []
        let moves = pending.moves, worksRoot = worksFolder(person)
        let choices = Dictionary(uniqueKeysWithValues: (status.days?.days ?? []).filter { $0.left > 0 }.map { ($0.id, pending.choices[$0.id] ?? $0.preset) })
        let places = (status.days?.days ?? []).filter { choices[$0.id] == .create }.flatMap(\.spots).map { (spot: $0, place: status.place(of: $0)) }
        status.stop.set(false)
        status.run = PhotoCopyStatus.Run(moving: moves)
        // They are not given up any more: another batch begun from their last page is begun on 添加.
        organizeOrigin = nil
        let stop = status.stop
        Task {
            var copied = OriginalsCopyResult(), failures: [PhotoCopyFailure] = [], stopped = false, workPaths: [String] = [], undated: [String] = [], worksGone = 0, trashed = false
            let keeping = moves ? await photoFolders() : []
            if let originalsRoot, !originals.isEmpty {
                do { try await workspace.library().keepCaptureTimes(of: originals, personID: person) }
                catch {
                    // Without them the photos would lie under one day and be shown at another.
                    status.run = nil; status.show(describe(error), stays: true); return
                }
                copied = await Task.detached(priority: .userInitiated) {
                    OriginalsCopier.copy(originals, into: originalsRoot, moving: moves ? SourcePlaces(destination: originalsRoot, keeping: keeping) : nil, progress: { progress in
                        Task { @MainActor in PhotoCopyStatus.shared.run?.progress = progress }
                    }, isCancelled: { stop.isSet })
                }.value
                failures = copied.failures; stopped = copied.stopped; trashed = copied.usedTrash
                await outingsModel.writeCaptureTimes(person, in: self)
                if copied.copied > 0 || !copied.sidecarsBrought.isEmpty { outingsModel.originalsAdded(to: originalsRoot) }
            }
            let originalPaths = copied.items.map { $0.folder + "/" + $0.name }
            undated = copied.items.filter(\.undated).map { $0.folder + "/" + $0.name }
            var copiedWorks = 0
            if !stopped, !worksFiles.isEmpty, let library = try? await workspace.library() {
                do {
                    let result = try await library.copyIntoWorksFolder(worksFiles, present: moves ? pending.works.present.map(\.url) : [], personID: person,
                                                                       moving: moves ? SourcePlaces(destination: worksRoot, keeping: keeping) : nil)
                    worksGone = result.sourcesGone.count; trashed = trashed || result.usedTrash
                    copiedWorks = result.copied.count; workPaths = result.copied; undated += result.undated
                    failures += result.failures + result.skipped.map { name in
                        PhotoCopyFailure(source: worksFiles.first { $0.lastPathComponent == name } ?? URL(fileURLWithPath: name), name: name, reason: .unreadable)
                    }
                    await scanWorksFolders(people: [person])
                } catch { failures += worksFiles.map { PhotoCopyFailure(source: $0, name: $0.lastPathComponent, reason: error as? WorksFolderError == .folderUnavailable ? .folderNotWritable : .other) } }
            }
            let pairs = originals.companions(among: pending.sorted.pairs), pairedCopied = copied.items.filter { pairs.contains($0.source) }.count
            let originalsGone = copied.sourcesGone.filter { !pairs.contains($0) }.count
            let summary = PhotoCopyStatus.summary(originals: copied.copied - pairedCopied, works: copiedWorks, sidecarsBrought: copied.sidecarsBrought,
                                                  stopped: stopped, failed: failures.count, sidecarsFailed: copied.sidecarsFailed, moving: moves, trashed: trashed,
                                                  kept: moves ? max(0, copied.copied - pairedCopied - originalsGone) + copiedWorks - worksGone : 0)
            if copiedWorks > 0 { WorksFolderStatus.shared.copyMessage = moves ? L("已移动 \(copiedWorks) 张") : L("已复制 \(copiedWorks) 张") }
            if !originalPaths.isEmpty || !workPaths.isEmpty {
                status.run?.sorting = true
                await outingsModel.settle(originals: originalPaths, works: workPaths, root: originalsRoot, person: person, choices: choices, places: places, in: self)
            }
            // Sidecars alone bring no photo to look back at.
            let record = originalPaths.isEmpty && workPaths.isEmpty ? nil : PhotoCopyRecord(id: UUID(), date: Date(), personID: person, originalsRoot: originalsRoot?.path, originals: originalPaths, works: workPaths,
                                         bytes: copied.items.reduce(0) { $0 + $1.size },
                                         pairedFiles: pairedCopied, moved: moves ? true : nil, undated: undated.isEmpty ? nil : undated)
            if let record { status.run?.found = await outingsModel.whereabouts(of: AddedPhotos(record), in: self, fresh: true) }
            status.finish(summary, stopped: stopped, failures: failures, record: record)
            // Seen on 整理's page; from any other page it is said over it, and stays until it is closed.
            if !failures.isEmpty, selection != .inbox {
                status.show(moves ? L("\(failures.count) 张照片未能移动，保留在原位置。原因见“添加”。") : L("\(failures.count) 张照片未能复制，请先不要清空存储卡。原因见“添加”。"), stays: true)
            }
        }
    }

    func stopPhotoCopy() { PhotoCopyStatus.shared.stop.set(true) }

}
