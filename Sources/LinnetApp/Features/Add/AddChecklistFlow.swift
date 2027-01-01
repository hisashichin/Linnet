import LinnetCore
import SwiftUI

/// What a checklist file changes in one checklist, which is one outing.
struct CSVChecklistChange: Identifiable, Equatable {
    /// `kept`: it differs, and what the library has is to stay.
    enum Kind { case new, changed, kept, same, problem }
    let id: String
    let kind: Kind
    let day: String
    let place: String
    let species: Int
    let isComplete: Bool

    /// Newest day first, as the lines are listed.
    static func of(_ file: ObservationImportFile, plan: ObservationImportPlan) -> [CSVChecklistChange] {
        let statuses = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.id, $0) })
        // A checklist that lost lines has none of them in the file to tell it by.
        let losing = plan.policy == .reconcileChecklists ? Set(plan.reconciliations.filter { $0.kind == .withdrawn }.map(\.submissionID)) : []
        return CSVReviewGroup.groups(file.rows).map { group in
            let states = group.rows.map { CSVReviewGroup.state($0, statuses[$0.id]) }
            let new = states.filter { $0 == .new }.count, differing = states.filter { $0 == .changed }.count, changed = plan.policy.writesChanges ? differing : 0
            let problem = states.contains { if case .problem = $0 { true } else { false } }
            // Lines it had already make it one the library knows.
            let kind: Kind = new > 0 && new == states.count ? .new : new + changed > 0 || losing.contains(group.id) ? .changed : problem ? .problem : differing > 0 ? .kept : .same
            return CSVChecklistChange(id: group.id, kind: kind, day: group.day, place: group.place,
                                      species: Set(group.rows.compactMap { ($0.observation?.originalScientificName).flatMap(WrittenSpecies.of) }).count,
                                      isComplete: group.rows.contains { $0.checklist.map(isComplete) ?? false })
        }
    }
    private static func isComplete(_ fields: ChecklistFields) -> Bool { OutingChecklist.isComplete(payload: fields.rawPayload) }
}

/// An eBird checklist file on its way in: what it changes, told in outings; the import; and what comes next. Its lines, its
/// account and what to do where it differs from the library are behind 更多选项.
struct AddChecklistFlow: View {
    @EnvironmentObject private var model: AppModel
    @State private var showsAccountEditor = false
    @State private var filter = CSVLineFilter.all
    @State private var opened: Int?
    @State private var showsReconciliations = false
    @State private var options: Bool?
    /// Every line of the file instead of its outings; nil while nobody chose.
    @State private var lines: Bool?
    @State private var changes: [CSVChecklistChange] = []
    /// The question asked before an import that withdraws records or may be the wrong file.
    @State private var confirmation: CSVImportWording.Confirmation?
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic

    var body: some View {
        Group {
            if model.isImportingCSV { importing }
            else if let file = model.csvFile { check(file) }
            else if let done = model.justImported { finished(done) }
            else if model.isPreparingCSV {
                AddFrame(centred: true) {
                    AddTitle(title: L("正在读取清单…"), centred: true)
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 24)
                    Button(L("取消")) { model.cancelCSVReading() }.buttonStyle(AddActionStyle()).frame(maxWidth: .infinity).padding(.top, 24).accessibilityIdentifier("import.csv.reading.cancel")
                }
            } else { Color.clear.onAppear { model.organizeSection = nil } }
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
        .onChange(of: model.csvFile?.sha256) { _, _ in filter = .all; opened = nil; showsReconciliations = false; options = nil; lines = nil }
        .onAppear { if model.csvFile != nil, model.csvPlan == nil, !model.isPlanningCSV { model.scheduleCSVPreview() } }
        .task(id: preference) { await model.prepareSpeciesNames(preference) }
    }

    // MARK: The check

    private var toImport: Int { model.csvPlan.map { $0.newCount + $0.changesApplied } ?? 0 }
    private var withdrawals: Int { model.csvPlan?.withdrawalsApplied ?? 0 }
    private var renames: Int { model.csvPlan.map { $0.policy == .reconcileChecklists ? $0.renameCount : 0 } ?? 0 }
    private var hasWork: Bool { toImport + withdrawals + renames > 0 }
    private var isBlocked: Bool { model.csvPlan?.canImport == false }

    private func check(_ file: ObservationImportFile) -> some View {
        let plan = model.csvPlan, count = { (kind: CSVChecklistChange.Kind) in changes.filter { $0.kind == kind }.count }
        let new = count(.new), changed = count(.changed), same = count(.same), kept = count(.kept), problem = count(.problem)
        let byLine = lines ?? isBlocked, asksAccount = file.format != .ebirdLifeList && model.csvAccountID == nil && !model.isPreparingCSV
        let listed = changes.filter { $0.kind == .new || $0.kind == .changed }
        let ready = plan != nil && !isBlocked, idle = ready && !hasWork
        return AddFrame {
            AddTitle(title: title(file, new, changed, kept + problem, asksAccount), subtitle: subtitle(new, changed, same, kept, problem, file))
            AddNotes { VStack(spacing: 0) { notes(file, plan: plan) } }
            if plan == nil, model.csvError == nil, !asksAccount, file.format != .ebirdLifeList { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 24) }
            if byLine { everyLine(file) } else if !listed.isEmpty { list(listed) }
        } footer: {
            VStack(spacing: 0) {
                AtlasDrawer(open: options ?? asksAccount) { choices(file, plan: plan, byLine: byLine).padding(.bottom, 16) }
                HStack(spacing: 12) {
                    if file.format != .ebirdLifeList {
                        let open = options ?? asksAccount
                        Button(open ? L("收起选项") : L("更多选项")) { options = !open }.buttonStyle(.addPill(symbol: open ? "chevron.down" : "chevron.up")).accessibilityIdentifier("add.options")
                    }
                    Spacer(minLength: 0)
                    Button(idle ? L("返回") : L("取消")) { model.clearCSVPreview(); model.leaveBatch() }.buttonStyle(AddActionStyle()).disabled(model.isBusy).accessibilityIdentifier("import.csv.cancel")
                    if idle || isBlocked || file.format == .ebirdLifeList || (plan == nil && model.csvError != nil) {
                        // Nothing can come of this file as it is; a button naming what it would do only worries.
                        Button(L("重新选择文件…")) { Task { await model.chooseObservationCSV() } }.buttonStyle(AddActionStyle(main: !idle)).disabled(model.isBusy).accessibilityIdentifier("import.csv.another")
                    } else {
                        Button(action(new, changed)) {
                            if let plan, plan.needsConfirmation {
                                confirmation = CSVImportWording.confirmation(toImport: toImport, new: new, changed: changed, withdrawals: plan.withdrawalsApplied, doubt: plan.doubt, member: memberName)
                            } else { model.startCSVImport() }
                        }
                        .buttonStyle(AddActionStyle(main: true)).disabled(!model.canStartCSVImport).accessibilityIdentifier("import.csv.confirm")
                    }
                }
            }
        }
        .task(id: "\(file.sha256)|\(plan?.rows.count ?? -1)|\(plan?.newCount ?? 0)|\(plan?.changedCount ?? 0)|\(model.csvPolicy.rawValue)") {
            guard let plan else { changes = []; return }
            let found = await Task.detached(priority: .userInitiated) { CSVChecklistChange.of(file, plan: plan) }.value
            if !Task.isCancelled { changes = found }
        }
    }

    /// `left`: outings that differ and stay as they are, by choice or for a conflict.
    private func title(_ file: ObservationImportFile, _ new: Int, _ changed: Int, _ left: Int, _ asksAccount: Bool) -> String {
        if file.format == .ebirdLifeList || (model.csvPlan == nil && model.csvError != nil) { return L("此文件未能导入") }
        if asksAccount { return L("请选择来源账号") }
        guard model.csvPlan != nil else { return L("正在比对清单…") }
        if isBlocked { return L("此文件暂不能导入") }
        if new > 0 { return L("新增 \(new) 次出行") }
        if changed > 0 { return L("\(changed) 次出行有变更") }
        if withdrawals > 0 { return L("\(withdrawals) 条记录已不在文件中") }
        if renames > 0 { return L("\(renames) 条记录已更名") }
        return hasWork ? L("清单有变更") : left > 0 ? L("没有新的出行") : L("清单没有变化")
    }
    private func subtitle(_ new: Int, _ changed: Int, _ same: Int, _ kept: Int, _ problem: Int, _ file: ObservationImportFile) -> String {
        guard model.csvPlan != nil, !isBlocked else { return file.filename }
        if new + changed + kept + problem == 0 { return hasWork ? "" : L("文件中的 \(same) 次出行均已导入") }
        return [new > 0 && changed > 0 ? L("另有 \(changed) 次有变更") : nil, kept > 0 ? L("\(kept) 次出行有变更，保留已有记录") : nil, same > 0 ? L("文件中另外 \(same) 次出行没有变化") : nil].compactMap { $0 }.joined(separator: " · ")
    }
    private func action(_ new: Int, _ changed: Int) -> String {
        guard model.csvPlan != nil else { return L("导入") }
        let gone = withdrawals > 0 ? L("作废 \(withdrawals) 条") : nil
        let come = new > 0 && changed > 0 ? L("导入 \(new) 次、更新 \(changed) 次出行") : new > 0 ? L("导入 \(new) 次出行") : changed > 0 ? L("更新 \(changed) 次出行") : nil
        let parts = [come, gone].compactMap { $0 }
        return parts.isEmpty ? L("导入") : parts.joined(separator: " · ")
    }

    /// The outings that come in or change.
    private func list(_ listed: [CSVChecklistChange]) -> some View {
        AddRows(items: listed) { item in
            AddOutingRow(date: item.day, place: item.place, detail: [L("\(item.species) 种"), item.isComplete ? L("完整清单", as: "one") : L("不完整清单", as: "one")].joined(separator: " · ")) {
                if item.kind == .changed { AtlasStatusChip(L("有变更"), tone: .attention) }
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("import.csv.checklist")
        }
    }

    /// Every line of the file, in its checklists.
    @ViewBuilder private func everyLine(_ file: ObservationImportFile) -> some View {
        let plan = model.csvPlan
        let options: [(value: CSVLineFilter, title: String, count: Int)] = [(.new, L("新增"), plan?.newCount ?? 0), (.changed, L("有变更"), plan?.changedCount ?? 0), (.problem, L("异常"), problemLines(file))]
        ImportFilterBar(all: CSVLineFilter.all, total: file.rows.count, options: options, selection: $filter) { "import.csv.filter.\($0)" }
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            CSVReviewSections(file: file, filter: ImportFilterBar.active(filter, all: .all, options: options, total: file.rows.count), opened: $opened)
        }
        if plan?.canImport != false {
            Text(L("无法对应的物种名称将列入“名称待对照”，对照前不计入图鉴。"))
                .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, AtlasStyle.Spacing.medium)
        }
    }

    /// 更多选项.
    private func choices(_ file: ObservationImportFile, plan: ObservationImportPlan?, byLine: Bool) -> some View {
        VStack(spacing: AddMetrics.gutter) {
            cards(file, plan: plan)
            AddOptionCard {
                if let source = model.csvSource, hasWork {
                    AddOptionRow(title: L("原文件"), ruled: false) { Text(source.note).lineLimit(2) } control: {
                        AtlasSegmentedControl(items: [(false, L("保留")), (true, L("移到废纸篓"))], selection: Binding(get: { source.leaves }, set: { model.csvSource?.choose(trash: $0) })) { $0 ? "import.csv.source.trash" : "import.csv.source.keep" }
                            .fixedSize().disabled(!source.place.canMove || model.isBusy)
                    }
                }
                AddOptionRow(title: L("文件内容"), ruled: model.csvSource != nil && hasWork) { Text(L("\(file.format.title) · \(file.rows.count.grouped) 行")) } control: {
                    AtlasSegmentedControl(items: [(false, L("按出行")), (true, L("逐条"))], selection: Binding(get: { byLine }, set: { lines = $0 })) { $0 ? "import.csv.lines" : "import.csv.outings" }.fixedSize()
                }
            }
        }
    }

    private var memberName: String { model.snapshot?.people.first { $0.id == model.selectedPersonID }?.displayName ?? "" }

    private func problemLines(_ file: ObservationImportFile) -> Int {
        let statuses = Dictionary(uniqueKeysWithValues: (model.csvPlan?.rows ?? []).map { ($0.id, $0) })
        return file.rows.filter { if case .problem = CSVReviewGroup.state($0, statuses[$0.id]) { true } else { false } }.count
    }

    /// The result in lines, then the choices, each a card opening the app's own menu.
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
                ImportCard(label: L("结果"), value: plan.map { L("新增 \($0.newCount) · 已存在 \($0.duplicateCount)") } ?? (model.isPlanningCSV ? L("比对中…") : L("请选择来源账号")),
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

    @ViewBuilder private func notes(_ file: ObservationImportFile, plan: ObservationImportPlan?) -> some View {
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
            if let conflicts = plan?.conflictCount, conflicts > 0 {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: L("\(conflicts) 行与已有记录冲突，不会导入，原因见各行。")) { EmptyView() }
            }
            if let plan, !plan.reconciliations.isEmpty, !empty {
                ImportNote(icon: "exclamationmark.arrow.triangle.2.circlepath", tint: plan.canImport ? AtlasStyle.Palette.amber : AtlasStyle.Palette.blue,
                           text: CSVImportWording.differences(changed: plan.changedCount - (plan.policy == .reconcileChecklists ? plan.renameCount : 0), renamed: plan.renameCount, absent: plan.withdrawalCount, wholeChecklists: plan.missingChecklistCount, applies: plan.policy == .reconcileChecklists, canImport: plan.canImport)) {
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
                    .padding(.horizontal, AddMetrics.inset).padding(.bottom, AtlasStyle.Spacing.small)
                }
            }
            if let error = model.csvError {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: error) { EmptyView() }
            }
        }
    }

    // MARK: The import, and what comes next

    private var importing: some View {
        AddFrame(centred: true) {
            AddTitle(title: L("正在导入清单…"), subtitle: model.csvFile?.filename ?? "", centred: true)
            AddMiddle { AddProgress(share: Double(model.csvProgress?.completed ?? 0) / Double(max(1, model.csvProgress?.total ?? 1))) }.padding(.top, AddMetrics.lead)
            Button(L("取消导入")) { model.cancelCSVWork() }.buttonStyle(AddActionStyle()).frame(maxWidth: .infinity).padding(.top, 24)
        }
    }

    private func finished(_ done: ImportedChecklists) -> some View {
        let names = model.organizeCounts[.pendingMappings] ?? 0
        return AddFrame(centred: true) {
            AtlasIcon(symbol: "checkmark.circle", size: 36).foregroundStyle(AtlasStyle.Palette.blue).frame(maxWidth: .infinity).padding(.bottom, 12)
            AddTitle(title: done.new > 0 && done.changed > 0 ? L("\(done.new) 次出行已导入，\(done.changed) 次已更新") : done.new > 0 ? L("\(done.new) 次出行已导入") : done.changed > 0 ? L("\(done.changed) 次出行已更新") : L("导入完成"),
                     subtitle: done.new == 0 ? "" : done.new == 1 ? L("接下来添加这次出行拍摄的照片") : L("接下来添加这些出行拍摄的照片"), centred: true)
            // What came of it and what is still to be told first, then where to go: in the order of the photos' last page.
            if !done.notes.isEmpty { VStack(spacing: 4) { ForEach(done.notes, id: \.self) { Text($0) } }
                .font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 4) }
            if let error = model.csvError { AddMiddle { ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: error) { EmptyView() } }.padding(.top, AddMetrics.lead).padding(.bottom, -AtlasStyle.Spacing.small) }
            if names > 0 {
                AddMiddle {
                    AddStrip(title: L("\(names) 个清单名称待对照", as: "title"), detail: L("对照前相应记录不计入图鉴"), waits: true) { EmptyView() } actions: {
                        Button(L("逐件确认")) { model.askQuestions(.names) }.buttonStyle(.addPill(.pending, symbol: "arrow.right"))
                    }
                }
                .padding(.top, AddMetrics.lead)
            }
            HStack(spacing: 12) {
                if let batch = model.csvBatches.first(where: { $0.id == done.batchID }) {
                    // The library is read again for a moment after the import, and no page can be turned meanwhile.
                    Button(L("查看出行")) { Task { await model.showImportedOuting(batch); model.organizeSection = nil } }.buttonStyle(AddActionStyle()).disabled(!model.allowsNavigation).accessibilityIdentifier("add.checklist.show")
                }
                Button(L("添加照片")) { Task { await model.choosePhotosToAdd() } }.buttonStyle(AddActionStyle(main: true)).accessibilityIdentifier("add.checklist.photos")
            }
            .frame(maxWidth: .infinity).padding(.top, 24)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.checklist.done")
    }
}

/// Species counted by what checklists write, before or without eBird's table.
enum WrittenSpecies {
    /// A species' two words; a subspecies counts as its species, and "sp.", slashes and hybrids as none.
    static func of(_ name: String) -> String? {
        let words = name.split(separator: " ")
        guard words.count >= 2, !name.contains("/"), !name.contains("("), !words.contains(where: { $0 == "x" || $0 == "×" || $0.hasPrefix("sp.") }) else { return nil }
        return words.prefix(2).joined(separator: " ").lowercased()
    }
}
