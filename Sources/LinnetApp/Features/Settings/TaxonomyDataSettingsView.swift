import AppKit
import LinnetCore
import SwiftUI
import UniformTypeIdentifiers

/// 物种资料's state. One for the app, not one per showing of the page: a check started here goes on when another
/// category is chosen or 设置 is closed, and its progress and preview are still here on coming back (a page-owned
/// model was made anew, showed nothing running while the whole page stayed locked, and dropped the preview).
@MainActor final class TaxonomySettingsModel: ObservableObject {
    static let shared = TaxonomySettingsModel()
    @Published var settings = TaxonomySyncSettings()
    /// A check is running: read-only, so 设置 may be closed meanwhile (the left rail's ring shows it).
    @Published private(set) var checking = false
    /// Checks that went through, so the left rail can tell a finished one from a stopped one.
    private(set) var completedChecks = 0
    @Published var sources: [TaxonomySourceStatus] = []
    @Published var preview: TaxonomySyncPreview?
    @Published var receipt: TaxonomySyncReceipt?
    @Published var reviews: [TaxonomyPendingReview] = []
    @Published var progress: TaxonomySyncProgress?
    @Published var error: String?
    @Published var acknowledged = false
    @Published var visibleCount = 30
    @Published var busy = false
    /// When this run's last check finished, for "已是最新 · 12月8日检查".
    @Published private(set) var lastChecked: Date?
    /// The scientific names the last check asked for: a warning that begins with one has it written as they are.
    private var asked: Set<String> = []
    private var libraryID: UUID?

    /// What the check found that would change something: the rows the result window lists (unchanged ones are only counted).
    var changedRows: [TaxonomyDifference] { preview?.rows.filter { $0.kind != .unchanged } ?? [] }
    var pendingCount: Int { preview.map { $0.applicableCount + $0.reviewCount } ?? 0 }

    func load(_ app: AppModel) async {
        guard app.snapshot != nil else { return }
        do {
            let store = try await app.workspace.library()
            let snapshot = try await store.snapshot()
            if libraryID != snapshot.manifest.libraryID { preview = nil; receipt = nil; acknowledged = false; lastChecked = nil; error = nil; libraryID = snapshot.manifest.libraryID }
            settings = try await store.taxonomySyncSettings()
            sources = try await store.taxonomySourceStatus(); reviews = try await store.taxonomyPendingReviewDetails()
        } catch { self.error = app.describe(error) }
    }
    func saveSettings(_ app: AppModel) async {
        do { try await app.workspace.library().setTaxonomySyncSettings(settings); preview = nil; acknowledged = false }
        catch { self.error = app.describe(error) }
    }
    func check(_ app: AppModel) async {
        guard !app.isBusy else { return }
        busy = true; checking = true; app.isSyncingTaxonomy = true; preview = nil; receipt = nil; acknowledged = false; error = nil; visibleCount = 30
        defer { busy = false; checking = false; app.isSyncingTaxonomy = false; progress = nil }
        do {
            let service = try TaxonomySyncService(store: await app.workspace.library(), client: app.taxonomyHTTPClient)
            // The official table is always looked at; a species' names are asked for again only when the copy kept is
            // older than its 30 days (a check just after another took as long as the first, refetching every species).
            preview = try await service.check(forceRefresh: false, checkReference: true) { [weak self] value in Task { @MainActor [weak self] in if self?.checking == true { self?.progress = value } } }
            if preview?.warnings.isEmpty == false { asked = Set((try? await app.workspace.library().taxonomySyncTargets())?.map(\.scientificName) ?? []) }
            await load(app)
            lastChecked = Date(); completedChecks += 1
        } catch { self.error = app.describe(error) }
    }
    /// "Actitis hypoleucos：本机没有资料": the species, and what is said of it.
    static func parts(_ warning: String, names: Set<String>) -> (species: String, rest: String)? {
        guard let end = warning.firstIndex(where: { "：:".contains($0) }), names.contains(String(warning[..<end])) else { return nil }
        return (String(warning[..<end]), String(warning[end...]))
    }
    func text(_ warning: String) -> Text { Self.parts(warning, names: asked).map { Text.run([Text($0.species).italic(), Text($0.rest)]) } ?? Text(warning) }
    func apply(_ app: AppModel) async {
        guard !app.isBusy, acknowledged, let preview, preview.applicableCount + preview.reviewCount > 0 else { return }
        busy = true; app.isSyncingTaxonomy = true; error = nil
        do {
            receipt = try await app.workspace.library().applyTaxonomySync(preview)
            self.preview = nil; acknowledged = false
        } catch { self.error = app.describe(error); self.preview = nil; acknowledged = false }
        busy = false; app.isSyncingTaxonomy = false
        await app.refresh(); await load(app)
    }
}

struct TaxonomyDataSettingsView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var data = TaxonomySettingsModel.shared
    @State private var showsNames = false
    @State private var showsPreview = false
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    var body: some View {
        SettingsPage(title: L("物种资料")) {
            // One card for eBird: the official table (the whole taxonomy, a CSV, its versions in their own window) and
            // the names and classification of the atlas's own species fetched through the eBird API. 检查更新 covers both
            // (it looks for a newer table first), so it sits with the card's title, with what the last check found; its
            // result opens in a window of its own, listing only what would change. iNaturalist only fills in species eBird
            // does not have, and appears once it has. Pending reviews have their own group below this card.
            SettingsGroup(title: L("eBird 分类"), note: L("有变化时先列出，确认后再更新。")) {
                let ebird = data.sources.first { $0.provider == .ebird }
                EBirdReferenceRow(refresh: data.busy)
                SettingsDivider()
                SettingsRow(title: L("物种名称与分类"), detail: ebird.map(ebirdDetail) ?? L("尚无本地资料")) {
                    Button(L("名称与来源…")) { showsNames = true }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("taxonomy.names")
                }
                if let extra = data.sources.first(where: { $0.provider == .inaturalist && $0.cachedRecords > 0 }) {
                    SettingsDivider()
                    SettingsRow(title: "iNaturalist", detail: L("用于 eBird 以外的物种 · 已取得 \(extra.cachedRecords) 种"))
                }
                SettingsDivider()
                // What happens to the names after an import is eBird's, not the network's: it sits with them.
                SettingsRow(title: L("自动取得新物种的名称与分类")) {
                    Toggle(L("自动取得新物种的名称与分类"), isOn: $data.settings.automaticAfterImport).labelsHidden().toggleStyle(SettingsSwitchStyle())
                        .accessibilityIdentifier("taxonomy.automatic")
                }
                .disabled(data.busy)
                SettingsDivider()
                checkRow
            }
            if !data.reviews.isEmpty {
                // What needs changing is the record on eBird: each review says why, lists its checklists with a way to
                // open them there, and says that importing the new export settles it.
                SettingsGroup(title: L("待核对", as: "title"), note: L("请在 eBird 中将记录改为具体物种，重新导出 MyEBirdData 后在“添加”中导入。")) {
                    ForEach(Array(data.reviews.enumerated()), id: \.element.id) { index, review in
                        if index > 0 { SettingsDivider() }
                        TaxonomyReviewRow(review: review, names: app.personalLifeDex)
                    }
                }
            }
            if let error = data.error {
                Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled)
                    .accessibilityIdentifier("taxonomy.error")
            }
            SettingsGroup(title: L("保护等级")) { RedListRow() }
            SettingsGroup(title: L("网络"), note: L("联网时只发送物种代码、学名、地区代码和 eBird 密钥；显示地图和查找地点时，向 Apple 发送照片的位置或搜索的文字。照片不上传。")) {
                SettingsRow(title: L("离线使用"), detail: L("物种资料和地区名录仅使用本机已有的内容，不查找地点")) {
                    Toggle(L("离线使用"), isOn: $data.settings.offlineOnly).labelsHidden().toggleStyle(SettingsSwitchStyle())
                        .accessibilityIdentifier("taxonomy.offline")
                }
            }
            .disabled(data.busy)
        }
        .task(id: app.snapshot?.manifest.libraryID) { await data.load(app) }
        .task(id: data.reviews.isEmpty) { if !data.reviews.isEmpty { await app.prepareSpeciesNames(preference) } }
        .onChange(of: data.settings) { _, value in
            IUCNSync.shared.offline = value.offlineOnly
            guard !data.sources.isEmpty, !data.busy else { return }; Task { await data.saveSettings(app) }
        }
        .sheet(isPresented: $showsNames, onDismiss: { Task { await data.load(app) } }) { TaxonomyNamesView(names: app.personalLifeDex) }
        .sheet(isPresented: $showsPreview) { TaxonomyCheckResultSheet() }
    }
    /// The card's last row, as every action in 设置 sits on a row: what the last check found ("1 项可更新 · 其余 162 种没有
    ///变化", the check running, or that all is current) and 检查更新, with 查看并应用… when something would change.
    @ViewBuilder private var checkRow: some View {
        let found = data.preview.flatMap { preview in data.pendingCount > 0 ? preview : nil }
        HStack(spacing: AtlasStyle.Spacing.medium) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("资料更新")).font(AtlasStyle.Scale.body)
                Group {
                    if data.checking {
                        Text(data.progress.map { "\($0.message) · \($0.completed) / \($0.total)" } ?? L("正在检查…")).foregroundStyle(AtlasStyle.Palette.soft)
                    } else if data.settings.offlineOnly {
                        Text(L("已设为离线使用")).foregroundStyle(AtlasStyle.Palette.soft)
                    } else if let found {
                        Text.run([Text(L("\(found.applicableCount) 项可更新") + (found.reviewCount > 0 ? L(" · 待核对 \(found.reviewCount) 项") : "")).foregroundStyle(AtlasStyle.Palette.blue),
                                  Text(checkedSuffix(found)).foregroundStyle(AtlasStyle.Palette.soft)])
                    } else {
                        Text(checkedLine ?? L("尚未检查"))
                            .foregroundStyle(data.preview?.warnings.isEmpty == false ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft)
                    }
                }
                .font(AtlasStyle.Scale.supporting).monospacedDigit().lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if data.checking { ProgressView().controlSize(.small).accessibilityIdentifier("taxonomy.progress") }
            if found != nil || data.preview?.warnings.isEmpty == false {
                Button(found != nil ? L("查看并应用…") : L("查看…")) { showsPreview = true }
                    .buttonStyle(SettingsButtonStyle(prominent: found != nil)).accessibilityIdentifier("taxonomy.preview")
            }
            Button(L("检查更新")) { Task { await data.check(app) } }
                .buttonStyle(SettingsButtonStyle()).disabled(app.isBusy || data.settings.offlineOnly).accessibilityIdentifier("taxonomy.check")
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 12)
    }
    /// " · 其余 162 种没有变化 · 12月8日检查"
    private func checkedSuffix(_ preview: TaxonomySyncPreview) -> String {
        let unchanged = preview.rows.count - data.changedRows.count
        let day = data.lastChecked.map { " · " + L("\(OutingText.full($0))检查") } ?? ""
        return (unchanged > 0 ? L(" · 其余 \(unchanged) 种没有变化") : "") + day
    }
    /// "12月8日检查，已是最新" after a check this run that found nothing to change; else when the names were last fetched.
    private var checkedLine: String? {
        if let checked = data.lastChecked, let preview = data.preview {
            let day = OutingText.full(checked)
            return preview.warnings.isEmpty ? L("\(day)检查，已是最新") : L("\(day)检查，\(preview.warnings.count) 项未完成")
        }
        guard let stamp = data.sources.first(where: { $0.provider == .ebird })?.lastFetchedAt, let date = sourceDate(stamp) else { return nil }
        return L("上次检查 ") + OutingText.full(date)
    }
    /// "281 种 · 中文、日文、英文名称 · 上次更新 12月4日"
    private func ebirdDetail(_ source: TaxonomySourceStatus) -> String {
        let count = source.cachedRecords == 0 ? L("尚未取得资料") : L("\(source.cachedRecords) 种 · 中文、日文、英文名称")
        guard let stamp = source.lastFetchedAt, let date = sourceDate(stamp) else { return count }
        return count + L(" · 上次更新 ") + OutingText.full(date)
    }

    private func sourceDate(_ stamp: String) -> Date? {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: stamp)
    }
}

struct TaxonomyDiffList: View {
    let rows: [TaxonomyDifference]
    let warnings: [String]
    private static let folded = 30
    @State private var all = false
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(all ? rows : Array(rows.prefix(Self.folded))) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(row.candidate.record.scientificName).italic().font(AtlasStyle.Scale.body)
                        Spacer(minLength: 8)
                        Text(row.kind.title).font(AtlasStyle.Scale.supporting).foregroundStyle(row.isSafe || !row.freezesIdentity ? AtlasStyle.Palette.soft : AtlasStyle.Palette.amberText)
                    }
                    if let after = row.after {
                        let changes = [(L("中文"), row.before?.chineseName, after.chineseName), (L("日本語"), row.before?.japaneseName, after.japaneseName), ("English", row.before?.englishName, after.englishName)]
                        ForEach(changes.filter { $0.1 != $0.2 }, id: \.0) { title, old, new in Text(title + L("：") + (old ?? L("未提供")) + " → " + (new ?? L("未提供"))).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                        if let before = row.before {
                            if before.scientificName != after.scientificName { Text.run([Text(L("学名：")), Text(before.scientificName + " → " + after.scientificName).italic()]).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                            let lineage = [(L("界"), before.lineage.kingdom, after.lineage.kingdom), (L("门"), before.lineage.phylum, after.lineage.phylum), (L("纲"), before.lineage.className, after.lineage.className), (L("目"), before.lineage.orderName, after.lineage.orderName), (L("科"), before.lineage.family, after.lineage.family), (L("属"), before.lineage.genus, after.lineage.genus)]
                            ForEach(lineage.filter { $0.1 != $0.2 }, id: \.0) { title, old, new in Text(title + L("：") + (old ?? L("未提供")) + " → " + (new ?? L("未提供"))).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                        }
                    }
                    Text(row.reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    Text(row.candidate.record.provider.title + " · " + row.candidate.record.version + " · ID " + row.candidate.record.externalID).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.faint).textSelection(.enabled)
                }.padding(.vertical, 4).accessibilityElement(children: .combine)
            }
            if !all, rows.count > Self.folded { Button(L("全部 \(rows.count) 项")) { all = true }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down")) }
            if !warnings.isEmpty {
                DisclosureGroup(L("未完成的资料 · \(warnings.count)")) {
                    ForEach(warnings, id: \.self) { Text($0).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).textSelection(.enabled).padding(.vertical, 3) }
                }
            }
        }
    }
}

/// The official eBird table installed on this Mac — the whole taxonomy Cornell publishes each year as a CSV. The row says
/// the current one and how many are kept; 查看版本… lists them with what each is for, and takes one by hand when it cannot
/// be downloaded. Checking for a newer one is part of 检查更新.
private struct EBirdReferenceRow: View {
    @EnvironmentObject private var model: AppModel
    /// Changes while a check runs, so the version shown is read again once it ends.
    let refresh: Bool
    @State private var references: [TaxonomyReferenceManifest] = []
    @State private var showsVersions = false
    @ObservedObject private var release = EBirdReleaseWatch.shared

    var body: some View {
        // eBird has published a newer table than the newest kept: said in blue on this row, applied through 检查更新.
        let newer = references.isEmpty ? nil : EBirdReleaseWatch.newer(latest: release.latest, installed: references.first?.version)
        SettingsRow(title: L("分类表"),
                    detail: references.first.map { L("v\($0.version) · 用于对应清单中的物种名称 · 已保存 \(references.count) 个版本") } ?? L("尚未取得。检查更新时自动下载，也可手动添加 CSV 文件")) {
            if let newer {
                Text(L("v\(newer) 已发布 · 可通过“检查更新”获取")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.blue)
                    .accessibilityIdentifier("taxonomy.reference.newer")
            }
            Button(L("查看版本…")) { showsVersions = true }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("taxonomy.reference.versions")
        }
        .task(id: "\(model.snapshot?.manifest.libraryID.uuidString ?? "")|\(refresh)") { await reload() }
        .sheet(isPresented: $showsVersions, onDismiss: { Task { await reload() } }) { EBirdReferenceVersionsSheet() }
    }

    private func reload() async {
        references = (try? await model.workspace.library().installedEBirdReferences()) ?? []
    }
}

/// 查看版本…: every official table kept, newest first, each with what it is for: the newest checks new imports, older ones
/// read the names older checklists were written with and tell what a new release split or lumped. None is removed by
/// itself. A table can be added by hand when it cannot be downloaded.
private struct EBirdReferenceVersionsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var references: [TaxonomyReferenceManifest] = []
    @State private var working = false
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        SettingsSheet(title: L("eBird 分类表"), subtitle: L("eBird 每年发布，旧版本保留在资料库中"), width: 540) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsGroup {
                    if references.isEmpty { SettingsRow(title: L("尚未保存任何版本"), detail: L("检查更新时自动下载，也可手动添加 CSV 文件")) }
                    ForEach(Array(references.enumerated()), id: \.element.sha256) { index, reference in
                        if index > 0 { SettingsDivider() }
                        SettingsRow(title: "v" + reference.version, detail: detail(reference, current: index == 0)) {
                            if index == 0 {
                                Text(L("当前")).font(AtlasStyle.Scale.label.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(AtlasStyle.Palette.blue.opacity(0.14), in: .rect(cornerRadius: AtlasStyle.Radius.tag))
                            }
                        }
                    }
                }
                if working || message != nil {
                    HStack(spacing: 8) { if working { ProgressView().controlSize(.small) }; Text(message ?? L("正在读取…")) }
                        .font(AtlasStyle.Scale.supporting).foregroundStyle(failed ? AtlasStyle.Palette.red : AtlasStyle.Palette.soft)
                }
            }
        } footer: {
            Text(L("无法自动下载时，可从康奈尔鸟类学实验室网站下载 CSV 后手动添加。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L("手动添加 CSV…")) { Task { await choose() } }.buttonStyle(SettingsButtonStyle()).disabled(working || model.isBusy)
                .atlasTooltip(L("选择从 Clements Checklist 页面下载的文件，如 eBird_taxonomy_v2026.csv"))
            Button(L("完成")) { dismiss() }.buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction)
        }
        .task { await reload() }
    }

    /// "用于新导入的清单 · 11月25日取得"
    private func detail(_ reference: TaxonomyReferenceManifest, current: Bool) -> String {
        let use = current ? L("用于新导入的清单") : L("用于旧清单中的名称")
        let day = reference.retrievedOn.flatMap { stamp -> String? in
            let parts = stamp.split(separator: "-").compactMap { Int($0) }
            return parts.count == 3 ? L("\(parts[0])年\(parts[1])月\(parts[2])日取得") : nil
        }
        return ([use] + [day].compactMap { $0 }).joined(separator: " · ")
    }
    private func reload() async {
        references = (try? await model.workspace.library().installedEBirdReferences()) ?? []
    }
    private func choose() async {
        let panel = NSOpenPanel(); panel.title = L("选择 eBird 分类表"); panel.allowedContentTypes = [.commaSeparatedText]
        panel.message = L("文件名形如 eBird_taxonomy_v2026.csv，可从 Clements Checklist 页面下载。")
        guard await panel.begin() == .OK, let url = panel.url else { return }
        working = true; message = nil; failed = false
        do {
            let csv = try await Task.detached { try Data(contentsOf: url) }.value
            let manifest = try await model.workspace.library().installEBirdReference(csv: csv, filename: url.lastPathComponent)
            message = L("已添加 eBird 分类表 v\(manifest.version)。")
        } catch { failed = true; message = model.describe(error) }
        working = false; await reload()
    }
}

/// 检查更新's result: only what would change, each with its before and after; the species found unchanged are counted, not
/// listed. Applying saves a full backup first; observations, photos and personal numbers stay as they are.
private struct TaxonomyCheckResultSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var data = TaxonomySettingsModel.shared

    var body: some View {
        SettingsSheet(title: data.receipt == nil ? L("eBird 分类更新") : L("已更新"), subtitle: subtitle, width: 580, height: data.receipt == nil ? 520 : nil) {
            VStack(alignment: .leading, spacing: 12) {
                if let receipt = data.receipt {
                    SettingsGroup {
                        SettingsRow(title: L("更新 \(receipt.appliedTaxa) 种") + (receipt.createdTaxa > 0 ? L(" · 新匹配 \(receipt.createdTaxa) 种") : ""),
                                    detail: receiptDetail(receipt)) { SettingsStatus(text: L("完成")) }
                    }
                } else if let preview = data.preview {
                    let rows = data.changedRows
                    if !rows.isEmpty {
                        SettingsGroup { TaxonomyDiffList(rows: rows, warnings: []).padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 12) }
                    }
                    let unchanged = preview.rows.count - rows.count
                    if unchanged > 0 {
                        Text(rows.isEmpty ? L("\(unchanged) 种均无变化。") : L("其余 \(unchanged) 种没有变化。"))
                            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.horizontal, 2)
                    }
                    if !preview.warnings.isEmpty {
                        SettingsGroup(title: L("未完成的资料 · \(preview.warnings.count)")) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(preview.warnings, id: \.self) { data.text($0).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).textSelection(.enabled) }
                            }
                            .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 12)
                        }
                    }
                }
                if let error = data.error { SettingsError(text: error) }
            }
        } footer: {
            if data.receipt != nil || data.pendingCount == 0 {
                Spacer()
                Button(L("完成")) { data.receipt = nil; dismiss() }.buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction)
            } else {
                Text(L("更新前自动备份数据库；观察记录和照片不变。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(L("稍后")) { dismiss() }.buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction).disabled(data.busy)
                if data.pendingCount > 0 {
                    Button(data.busy ? L("正在应用…") : L("应用 \(data.pendingCount) 项")) {
                        data.acknowledged = true; Task { await data.apply(app) }
                    }
                    .buttonStyle(SettingsButtonStyle(prominent: true)).disabled(data.busy || app.isBusy).accessibilityIdentifier("taxonomy.apply")
                }
            }
        }
        .interactiveDismissDisabled(data.busy)
    }
    /// "关联 3 条观察 · 待核对 1 项", only the parts that happened; else that names and classification were updated.
    private func receiptDetail(_ receipt: TaxonomySyncReceipt) -> String {
        let parts = [receipt.associatedObservations > 0 ? L("关联 \(receipt.associatedObservations) 条观察") : nil,
                     receipt.pendingReviews > 0 ? L("待核对 \(receipt.pendingReviews) 项") : nil].compactMap { $0 }
        return parts.isEmpty ? L("名称与分类已更新") : parts.joined(separator: " · ")
    }
    /// "12月8日检查 · 1 项可更新 · 待核对 1 项"; the day alone when there is nothing to update.
    private var subtitle: String {
        if data.receipt != nil { return L("更新前已自动备份数据库") }
        guard let preview = data.preview else { return "" }
        let day = data.lastChecked.map { L("\(OutingText.full($0))检查", as: "line") }
        return ([day].compactMap { $0 } + (preview.applicableCount > 0 ? [L("\(preview.applicableCount) 项可更新")] : []) + (preview.reviewCount > 0 ? [L("待核对 \(preview.reviewCount) 项")] : [])).joined(separator: " · ")
    }
}

/// One review: the species, why it waits, and each checklist that uses it, with a button that opens it on eBird.
private struct TaxonomyReviewRow: View {
    let review: TaxonomyPendingReview
    /// Watched, as eBird's names in a language just chosen come after the row is drawn.
    @ObservedObject var names: LifeDexBrowserModel
    @EnvironmentObject private var app: AppModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    private var name: String { app.speciesName(scientific: review.scientificName, fileName: preference.language() == .chinese ? review.chineseName : nil, preference: preference) }
    private var explanation: String {
        switch review.kind {
        case .nonSpecies: L("eBird 新版分类中，此名称已不再指单一物种（例如拆分为两种），请在 eBird 中将记录改为具体物种。")
        case .identityConflict: L("与资料库中的物种不一致，请在 eBird 中确认记录所属的物种。")
        case .synonym: L("eBird 已将此学名并入另一物种，请在 eBird 中确认记录。")
        default: review.reason
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    AtlasTypesetting.text(name).font(AtlasStyle.Scale.body.weight(.medium))
                    if name != review.scientificName { AtlasTypesetting.text(review.scientificName).italic().font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                }
                Text(explanation).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(review.checklists) { list in
                HStack(spacing: 10) {
                    Text.run([Text(OutingText.full(list.date)), list.place.map { AtlasTypesetting.text(locationNameParts($0).primary) }].compactMap { $0 }, separator: " · ")
                        .font(AtlasStyle.Scale.supporting).lineLimit(1)
                    Spacer(minLength: 8)
                    if let url = list.url {
                        Button(L("在 eBird 中打开")) { NSWorkspace.shared.open(url) }
                            .buttonStyle(SettingsButtonStyle())
                    }
                }
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 12)
    }
}
