import LinnetCore
import SwiftUI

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
        ["inserted": L("已新增"), "updated": L("已更新", as: "status"), "duplicate": L("已存在"), "kept": L("保留原记录"), "conflict": L("冲突，保留原记录"), "cancelled": L("已取消"), "failed": L("失败")][status] ?? status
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
struct CSVReviewSections: View {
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
        let written = model.speciesName(scientific: row.observation?.originalScientificName, fileName: row.observation?.originalCommonName, preference: preference), name = written.isEmpty ? L("第 \(row.line) 行") : written
        let marked: Bool = { switch state { case .new, .changed, .problem: true; default: false } }()
        return VStack(alignment: .leading, spacing: 0) {
            Button { opened = opened == row.id ? nil : row.id } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: AtlasStyle.Spacing.xs) {
                        Text(name)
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
            .accessibilityLabel([name, state.title].joined(separator: L("，")))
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
struct CSVLogSections: View {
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
            if let message = item.message { Text(item.status == "failed" ? AddChecklistRecord.reason(message) : message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).textSelection(.enabled) }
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
struct SourceAccountEditor: View {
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
    static func changes(_ plan: ObservationImportPlan) -> String { changes(changed: plan.changesApplied, kept: plan.changedCount - plan.changesApplied, renamed: plan.policy == .reconcileChecklists ? plan.renameCount : 0, withdrawn: plan.withdrawalsApplied) }
    static func changes(changed: Int, kept: Int = 0, renamed: Int, withdrawn: Int) -> String {
        let parts = [changed > 0 ? L("有变更 \(changed)") : nil, kept > 0 ? L("保留原记录 \(kept)") : nil, renamed > 0 ? L("更名 \(renamed)") : nil, withdrawn > 0 ? L("作废 \(withdrawn)") : nil].compactMap { $0 }
        return parts.isEmpty ? L("无变更") : parts.joined(separator: " · ")
    }
    /// A file with lines that cannot be read: nothing of it is imported, and the reasons stand with the lines.
    static func blocked(rows: Int, checklists: Int) -> String {
        rows == 0 ? L("暂不能导入：文件中没有观察记录。") :
        checklists > 0 ? L("暂不能导入：\(rows) 行需要修正，涉及 \(checklists) 份清单，原因见各清单和各行。") : L("暂不能导入：\(rows) 行需要修正，原因见各清单和各行。")
    }
    /// Records the library has and the file has not: said as that, not as if they were gone already.
    static func differences(changed: Int = 0, renamed: Int, absent: Int, wholeChecklists: Int, applies: Bool, canImport: Bool) -> String {
        let counts = [changed > 0 ? L("内容有变更 \(changed) 条") : nil, renamed > 0 ? L("更名 \(renamed) 条") : nil, absent > 0 ? L("文件中没有 \(absent) 条") + (wholeChecklists > 0 ? L("（含整份清单 \(wholeChecklists) 份）") : "") : nil].compactMap { $0 }.joined(separator: " · ")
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

    /// Sentences one after another: only Chinese and Japanese put nothing between them.
    private static func said(_ sentences: String...) -> String {
        sentences.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: InterfaceLanguage.current == .english ? " " : "")
    }

    /// `toImport` counts records, for a file that may be the wrong one; `new` and `changed` the outings the button named.
    static func confirmation(toImport: Int, new: Int = 0, changed: Int = 0, withdrawals: Int, doubt: ObservationImportDoubt?, member: String) -> Confirmation {
        let restore = L("作废后可在“设置 › 资料库”中恢复。")
        let parts = withdrawals > 0 && toImport > 0 ? L("作废 \(withdrawals) 条、导入 \(toImport) 条", as: "clause") : withdrawals > 0 ? L("作废 \(withdrawals) 条", as: "clause") : toImport > 0 ? L("导入 \(toImport) 条", as: "clause") : ""
        let goingOn = parts.isEmpty ? "" : L("继续导入将\(parts)。")
        switch doubt {
        case .noSharedChecklist:
            return Confirmation(title: L("本文件可能不是 \(member) 的"), message: said(note(doubt!, member: member), goingOn, L("文件中的记录将计入 \(member) 的图鉴。"), withdrawals > 0 ? restore : ""), proceed: L("仍然导入"), cautious: true)
        case .olderFile:
            return Confirmation(title: L("这可能是较旧的下载"), message: said(note(doubt!, member: member), goingOn, withdrawals > 0 ? restore : ""), proceed: L("仍然导入"), cautious: true)
        case nil:
            let title = new > 0 && changed > 0 ? L("导入 \(new) 次、更新 \(changed) 次出行，并作废 \(withdrawals) 条？") : new > 0 ? L("导入 \(new) 次出行，并作废 \(withdrawals) 条？") : changed > 0 ? L("更新 \(changed) 次出行，并作废 \(withdrawals) 条？")
                : toImport > 0 ? L("导入 \(toImport) 条，并作废 \(withdrawals) 条？") : L("作废 \(withdrawals) 条？")
            return Confirmation(title: title, message: said(L("作废的记录已不在文件中。"), restore), proceed: toImport > 0 ? L("导入并作废") : L("作废"), cautious: false)
        }
    }
}
