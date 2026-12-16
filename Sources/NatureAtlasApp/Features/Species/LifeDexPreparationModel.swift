import AppKit
import NatureAtlasCore
import SwiftUI

enum LifeDexReviewCategory: String, CaseIterable, Identifiable {
    case pending, verified, test, uncertain, dates, concepts, all
    var id: String { rawValue }
    var title: String {
        switch self { case .pending: "未审核"; case .verified: "已审核"; case .test: "测试数据"; case .uncertain: "物种与归属"; case .dates: "日期问题"; case .concepts: "分类概念"; case .all: "全部证据" }
    }
    func matches(_ record: LifeDexReviewRecord) -> Bool {
        let reasons = Set(record.issues.map(\.reason))
        switch self {
        case .all: return true
        case .pending: return !reasons.isDisjoint(with: ["provenance_unreviewed", "provenance_review_required", "evidence_changed_since_review"])
        case .verified: return record.assessment?.disposition == .verified && record.issues.isEmpty
        case .test: return !reasons.isDisjoint(with: ["test_owner", "test_taxon", "excluded_test"])
        case .uncertain: return !reasons.isDisjoint(with: ["unknown_owner", "identification_unconfirmed", "not_accepted_species", "taxon_unavailable", "photo_unavailable", "source_identity_conflict"])
        case .dates: return !reasons.isDisjoint(with: ["missing_date", "date_conflict"])
        case .concepts: return !reasons.isDisjoint(with: ["concept_change", "taxon_identity_conflict"])
        }
    }
    static func message(_ reason: String) -> String {
        ["provenance_unreviewed": "尚未确认个人证据资格", "provenance_review_required": "证据资格待重新审核", "evidence_changed_since_review": "审核后来源或归属发生变化",
         "test_owner": "测试归属，暂不收录", "test_taxon": "演示分类，暂不收录", "excluded_test": "已排除的测试数据",
         "unknown_owner": "实际观察者或摄影师未明确", "identification_unconfirmed": "物种鉴定尚未确认", "not_accepted_species": "尚未确认到有效物种",
         "taxon_unavailable": "分类记录不可用", "photo_unavailable": "照片文件未就绪", "source_identity_conflict": "来源标识与物种信息矛盾",
         "missing_date": "缺少可靠日期", "date_conflict": "同一证据的日期相互矛盾", "concept_change": "分类拆分或合并待裁定",
         "taxon_identity_conflict": "分类概念存在身份冲突", "no_current_verified_evidence": "当前证据失效，原编号保留"][reason] ?? "需要进一步核对"
    }
}

extension LifeDexReviewRecord {
    var displayTitle: String {
        if let photo { return photo.fields.originalFilename }
        return taxa.first?.fields.displayName(preferredLanguages: [.chinese, .japanese, .english]) ?? observation?.fields.originalCommonName ?? observation?.fields.originalScientificName ?? "未鉴定的观察"
    }
    var displayDate: String { observation?.fields.observedOn ?? photo?.fields.correctedCaptureLocal ?? photo?.fields.captureLocal ?? "日期缺失" }
    var ownerSummary: String { owners.isEmpty ? "归属未明确" : owners.map(\.displayName).joined(separator: "、") }
    var issueSummary: String { issues.isEmpty ? "已确认个人证据" : Array(Set(issues.map { LifeDexReviewCategory.message($0.reason) })).sorted().joined(separator: "；") }
}

@MainActor final class LifeDexPreparationModel: ObservableObject {
    enum Stage { case review, preview, complete }
    @Published var stage = Stage.review
    @Published private(set) var records: [LifeDexReviewRecord] = []
    @Published private(set) var people: [Person] = []
    @Published var personIDs = Set<UUID>()
    @Published var category = LifeDexReviewCategory.pending
    @Published var search = ""
    @Published var page = 0
    @Published var selected = Set<String>()
    @Published var reason = ""
    @Published var evidenceAcknowledged = false
    @Published var permanentAcknowledged = false
    @Published var backupURL: URL?
    @Published private(set) var backup: BackupInspection?
    @Published private(set) var preview: LifeDexPreview?
    @Published private(set) var receipt: LifeDexApplyReceipt?
    @Published private(set) var loading = false
    @Published private(set) var working = false
    @Published private(set) var error: String?
    @Published private(set) var message: String?
    @Published private(set) var progress: String?
    private var root: URL?
    private var request = UUID()

    var filtered: [LifeDexReviewRecord] { records.filter { category.matches($0) && (search.isEmpty || ($0.displayTitle + " " + $0.ownerSummary + " " + $0.displayDate).localizedCaseInsensitiveContains(search)) } }
    var pageRecords: [LifeDexReviewRecord] { Array(filtered.dropFirst(page * 50).prefix(50)) }
    var selectedRecords: [LifeDexReviewRecord] { records.filter { selected.contains($0.id) } }
    var canConfirmEvidence: Bool { !selectedRecords.isEmpty && selectedRecords.allSatisfy(\.canConfirmProvenance) && evidenceAcknowledged && !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !working }
    var hasChanges: Bool { (preview?.newEntryCount ?? 0) > 0 || (preview?.changedEntryCount ?? 0) > 0 }
    var canApply: Bool { preview != nil && hasChanges && backupURL != nil && permanentAcknowledged && !working && !loading }

    func count(_ category: LifeDexReviewCategory) -> Int { records.filter(category.matches).count }
    func bootstrap(_ app: AppModel) async {
        guard let snapshot = app.snapshot else { return }
        root = snapshot.root; people = snapshot.people.filter(\.canPrepareLifeDex)
        personIDs = Set(people.map(\.id)); await load(app)
    }
    func load(_ app: AppModel) async {
        guard !personIDs.isEmpty else { records = []; selected = []; return }
        let token = UUID(); request = token; loading = true; error = nil
        defer { if request == token { loading = false } }
        do {
            try checkLibrary(app)
            let value = try await app.workspace.library().lifeDexReviewRecords(personIDs: Array(personIDs))
            guard token == request, !Task.isCancelled else { return }
            records = value; selected = []; evidenceAcknowledged = false; page = 0; preview = nil; permanentAcknowledged = false
        } catch { if token == request, !Task.isCancelled { self.error = app.describe(error) } }
    }
    func assess(_ disposition: LifeDexEvidenceDisposition, app: AppModel) async {
        guard !app.isBusy, !working, !loading, !selectedRecords.isEmpty, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if disposition == .verified && !canConfirmEvidence { return }
        working = true; app.isLifeDexWorking = true; error = nil; message = nil
        do {
            try checkLibrary(app)
            let values = selectedRecords
            _ = try await app.workspace.library().assessLifeDexEvidence(values.map(\.selection), disposition: disposition, reason: reason, expectedFingerprints: Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0.sourceFingerprint) }))
            message = "已记录 \(values.count) 项证据审核。尚未分配任何新编号。"
            reason = ""; evidenceAcknowledged = false
        } catch { self.error = app.describe(error) }
        working = false; app.isLifeDexWorking = false
        let savedError = error; await load(app); if let savedError { error = savedError }
        await app.refresh()
    }
    func generatePreview(_ app: AppModel) async {
        guard !app.isBusy, !working, !loading, !personIDs.isEmpty else { return }
        loading = true; error = nil; permanentAcknowledged = false; backup = nil; preview = nil
        defer { loading = false }
        do { try checkLibrary(app); preview = try await app.workspace.library().previewPersonalLifeDex(personIDs: Array(personIDs)); stage = .preview }
        catch { self.error = app.describe(error) }
    }
    func chooseBackup(_ app: AppModel) async {
        let panel = NSSavePanel(); panel.title = "选择授号前完整备份的位置"; panel.canCreateDirectories = true
        panel.message = "将创建新目录并校验完整资料库。备份成功后才会应用已审核的图鉴预览。"
        panel.nameFieldStringValue = "NatureAtlas-LifeDex-Backup-" + String(Int(Date().timeIntervalSince1970))
        panel.directoryURL = app.snapshot?.root.deletingLastPathComponent()
        if await panel.begin() == .OK { backupURL = panel.url; permanentAcknowledged = false }
    }
    func applyConfirmed(_ app: AppModel) async {
        guard !app.isBusy, canApply, let preview, let backupURL else { return }
        working = true; app.isLifeDexWorking = true; error = nil; progress = "正在创建授号前备份…"
        do {
            try checkLibrary(app)
            let store = try await app.workspace.library()
            backup = try await store.createBackup(at: backupURL, allowsPhotoIssues: true) { [weak self] progress in
                Task { @MainActor [weak self] in self?.progress = progress.stage + " · \(progress.completed) / \(progress.total)" }
            }
            progress = "备份已校验，正在应用确认的预览…"
            receipt = try await store.applyPersonalLifeDex(previewID: preview.id)
            stage = .complete
        } catch LifeDexError.stalePreview {
            self.preview = nil; permanentAcknowledged = false; self.backupURL = nil
            error = "资料库已变化，预览已过期；没有分配本次新编号。已创建的备份会保留，请重新生成并检查预览。"
        } catch { self.error = app.describe(error) }
        working = false; app.isLifeDexWorking = false; progress = nil
        if stage == .complete { await app.refresh() }
    }
    func correctOwnership(_ record: LifeDexReviewRecord, owners: Set<UUID>, reason: String, app: AppModel) async throws {
        guard !app.isBusy, !working else { throw AtlasDataError.operationInProgress }
        try checkLibrary(app); working = true; app.isLifeDexWorking = true
        do { try await app.workspace.library().correctLifeDexOwnership(record.selection, personIDs: Array(owners), expectedFingerprint: record.sourceFingerprint, reason: reason) }
        catch { working = false; app.isLifeDexWorking = false; throw error }
        working = false; app.isLifeDexWorking = false
        await load(app); message = "归属已修正并保留审核记录；请重新核对后确认个人证据。"; await app.refresh()
    }
    private func checkLibrary(_ app: AppModel) throws { guard let root, root == app.snapshot?.root else { throw LifeDexError.stalePreview } }
}
