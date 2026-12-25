import NatureAtlasCore
import SwiftUI

/// eBird CSV on 整理's right side: the way to start, the check of a chosen file, or one import looked back at. The check
/// and the look back are written as an outing is: a title row with the action, a row of cards (the choices open the app's
/// menus), notes, then every line of the file in its checklists.
struct ObservationImportView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showsAccountEditor = false
    @State private var filter = CSVLineFilter.all
    @State private var opened: Int?
    @State private var logFilter = CSVLogFilter.all
    @State private var showsReconciliations = false
    /// The question asked before an import that withdraws records or may be the wrong file.
    @State private var confirmation: CSVImportWording.Confirmation?
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic

    var body: some View {
        Group {
            if case .csvBatch(let id) = model.shownOrganizeSection, let batch = model.csvBatches.first(where: { $0.id == id }) {
                detail(batch).task(id: id) { logFilter = .all; await model.reloadCSVLog() }
            } else if model.csvFile != nil || model.isPreparingCSV || model.isImportingCSV {
                ImportPage { if let file = model.csvFile { title(file) } } content: {
                    if let file = model.csvFile { review(file) }
                    else { ProgressView(L("正在读取…")).controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40) }
                }
            }
            else { start }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.csvImport")
        .sheet(isPresented: $showsAccountEditor) { SourceAccountEditor() }
        .alert(confirmation?.title ?? "", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), presenting: confirmation) { asked in
            if asked.cautious {
                Button(L("取消"), role: .cancel) {}.keyboardShortcut(.defaultAction)
                Button(asked.proceed, role: .destructive) { model.startCSVImport() }
            } else {
                Button(L("取消"), role: .cancel) {}
                Button(asked.proceed) { model.startCSVImport() }.keyboardShortcut(.defaultAction)
            }
        } message: { asked in Text(asked.message) }
        .onChange(of: model.csvAccountID) { _, _ in model.scheduleCSVPreview() }
        .onChange(of: model.csvObserverIDs) { _, _ in model.scheduleCSVPreview() }
        .onChange(of: model.csvPolicy) { _, _ in model.scheduleCSVPreview() }
        .onChange(of: model.csvFile?.sha256) { _, _ in filter = .all; opened = nil; showsReconciliations = false }
        .task(id: preference) { await model.prepareSpeciesNames(preference) }
    }

    // MARK: Step 2: check the file

    private var toImport: Int { model.csvPlan.map { $0.newCount + $0.changedCount } ?? 0 }
    private var problems: Int { model.csvPlan.map { $0.conflictCount + $0.invalidCount } ?? 0 }

    private func title(_ file: ObservationImportFile) -> some View {
        let plan = model.csvPlan
        let checklists = Set(file.rows.compactMap { $0.checklist?.submissionID }).count
        return ImportTitleRow(title: file.filename, subtitle: L("\(file.format.title) · \(file.rows.count.grouped) 行") + (checklists > 0 ? L(" · \(checklists) 份清单") : "")) {
            if model.isImportingCSV {
                ProgressView(value: Double(model.csvProgress?.completed ?? 0), total: Double(max(1, model.csvProgress?.total ?? 1))).frame(width: 140)
                Button(L("取消导入")) { model.cancelCSVWork() }.buttonStyle(AtlasButtonStyle(kind: .secondary))
            } else {
                Button(L("取消")) { model.clearCSVPreview() }.buttonStyle(AtlasButtonStyle(kind: .secondary)).disabled(model.isBusy)
                    .accessibilityIdentifier("import.csv.cancel")
                if let plan, toImport == 0, problems == 0, plan.reconciliations.isEmpty {
                    AtlasStatusChip(L("无需导入"), tone: .done)
                } else if let plan, !plan.canImport {
                    // Nothing can come of this file as it is; a button naming what it would do only worries.
                    Button(L("重新选择文件…")) { Task { await model.chooseObservationCSV() } }.buttonStyle(AtlasButtonStyle(kind: .primary)).disabled(model.isBusy)
                        .accessibilityIdentifier("import.csv.another")
                } else {
                    Button(plan.map { CSVImportWording.button(toImport: toImport, withdrawals: $0.withdrawalsApplied) } ?? L("导入")) {
                        if let plan, plan.needsConfirmation {
                            confirmation = CSVImportWording.confirmation(toImport: toImport, withdrawals: plan.withdrawalsApplied, doubt: plan.doubt, member: memberName)
                        } else { model.startCSVImport() }
                    }
                        .buttonStyle(AtlasButtonStyle(kind: .primary)).disabled(!model.canStartCSVImport)
                        .accessibilityIdentifier("import.csv.confirm")
                }
            }
        }
    }

    @ViewBuilder private func review(_ file: ObservationImportFile) -> some View {
        let plan = model.csvPlan
        if file.format != .ebirdLifeList { cards(file, plan: plan) }
        if let source = model.csvSource, let plan, plan.canImport, toImport > 0 || problems > 0 || !plan.reconciliations.isEmpty {
            ImportChoiceRow(title: L("原文件"), detail: source.note, items: [(false, L("保留")), (true, L("移到废纸篓"))],
                            selection: Binding(get: { source.leaves }, set: { model.csvSource?.choose(trash: $0) }), enabled: source.place.canMove && !model.isBusy) { $0 ? "import.csv.source.trash" : "import.csv.source.keep" }
        }
        notes(file, plan: plan, toImport: toImport, problems: problems)
        let options: [(value: CSVLineFilter, title: String, count: Int)] = [(.new, L("新增"), plan?.newCount ?? 0), (.changed, L("有变更"), plan?.changedCount ?? 0), (.problem, L("异常"), problemLines(file))]
        ImportFilterBar(all: CSVLineFilter.all, total: file.rows.count, options: options, selection: $filter) { "import.csv.filter.\($0)" }
        CSVReviewSections(file: file, filter: ImportFilterBar.active(filter, all: .all, options: options, total: file.rows.count), opened: $opened)
        if plan?.canImport != false {
            Text(L("无法对应的物种名称将列入“名称待对照”，对照前不计入图鉴。"))
                .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, AtlasStyle.Spacing.medium)
        }
    }

    private var memberName: String { model.snapshot?.people.first { $0.id == model.selectedPersonID }?.displayName ?? "" }

    private func problemLines(_ file: ObservationImportFile) -> Int {
        let statuses = Dictionary(uniqueKeysWithValues: (model.csvPlan?.rows ?? []).map { ($0.id, $0) })
        return file.rows.filter { if case .problem = CSVReviewGroup.state($0, statuses[$0.id]) { true } else { false } }.count
    }

    /// 结果, then the three choices, each a card opening the app's own menu.
    private func cards(_ file: ObservationImportFile, plan: ObservationImportPlan?) -> some View {
        // The file is the shown member's: their accounts only, and they are its observer.
        let accounts = model.csvMemberAccounts(file)
        let account = accounts.first { $0.id == model.csvAccountID }
        let people = model.snapshot?.people.filter(\.isActive) ?? []
        let member = people.first { $0.id == model.selectedPersonID }?.displayName ?? ""
        return ImportCardRow {
            if let plan, !plan.canImport {
                ImportCard(label: L("结果"), value: L("暂不能导入"), detail: L("资料库未更改"), valueColor: AtlasStyle.Palette.amberText) { _ in EmptyView() }
            } else {
                ImportCard(label: L("结果"), value: plan.map { L("\($0.newCount) 新增 · \($0.duplicateCount.grouped) 已存在") } ?? (model.isPlanningCSV ? L("比对中…") : L("请选择来源账号")),
                           detail: plan.map(CSVImportWording.changes),
                           valueColor: (plan?.newCount ?? 0) > 0 ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink) { _ in EmptyView() }
            }
            ImportCard(label: L("来源账号"), value: account?.fields.username ?? L("请选择"), detail: account == nil ? nil : L("\(member) 的 eBird 账号"),
                       valueColor: account == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.ink, identifier: "import.csv.account") { close in
                ForEach(accounts) { item in
                    AtlasMenuRow(title: item.fields.username, selected: item.id == model.csvAccountID) { model.csvAccountID = item.id; close() }
                }
                AtlasMenuRow(title: L("为 \(member) 新增账号…")) { close(); showsAccountEditor = true }
            }
            ImportCard(label: L("归入"), value: member, detail: nil, identifier: "import.csv.observers") { _ in EmptyView() }
            ImportCard(label: L("与已有记录不同时"), value: model.csvPolicy.shortTitle, detail: model.csvPolicy.detail, menuWidth: 380, identifier: "import.csv.policy") { close in
                ForEach(ObservationChangePolicy.allCases, id: \.self) { policy in
                    AtlasMenuRow(title: policy.title, selected: model.csvPolicy == policy) { model.csvPolicy = policy; close() }
                }
            }
            .atlasTooltip(L("在 eBird 中修改或删除过记录时，选择“以文件为准”"))
        }
        .disabled(model.isBusy)
    }

    @ViewBuilder private func notes(_ file: ObservationImportFile, plan: ObservationImportPlan?, toImport: Int, problems: Int) -> some View {
        if file.format == .ebirdLifeList, let error = model.csvError {
            ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: error) { EmptyView() }
        } else {
            // Whether it can be imported first; then what else the file says, and what it would have meant.
            if let plan, !plan.canImport {
                let invalid = Set(plan.rows.filter { $0.disposition == .invalid }.map(\.id)), bad = file.rows.filter { invalid.contains($0.id) }
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: CSVImportWording.blocked(rows: plan.invalidCount, checklists: Set(bad.compactMap { $0.checklist?.submissionID }).count)) { EmptyView() }
                    .accessibilityIdentifier("import.csv.blocked")
            }
            // A file with nothing in it says only that: it is no one else's, and lacks nothing in particular.
            let empty = file.rows.isEmpty
            if let doubt = plan?.doubt, !empty {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: CSVImportWording.note(doubt, member: memberName)) { EmptyView() }
                    .accessibilityIdentifier("import.csv.doubt")
            }
            if let plan, toImport == 0, problems == 0, plan.reconciliations.isEmpty {
                ImportNote(icon: "checkmark.circle", text: L("本文件的 \(file.rows.count.grouped) 条记录均已在资料库中。")) { EmptyView() }
            }
            if let conflicts = plan?.conflictCount, conflicts > 0 {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: L("\(conflicts) 行与已有记录冲突，不会导入，原因见各行。")) { EmptyView() }
            }
            if let plan, !plan.reconciliations.isEmpty, !empty {
                ImportNote(icon: "exclamationmark.arrow.triangle.2.circlepath", tint: plan.canImport ? AtlasStyle.Palette.amber : AtlasStyle.Palette.blue,
                           text: CSVImportWording.differences(renamed: plan.renameCount, absent: plan.withdrawalCount, wholeChecklists: plan.missingChecklistCount, applies: plan.policy == .reconcileChecklists, canImport: plan.canImport)) {
                    Button(showsReconciliations ? L("收起") : L("逐条查看")) { showsReconciliations.toggle() }.buttonStyle(AtlasTintedButtonStyle(symbol: showsReconciliations ? "chevron.up" : "chevron.down"))
                    if plan.canImport, plan.policy != .reconcileChecklists {
                        Button(L("以文件为准")) { model.csvPolicy = .reconcileChecklists }.buttonStyle(AtlasTintedButtonStyle(role: .pending)).disabled(model.isBusy)
                            .accessibilityIdentifier("import.csv.reconcile")
                    }
                }
                if showsReconciliations {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(plan.reconciliations.prefix(200)) { item in
                            HStack(alignment: .firstTextBaseline, spacing: AtlasStyle.Spacing.small) {
                                Text(CSVReviewGroup.dayTitle(item.observedOn)).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).frame(width: 90, alignment: .leading)
                                if let name = item.newName { Text(item.oldName + " → " + name).italic() } else { Text(item.oldName).italic().strikethrough() }
                                Spacer(minLength: 8)
                                Text(item.reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                            }
                            .font(AtlasStyle.Scale.body).padding(.vertical, 7)
                            .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1) }
                        }
                        if plan.reconciliations.count > 200 { Text(L("显示前 200 条。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 6) }
                    }
                    .padding(.horizontal, 14).padding(.bottom, AtlasStyle.Spacing.small)
                }
            }
            if let error = model.csvError {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: error) { EmptyView() }
            }
        }
    }

    // MARK: Step 1, and an import looked back at

    private var start: some View {
        ImportStartPanel(icon: "tablecells", title: L("拖入 eBird 的 MyEBirdData"), message: L("支持 eBird 邮件中的 ZIP，或其中的 CSV。"),
                         choose: L("选择文件…"), identifier: "import.csv.choose", perform: { Task { await model.chooseObservationCSV() } }) {
            if let refusal = model.csvRefusal {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: refusal.text) { EmptyView() }.accessibilityIdentifier("import.csv.refusal")
            }
        }
    }

    private func detail(_ batch: ObservationImportBatch) -> some View {
        let pending = model.organizeCounts[.pendingMappings] ?? 0
        return ImportPage(step: model.justImportedBatchID == batch.id ? 3 : nil) {
            // One next step on the right; names still to map are a note below, the withdrawn records live in 设置.
            ImportTitleRow(title: batch.filename, subtitle: ImportStatus.date(batch.createdAt) + " · " + ImportStatus.title(batch.status)) {
                Button(L("查看出行")) { Task { await model.showImportedOuting(batch) } }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
            }
        } content: {
            ImportCardRow {
                ImportCard(label: L("新增"), value: batch.inserted.grouped, detail: L("条"), valueColor: batch.inserted > 0 ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink) { _ in EmptyView() }
                ImportCard(label: L("更新"), value: batch.updated.grouped, detail: L("条")) { _ in EmptyView() }
                ImportCard(label: L("已存在"), value: batch.duplicates.grouped, detail: L("条")) { _ in EmptyView() }
                ImportCard(label: L("冲突"), value: batch.conflicts.grouped, detail: L("条")) { _ in EmptyView() }
            }
            .accessibilityIdentifier("import.csv.batchSummary")
            if model.justImportedBatchID == batch.id, let message = model.csvMessage {
                ImportNote(icon: "checkmark.circle", text: message) { EmptyView() }
            }
            if pending > 0 {
                ImportNote(icon: "link", tint: AtlasStyle.Palette.amber, text: L("\(pending) 个名称待对照，对照前相应记录不计入图鉴。")) {
                    Button(L("前往对照")) { model.openOrganize(.mappings) }.buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right"))
                }
            }
            if let message = batch.message { ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: message) { EmptyView() } }
            if let error = model.csvError { ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: error) { EmptyView() } }
            if let message = model.taxonomySyncMessage { ImportNote(icon: "info.circle", text: message) { EmptyView() } }
            let options: [(value: CSVLogFilter, title: String, count: Int)] = [(.inserted, L("新增"), batch.inserted), (.updated, L("更新"), batch.updated),
                (.duplicate, L("已存在"), batch.duplicates), (.other, L("其他"), model.csvLog.filter { CSVLogFilter.other.matches($0.status) }.count)]
            let total = batch.inserted + batch.updated + batch.duplicates + options[3].count
            let active = ImportFilterBar.active(logFilter, all: .all, options: options, total: total)
            ImportFilterBar(all: CSVLogFilter.all, total: total, options: options, selection: $logFilter) { "import.csv.log.\($0)" }
            CSVLogSections(items: model.csvLog.filter { active.matches($0.status) })
            if model.csvLogHasMore {
                Button(L("载入更多")) { Task { await model.reloadCSVLog(loadMore: true) } }.buttonStyle(AtlasButtonStyle(kind: .secondary)).padding(.vertical, 12)
            }
        }
        .accessibilityIdentifier("import.csv.log")
    }
}

/// Which lines of the file being checked are shown.
enum CSVLineFilter: Hashable {
    case all, new, changed, problem
    func matches(_ state: ImportRowState) -> Bool {
        switch self {
        case .all: true
        case .new: state == .new
        case .changed: state == .changed
        case .problem: if case .problem = state { true } else { false }
        }
    }
}

/// Which lines of a finished import are shown, and how each outcome reads: what changed the library in blue, a problem in
/// amber or red, a line simply skipped in plain grey words.
enum CSVLogFilter: Hashable {
    case all, inserted, updated, duplicate, other
    func matches(_ status: String) -> Bool {
        switch self {
        case .all: true
        case .inserted: status == "inserted"
        case .updated: status == "updated"
        case .duplicate: status == "duplicate"
        case .other: !["inserted", "updated", "duplicate"].contains(status)
        }
    }
    static func title(_ status: String) -> String {
        ["inserted": L("已新增"), "updated": L("已更新"), "duplicate": L("已存在"), "kept": L("保留原记录"), "conflict": L("冲突，保留原记录"), "cancelled": L("已取消"), "failed": L("失败")][status] ?? status
    }
    static func tone(_ status: String) -> AtlasStatusTone? {
        switch status { case "inserted", "updated": .neutral; case "duplicate", "kept": nil; case "failed": .error; default: .attention }
    }
}

extension AppModel {
    /// A species named as the atlas names it, in the language chosen in 设置: the library's own name, else eBird's name in
    /// that language, else the name the file gave, else the scientific name.
    func speciesName(scientific: String?, fileName: String?, preference: SpeciesNamePreference) -> String {
        let language = preference.language()
        if let scientific, let taxon = taxaByScientific[scientific.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] {
            let shown = SpeciesNamePresentation(taxon.fields, preference: preference, fallback: personalLifeDex.localName(scientific: scientific, language: language))
            if !shown.primaryIsScientific { return shown.primary }
        }
        if let scientific, let local = personalLifeDex.localName(scientific: scientific, language: language) { return local }
        return fileName ?? scientific ?? ""
    }
    /// The species and eBird's names in the chosen language, loaded as the atlas loads them.
    func prepareSpeciesNames(_ preference: SpeciesNamePreference) async {
        if mappingTaxa.isEmpty { await reloadMappings() }
        if let store = try? await workspace.library() { await personalLifeDex.loadNames(preference.language(), store: store) }
    }
}

extension ObservationChangePolicy {
    /// The card's few words; the menu keeps the full title.
    var shortTitle: String {
        switch self { case .keepExisting: L("保留已有记录"); case .updateSource: L("仅更新内容"); case .reconcileChecklists: L("以文件为准") }
    }
    var detail: String {
        switch self { case .keepExisting: L("已有记录不变"); case .updateSource: L("更新有变化的内容，不作废"); case .reconcileChecklists: L("更名的沿用原记录，缺少的作废") }
    }
}

/// One checklist of the file being checked: its day and place, and its lines.
struct CSVReviewGroup: Identifiable {
    let id: String
    let day: String
    let place: String
    var rows: [CSVObservationRow]
    /// The one reason every line of a checklist is refused for: said once under its heading.
    var sharedIssue: String? {
        guard rows.count > 1, let issue = rows[0].issue, rows.allSatisfy({ $0.issue == issue }) else { return nil }
        return issue
    }

    /// The file's lines in their eBird checklists, newest day first; lines without a checklist group by day and place.
    static func groups(_ rows: [CSVObservationRow]) -> [CSVReviewGroup] {
        var order: [String] = [], byKey: [String: CSVReviewGroup] = [:]
        for row in rows {
            let day = row.observation?.observedOn ?? row.checklist?.observedOn ?? ""
            let place = row.location?.name ?? L("未记录地点")
            let key = row.checklist?.submissionID ?? (day + "|" + place)
            if byKey[key] == nil { order.append(key); byKey[key] = CSVReviewGroup(id: key, day: day, place: place, rows: []) }
            byKey[key]?.rows.append(row)
        }
        return order.compactMap { byKey[$0] }.enumerated().sorted { a, b in a.element.day == b.element.day ? a.offset < b.offset : a.element.day > b.element.day }.map(\.element)
    }
    /// A line's first row is this tall with or without its capsule.
    static let lineHeight: CGFloat = 20
    /// eBird's count as people read it: a number as "× 12"; "X" (seen, not counted) as 未计数.
    static func countText(_ raw: String) -> String {
        let count = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return count.uppercased() == "X" ? L("未计数") : "× " + count
    }
    /// 2026年12月2日, as the app writes dates.
    static func dayTitle(_ day: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day.isEmpty ? L("未记录日期") : day }
        return L("\(parts[0])年\(parts[1])月\(parts[2])日")
    }
    /// What a line will come to: a problem in the file first, then what the comparison with the library found.
    static func state(_ row: CSVObservationRow, _ status: ObservationImportPreviewRow?) -> ImportRowState {
        if row.issue != nil { return .problem(L("需要修正")) }
        guard let status else { return .waiting }
        switch status.disposition {
        case .new: return .new
        case .duplicate: return .existing
        case .changed: return .changed
        case .conflict: return .problem(L("冲突"))
        case .invalid: return .problem(L("需要修正"))
        }
    }
}

/// Every line of the file being checked, in its checklists, with what it will come to; a line opens to its raw fields.
/// Every line of the file being checked, in its checklists (headers pinned), with what it will come to: lines already in
/// the library read quietly with no capsule; new, changed and problem lines carry one. A line opens to its raw fields.
private struct CSVReviewSections: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let file: ObservationImportFile
    let filter: CSVLineFilter
    @Binding var opened: Int?

    var body: some View {
        let statuses = Dictionary(uniqueKeysWithValues: (model.csvPlan?.rows ?? []).map { ($0.id, $0) })
        let states = Dictionary(uniqueKeysWithValues: file.rows.map { ($0.id, CSVReviewGroup.state($0, statuses[$0.id])) })
        let groups = CSVReviewGroup.groups(file.rows).compactMap { group -> CSVReviewGroup? in
            var kept = group; kept.rows = group.rows.filter { filter.matches(states[$0.id] ?? .waiting) }
            return kept.rows.isEmpty ? nil : kept
        }
        ForEach(groups) { group in
            Section {
                let shared = group.sharedIssue
                if let shared {
                    Text(shared).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.top, 9).padding(.bottom, 2)
                }
                ForEach(group.rows) { row in line(row, state: states[row.id] ?? .waiting, status: statuses[row.id], saidAbove: shared) }
            } header: { header(group, states: states) }
        }
        if groups.isEmpty {
            Text(L("无符合条件的记录。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24)
        }
    }

    /// A checklist, as the outings list heads a month: the day and the place's own name, how many lines on the right, a line under, pinned.
    private func header(_ group: CSVReviewGroup, states: [Int: ImportRowState]) -> some View {
        let all = group.rows.map { states[$0.id] ?? .waiting }
        let new = all.filter { $0 == .new }.count, changed = all.filter { $0 == .changed }.count
        return HStack(alignment: .firstTextBaseline, spacing: AtlasStyle.Spacing.small) {
            Text.run([Text(CSVReviewGroup.dayTitle(group.day)), AtlasTypesetting.text(locationNameParts(group.place).primary)], separator: " · ").font(AtlasStyle.Scale.body.weight(.semibold))
                .foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1)
            Spacer(minLength: 8)
            Text(([L("\(group.rows.count) 条")] + (new > 0 ? [L("新增 \(new)")] : []) + (changed > 0 ? [L("有变更 \(changed)")] : [])).joined(separator: " · "))
                .font(AtlasStyle.Scale.supporting.monospacedDigit()).foregroundStyle(AtlasStyle.Palette.soft)
        }
        .padding(.top, 16).padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.12)).frame(height: 1) }
        .padding(.bottom, 2).background(AtlasStyle.Palette.content)
    }

    private func line(_ row: CSVObservationRow, state: ImportRowState, status: ObservationImportPreviewRow?, saidAbove: String?) -> some View {
        let reason = row.issue ?? status?.message, note = reason == saidAbove ? nil : reason
        let quiet = state == .existing
        let marked: Bool = { switch state { case .new, .changed, .problem: true; default: false } }()
        return VStack(alignment: .leading, spacing: 0) {
            Button { opened = opened == row.id ? nil : row.id } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: AtlasStyle.Spacing.xs) {
                        let name = model.speciesName(scientific: row.observation?.originalScientificName, fileName: row.observation?.originalCommonName, preference: preference)
                        Text(name.isEmpty ? L("第 \(row.line) 行") : name)
                            .font(AtlasStyle.Scale.body).foregroundStyle(quiet ? AtlasStyle.Palette.soft : AtlasStyle.Palette.ink).lineLimit(1)
                        if let scientific = row.observation?.originalScientificName, scientific != name {
                            Text(scientific).italic().font(AtlasStyle.Scale.supporting).foregroundStyle(quiet ? AtlasStyle.Palette.faint : AtlasStyle.Palette.soft).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if let count = row.observation?.rawCount, !count.isEmpty {
                            Text(CSVReviewGroup.countText(count)).font(AtlasStyle.Scale.supporting.monospacedDigit()).foregroundStyle(quiet ? AtlasStyle.Palette.faint : AtlasStyle.Palette.soft)
                        }
                        if marked { AtlasStatusChip(state.title, tone: state.tone) }
                    }
                    // One height with or without a capsule, so lines do not shift as the switch changes what is shown.
                    .frame(height: CSVReviewGroup.lineHeight)
                    if let note {
                        Text(note).font(AtlasStyle.Scale.supporting).foregroundStyle(state.tone == .attention ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 9).padding(.horizontal, 6).contentShape(.rect)
            }
            .buttonStyle(AtlasButtonStyle(selected: opened == row.id, kind: .row))
            .accessibilityLabel([row.observation?.originalCommonName ?? row.observation?.originalScientificName ?? L("第 \(row.line) 行"), state.title].joined(separator: L("，")))
            .accessibilityIdentifier("import.csv.row.\(row.line)")
            if opened == row.id {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("第 \(row.line) 行的原始字段")).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft)
                    if !row.warnings.isEmpty {
                        Text(row.warnings.joined(separator: " · ")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(row.raw.keys.sorted(), id: \.self) { key in
                        Text(key + L("：") + (row.raw[key] ?? "")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.ink).textSelection(.enabled)
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1).padding(.horizontal, 6) }
    }
}

/// A finished import's lines as the check showed them: in their checklists (day and place, pinned), each by its bird
/// with what became of it; lines already in the library read quietly, what changed the library carries a capsule.
private struct CSVLogSections: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let items: [ObservationImportLogItem]
    var body: some View {
        let groups = CSVLogGroup.groups(items)
        ForEach(groups) { group in
            Section {
                ForEach(group.items) { item in line(item) }
            } header: {
                HStack(alignment: .firstTextBaseline, spacing: AtlasStyle.Spacing.small) {
                    Text.run([Text(CSVReviewGroup.dayTitle(group.day)), AtlasTypesetting.text(locationNameParts(group.place).primary)], separator: " · ").font(AtlasStyle.Scale.body.weight(.semibold))
                        .foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    let inserted = group.items.filter { $0.status == "inserted" }.count, updated = group.items.filter { $0.status == "updated" }.count
                    Text(([L("\(group.items.count) 条")] + (inserted > 0 ? [L("新增 \(inserted)")] : []) + (updated > 0 ? [L("更新 \(updated)")] : [])).joined(separator: " · "))
                        .font(AtlasStyle.Scale.supporting.monospacedDigit()).foregroundStyle(AtlasStyle.Palette.soft)
                }
                .padding(.top, 16).padding(.bottom, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.12)).frame(height: 1) }
                .padding(.bottom, 2).background(AtlasStyle.Palette.content)
            }
        }
        if groups.isEmpty {
            Text(L("无符合条件的记录。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24)
        }
    }

    private func line(_ item: ObservationImportLogItem) -> some View {
        let quiet = item.status == "duplicate" || item.status == "kept"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: AtlasStyle.Spacing.xs) {
                let name = model.speciesName(scientific: item.scientificName, fileName: item.commonName, preference: preference)
                Text(name.isEmpty ? L("第 \(item.line) 行") : name).font(AtlasStyle.Scale.body)
                    .foregroundStyle(quiet ? AtlasStyle.Palette.soft : AtlasStyle.Palette.ink).lineLimit(1)
                if let scientific = item.scientificName, scientific != name {
                    Text(scientific).italic().font(AtlasStyle.Scale.supporting).foregroundStyle(quiet ? AtlasStyle.Palette.faint : AtlasStyle.Palette.soft).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let count = item.count { Text(CSVReviewGroup.countText(count)).font(AtlasStyle.Scale.supporting.monospacedDigit()).foregroundStyle(quiet ? AtlasStyle.Palette.faint : AtlasStyle.Palette.soft) }
                if let tone = CSVLogFilter.tone(item.status) { AtlasStatusChip(CSVLogFilter.title(item.status), tone: tone) }
            }
            .frame(height: CSVReviewGroup.lineHeight)
            if let message = item.message { Text(message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).textSelection(.enabled) }
        }
        .padding(.vertical, 9).padding(.horizontal, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1).padding(.horizontal, 6) }
        .accessibilityElement(children: .combine)
    }
}

/// A finished import's lines in their checklists: by day and place as the file wrote them, newest day first, each line in its file order.
struct CSVLogGroup: Identifiable {
    let id: String
    let day: String
    let place: String
    var items: [ObservationImportLogItem]
    static func groups(_ items: [ObservationImportLogItem]) -> [CSVLogGroup] {
        var order: [String] = [], byKey: [String: CSVLogGroup] = [:]
        for item in items {
            let day = item.observedOn ?? "", place = item.location ?? L("未记录地点")
            // By day and place, as the file wrote them: a record's own ID can be one per line, which would split a checklist apart.
            let key = day + "|" + place
            if byKey[key] == nil { order.append(key); byKey[key] = CSVLogGroup(id: key, day: day, place: place, items: []) }
            byKey[key]?.items.append(item)
        }
        return order.compactMap { byKey[$0] }.enumerated().sorted { a, b in a.element.day == b.element.day ? a.offset < b.offset : a.element.day > b.element.day }.map(\.element)
    }
}

/// A new source account, written with the app's own parts: whose it is as a card opening the app's menu, the two
/// fields on soft plates, the note and any error in the supporting size, 取消 and 保存账号 as the app's buttons.
private struct SourceAccountEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var error: String?
    /// An account is added for the member being shown, as the file is theirs.
    private var personID: UUID? { model.selectedPersonID }
    private var canSave: Bool { personID != nil && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isBusy }

    var body: some View {
        let people = model.snapshot?.people.filter(\.isActive) ?? []
        VStack(alignment: .leading, spacing: AtlasStyle.Spacing.medium) {
            Text(L("为 \(people.first { $0.id == personID }?.displayName ?? "") 新增 eBird 账号")).font(AtlasStyle.Scale.section)
            field(L("账号名称"), text: $username)

            Text(L("名称仅用于在本机区分账号。"))
                .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: AtlasStyle.Spacing.small) {
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(AtlasButtonStyle(kind: .secondary)).keyboardShortcut(.cancelAction)
                Button(L("保存账号")) { save() }.buttonStyle(AtlasButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(24).frame(width: 440)
        .background(AtlasStyle.Palette.content)
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft)
            TextField(label, text: text).textFieldStyle(.plain).font(AtlasStyle.Scale.body)
                .padding(.horizontal, 10).frame(height: 30)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasControlMetrics.cornerRadius))
        }
    }

    private func save() {
        guard canSave, let personID else { return }
        Task {
            do { try await model.createCSVAccount(personID: personID, username: username, externalUserID: ""); dismiss() }
            catch { self.error = model.describe(error) }
        }
    }
}

/// What the import check says about withdrawals and a file that may be the wrong one. Withdrawing is reversible, but a
/// wrong file mixes another person's birds into the atlas, which is why a doubtful one is asked about with 取消 first.
enum CSVImportWording {
    struct Confirmation: Equatable {
        let title: String
        let message: String
        /// The button that goes ahead.
        let proceed: String
        /// A doubtful file: 取消 is the default and going ahead is marked destructive.
        let cautious: Bool
    }

    static func button(toImport: Int, withdrawals: Int) -> String {
        guard withdrawals > 0 else { return L("导入 \(toImport) 条") }
        return toImport > 0 ? L("导入 \(toImport) 条 · 作废 \(withdrawals) 条") : L("作废 \(withdrawals) 条")
    }

    /// The result card's second line: what comes besides new records. Never "无变更" beside a button that withdraws.
    static func changes(_ plan: ObservationImportPlan) -> String { changes(changed: plan.changedCount, renamed: plan.policy == .reconcileChecklists ? plan.renameCount : 0, withdrawn: plan.withdrawalsApplied) }
    static func changes(changed: Int, renamed: Int, withdrawn: Int) -> String {
        let parts = [changed > 0 ? L("有变更 \(changed)") : nil, renamed > 0 ? L("更名 \(renamed)") : nil, withdrawn > 0 ? L("作废 \(withdrawn)") : nil].compactMap { $0 }
        return parts.isEmpty ? L("无变更") : parts.joined(separator: " · ")
    }
    /// A file with lines that cannot be read: nothing of it is imported, and the reasons stand with the lines.
    static func blocked(rows: Int, checklists: Int) -> String {
        rows == 0 ? L("暂不能导入：文件中没有观察记录。") :
        checklists > 0 ? L("暂不能导入：\(rows) 行需要修正，涉及 \(checklists) 份清单，原因见各清单和各行。") : L("暂不能导入：\(rows) 行需要修正，原因见各清单和各行。")
    }
    /// Records the library has and the file has not: said as that, not as if they were gone already.
    static func differences(renamed: Int, absent: Int, wholeChecklists: Int, applies: Bool, canImport: Bool) -> String {
        let counts = [renamed > 0 ? L("更名 \(renamed) 条") : nil, absent > 0 ? L("文件中没有 \(absent) 条") + (wholeChecklists > 0 ? L("（含整份清单 \(wholeChecklists) 份）") : "") : nil].compactMap { $0 }.joined(separator: " · ")
        guard canImport else { return L("与资料库中已有记录相比：\(counts)。") }
        guard applies else { return L("与资料库中已有记录不一致：\(counts)。") }
        let what = absent == 0 ? L("导入时以本文件为准，更名的沿用原记录。") : renamed > 0 ? L("导入时以本文件为准，更名的沿用原记录，缺少的作废，可在设置中恢复。") : L("导入时以本文件为准，缺少的记录作废，可在设置中恢复。")
        return L("与资料库中已有记录不一致：\(counts)。") + what
    }

    static func note(_ doubt: ObservationImportDoubt, member: String) -> String {
        switch doubt {
        case .noSharedChecklist(let stored): L("本文件与 \(member) 账号的已有 \(stored) 份清单没有一份相同，可能是其他成员的文件。")
        case .olderFile(let file, let stored):
            L("本文件最新的清单是 \(CSVReviewGroup.dayTitle(file))，资料库中已有 \(CSVReviewGroup.dayTitle(stored)) 的清单，可能是较旧的下载。")
        }
    }

    static func confirmation(toImport: Int, withdrawals: Int, doubt: ObservationImportDoubt?, member: String) -> Confirmation {
        let restore = L("作废后可在“设置 › 资料库”中恢复。")
        let parts = [withdrawals > 0 ? L("作废 \(withdrawals) 条", as: "clause") : nil, toImport > 0 ? L("导入 \(toImport) 条", as: "clause") : nil].compactMap { $0 }.joined(separator: L("、"))
        let goingOn = parts.isEmpty ? "" : L("继续导入将\(parts)。")
        switch doubt {
        case .noSharedChecklist:
            let counted = L("文件中的记录将计入 \(member) 的图鉴。") + (withdrawals > 0 ? restore : "")
            return Confirmation(title: L("本文件可能不是 \(member) 的"), message: note(doubt!, member: member) + goingOn + counted, proceed: L("仍然导入"), cautious: true)
        case .olderFile:
            return Confirmation(title: L("这可能是较旧的下载"), message: note(doubt!, member: member) + goingOn + (withdrawals > 0 ? restore : ""), proceed: L("仍然导入"), cautious: true)
        case nil:
            let title = toImport > 0 ? L("导入 \(toImport) 条，并作废 \(withdrawals) 条？") : L("作废 \(withdrawals) 条？")
            return Confirmation(title: title, message: L("这些记录已不在文件中。") + restore, proceed: toImport > 0 ? L("导入并作废") : L("作废"), cautious: false)
        }
    }
}
