import NatureAtlasCore
import SwiftUI

struct LifeDexPreparationView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var flow = LifeDexPreparationModel()
    @State private var evidenceDetail: LifeDexReviewRecord?
    @State private var ownershipRecord: LifeDexReviewRecord?
    @State private var proposedDetail: LifeDexEntryProposal?
    @State private var confirmsApply = false
    @State private var previewPerson: UUID?
    @State private var previewPage = 0
    @State private var newOnly = true

    var body: some View {
        VStack(spacing: 0) {
            title
            HStack(spacing: 12) {
                step("1 证据审核", active: flow.stage == .review)
                AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(.tertiary)
                step("2 授号预览", active: flow.stage == .preview)
                AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(.tertiary)
                step("3 完成", active: flow.stage == .complete)
                Spacer()
            }.padding(.horizontal, 20).padding(.bottom, 12)
            Divider()
            if let error = flow.error { Text(error).font(.callout).foregroundStyle(AtlasStyle.Palette.amberText).frame(maxWidth: .infinity, alignment: .leading).padding(12).accessibilityIdentifier("lifedex.activation.error") }
            if let progress = flow.progress { HStack { ProgressView().controlSize(.small); Text(progress).font(.callout); Spacer() }.padding(12) }
            switch flow.stage {
            case .review: review
            case .preview: preview
            case .complete: completion
            }
        }
        .frame(minWidth: 820, idealWidth: 900, maxWidth: 1040, minHeight: 540, idealHeight: 640, maxHeight: 800)
        .buttonStyle(AtlasButtonStyle())
        .interactiveDismissDisabled(flow.working)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lifedex.preparation")
        .task { await flow.bootstrap(app) }
        .onChange(of: flow.category) { _, _ in flow.page = 0 }
        .onChange(of: flow.search) { _, _ in flow.page = 0 }
        .sheet(item: $evidenceDetail) { record in LifeDexEvidenceDetail(record: record, openSource: { openSource(record) }) }
        .sheet(item: $ownershipRecord) { record in LifeDexOwnershipEditor(record: record, people: flow.people) { owners, reason in try await flow.correctOwnership(record, owners: owners, reason: reason, app: app) } }
        .sheet(item: $proposedDetail) { entry in proposalDetail(entry) }
        .confirmationDialog("确认应用此图鉴预览？", isPresented: $confirmsApply, titleVisibility: .visible) {
            Button("确认备份并应用永久编号") { Task { await flow.applyConfirmed(app) } }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将先创建并校验完整备份，再应用当前预览。永久编号不能重排或重用；后续补录历史只追加新号。")
        }
    }
    private var title: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text("准备个人图鉴").font(.title2.weight(.semibold))
                Text("本次资料库：" + app.libraryDisplayName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .atlasTooltip(app.snapshot?.root.path ?? "")
            }
            Spacer()
            Button("关闭") { dismiss() }.disabled(flow.working).keyboardShortcut(.cancelAction)
        }.padding(20)
    }
    private func step(_ title: String, active: Bool) -> some View {
        Text(title).font(.callout.weight(active ? .semibold : .regular)).foregroundStyle(active ? Color.primary : Color.secondary)
    }
    private var review: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ForEach(flow.people) { person in
                    Toggle(person.photographerCode + " · " + person.displayName, isOn: Binding(get: { flow.personIDs.contains(person.id) }, set: { value in
                        if value { flow.personIDs.insert(person.id) } else { flow.personIDs.remove(person.id) }
                        Task { await flow.load(app) }
                    })).toggleStyle(.checkbox)
                }
                Spacer()
                if flow.loading { ProgressView().controlSize(.small) }
            }.padding(.horizontal, 20).padding(.vertical, 10).disabled(flow.working)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 4) {
                    ForEach(LifeDexReviewCategory.allCases) { category in
                        Button { flow.category = category } label: {
                            HStack { Text(category.title); Spacer(); Text("\(flow.count(category))").monospacedDigit().foregroundStyle(.secondary) }.padding(.horizontal, 10).frame(height: 36)
                        }.buttonStyle(AtlasButtonStyle(selected: flow.category == category, kind: .row)).accessibilityIdentifier("lifedex.review.category." + category.rawValue)
                    }
                    Spacer()
                    Text("同一证据可能有多项问题，不累计为物种数。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(8)
                }.padding(8).frame(width: 155)
                Divider()
                VStack(spacing: 0) {
                    HStack {
                        TextField("搜索证据、用户或日期", text: $flow.search).textFieldStyle(.roundedBorder)
                        Button("选择此页") { flow.selected.formUnion(flow.pageRecords.map(\.id)); flow.evidenceAcknowledged = false }.disabled(flow.pageRecords.isEmpty)
                            .accessibilityIdentifier("lifedex.review.selectPage")
                        Button("清除选择") { flow.selected = []; flow.evidenceAcknowledged = false }.disabled(flow.selected.isEmpty)
                    }.padding(12)
                    if flow.loading && flow.records.isEmpty { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else if flow.filtered.isEmpty {
                        AtlasUnavailable(title: "此处没有待核对的证据", icon: "checkmark.circle", description: flow.records.isEmpty ? "先导入观察或照片并确认物种；没有发现时不会创建空白图鉴卡片。" : "选择其他审核类别，或继续查看授号预览。")
                    } else {
                        List(flow.pageRecords) { record in
                            HStack(spacing: 12) {
                                Toggle(isOn: Binding(get: { flow.selected.contains(record.id) }, set: { value in if value { flow.selected.insert(record.id) } else { flow.selected.remove(record.id) }; flow.evidenceAcknowledged = false })) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(record.displayTitle).font(.body.weight(.medium)).lineLimit(1)
                                        Text(record.ownerSummary + " · " + record.displayDate).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        Text(record.issueSummary).font(.caption).foregroundStyle(record.canConfirmProvenance ? Color.secondary : AtlasStyle.Palette.amberText).lineLimit(2)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.toggleStyle(.checkbox).accessibilityIdentifier("lifedex.review.record." + record.id)
                                Menu {
                                    Button("查看原始证据") { evidenceDetail = record }
                                    Button("核对与修正归属…") { ownershipRecord = record }
                                } label: { AtlasIcon(symbol: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 30)
                                    .accessibilityLabel("证据操作").contextMenu {
                                        Button("查看原始证据") { evidenceDetail = record }
                                        Button("核对与修正归属…") { ownershipRecord = record }
                                    }
                            }.padding(.vertical, 6).accessibilityElement(children: .contain)
                                .accessibilityAction(named: Text("查看原始证据")) { evidenceDetail = record }
                                .accessibilityAction(named: Text("核对与修正归属")) { ownershipRecord = record }
                                .contextMenu {
                                    Button("查看原始证据") { evidenceDetail = record }
                                    Button("核对与修正归属…") { ownershipRecord = record }
                                }
                        }.listStyle(.inset).accessibilityIdentifier("lifedex.review.records")
                    }
                    HStack {
                        Text("\(flow.filtered.count) 项 · 已选 \(flow.selected.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button("上一页") { flow.page -= 1 }.disabled(flow.page == 0)
                        Text("\(flow.page + 1) / \(max(1, (flow.filtered.count + 49) / 50))").font(.caption).monospacedDigit()
                        Button("下一页") { flow.page += 1 }.disabled((flow.page + 1) * 50 >= flow.filtered.count).accessibilityIdentifier("lifedex.review.nextPage")
                    }.padding(12)
                }.disabled(flow.working)
            }
            Divider()
            reviewActions
        }
    }
    private var reviewActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = flow.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            TextField("填写审核依据；例如已核对原始清单及实际观察者", text: $flow.reason, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...2).accessibilityIdentifier("lifedex.review.reason")
            Toggle("我已逐项核对所选记录，确认真实发现、物种鉴定及个人归属无误", isOn: $flow.evidenceAcknowledged).toggleStyle(.checkbox).font(.callout)
                .accessibilityIdentifier("lifedex.review.acknowledge")
            HStack(spacing: 10) {
                Button("确认所选个人证据") { Task { await flow.assess(.verified, app: app) } }.buttonStyle(AtlasButtonStyle(kind: .primary))
                    .disabled(!flow.canConfirmEvidence || flow.loading).accessibilityIdentifier("lifedex.review.confirm")
                Menu("其他审核结论") {
                    Button("标记为测试数据") { Task { await flow.assess(.excludedTest, app: app) } }
                    Button("保留待审核") { Task { await flow.assess(.needsReview, app: app) } }
                }.disabled(flow.selected.isEmpty || flow.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || flow.working)
                Spacer()
                Button("生成授号预览") { Task { await flow.generatePreview(app) } }.atlasOperationAction()
                    .disabled(flow.loading || flow.working || flow.personIDs.isEmpty).accessibilityIdentifier("lifedex.preview.generate")
            }
        }.padding(16).disabled(flow.working)
    }
    private var preview: some View {
        VStack(spacing: 0) {
            if let preview = flow.preview {
                HStack(spacing: 24) {
                    ForEach(preview.people, id: \.person.id) { owner in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(owner.person.photographerCode + (owner.isInitialization ? " · 首次启用" : " · 追加与更新")).font(.headline)
                            Text("新增 \(owner.newEntries) 种 · 更新 \(owner.updatedEntries) 项").font(.callout)
                            if owner.newEntries > 0 { Text(String(format: "No. %04d – %04d", owner.nextNumberBefore, owner.nextNumberAfter - 1)).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("\(preview.reviews.count) 个审核原因\n可能涉及重复证据").font(.caption).foregroundStyle(.secondary)
                }.padding(20)
                Divider()
                HStack {
                    Picker("用户", selection: $previewPerson) { Text("所选成员").tag(nil as UUID?); ForEach(flow.people.filter { flow.personIDs.contains($0.id) }) { Text($0.photographerCode).tag($0.id as UUID?) } }.frame(width: 190)
                    Toggle("仅看新增", isOn: $newOnly).toggleStyle(.checkbox)
                    Spacer(); Text("点击条目核对来源").font(.caption).foregroundStyle(.secondary)
                }.padding(12)
                List(previewRows(preview)) { entry in
                    Button { proposedDetail = entry } label: {
                        HStack(spacing: 16) {
                            Text(ownerCode(entry.personID)).font(.caption).foregroundStyle(.secondary).frame(width: 30)
                            Text(String(format: "No. %04d", entry.permanentNumber)).font(.system(.body, design: .monospaced)).frame(width: 90, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(taxonName(entry.taxonID)).lineLimit(1)
                                Text(entry.isNew ? "新增收录" : "已收录 · 原号保留").font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(entry.state.discovery?.firstKnownOn ?? "日期待核对").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                            AtlasIcon(symbol: "chevron.right", size: 14)
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("lifedex.preview.entry." + entry.id.uuidString)
                }.listStyle(.inset).accessibilityIdentifier("lifedex.preview.entries")
                HStack {
                    Button("上一页") { previewPage -= 1 }.disabled(previewPage == 0)
                    Text("\(previewPage + 1) / \(max(1, (allPreviewRows(preview).count + 49) / 50))").font(.caption).monospacedDigit()
                    Button("下一页") { previewPage += 1 }.disabled((previewPage + 1) * 50 >= allPreviewRows(preview).count)
                    Spacer()
                    if !flow.hasChanges { Text("没有待应用的变更").font(.callout).foregroundStyle(.secondary) }
                }.padding(.horizontal, 16).padding(.bottom, 8)
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button("选择备份位置…") { Task { await flow.chooseBackup(app) } }.atlasOperationAction().accessibilityIdentifier("lifedex.backup.choose")
                        Text(flow.backupURL?.path ?? "先创建并校验完整备份，再应用预览").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Toggle("我已检查预览，并理解永久编号不可重排或重用", isOn: $flow.permanentAcknowledged).toggleStyle(.checkbox).font(.callout).accessibilityIdentifier("lifedex.permanent.acknowledge")
                    HStack {
                        Button("返回审核") { flow.stage = .review; flow.permanentAcknowledged = false }.disabled(flow.working)
                        Button("重新生成预览") { Task { await flow.generatePreview(app) } }.disabled(flow.working || flow.loading)
                        Spacer()
                        Button("备份并应用预览") { confirmsApply = true }.buttonStyle(AtlasButtonStyle(kind: .primary)).disabled(!flow.canApply)
                            .accessibilityIdentifier("lifedex.apply.confirm")
                    }
                }.padding(16).disabled(flow.working)
            } else {
                AtlasUnavailable(title: "需要重新生成预览", icon: "arrow.clockwise", description: "资料库变化后必须重新核对，不能继续应用旧预览。")
                Button("重新生成预览") { Task { await flow.generatePreview(app) } }.atlasOperationAction().padding(20)
            }
        }
        .onChange(of: previewPerson) { _, _ in previewPage = 0 }
        .onChange(of: newOnly) { _, _ in previewPage = 0 }
        .onChange(of: flow.preview?.id) { _, _ in previewPage = 0 }
    }
    private var completion: some View {
        VStack(alignment: .center, spacing: 20) {
            Spacer()
            AtlasIcon(symbol: "checkmark.shield", size: 38).foregroundStyle(.secondary)
            Text("图鉴已安全更新").font(.title2.weight(.semibold))
            if let receipt = flow.receipt {
                Text("新增 \(receipt.preview.newEntryCount) 个个人条目 · 更新 \(receipt.preview.changedEntryCount) 项\n已有永久编号保持不变").multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            if let backup = flow.backup { Button("在 Finder 中显示完整备份") { app.revealMaintenanceResult(backup.root) }.atlasTextAction() }
            Button("开始浏览图鉴") { dismiss() }.buttonStyle(AtlasButtonStyle(kind: .primary, actionSize: .regular)).accessibilityIdentifier("lifedex.complete")
            Spacer()
        }.frame(maxWidth: .infinity).padding(24)
    }
    private func allPreviewRows(_ preview: LifeDexPreview) -> [LifeDexEntryProposal] { preview.entries.filter { (previewPerson == nil || $0.personID == previewPerson) && (!newOnly || $0.isNew) } }
    private func previewRows(_ preview: LifeDexPreview) -> [LifeDexEntryProposal] { Array(allPreviewRows(preview).dropFirst(previewPage * 50).prefix(50)) }
    private func ownerCode(_ id: UUID) -> String { flow.people.first { $0.id == id }?.photographerCode ?? "" }
    private func taxonName(_ id: UUID) -> String { flow.records.flatMap(\.taxa).first { $0.id == id }?.fields.displayName(preferredLanguages: [.chinese, .japanese, .english]) ?? app.personalLifeDex.records.first { $0.id == id }?.taxon.fields.scientificName ?? "分类待核对" }
    private func proposalDetail(_ entry: LifeDexEntryProposal) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(ownerCode(entry.personID) + " · " + String(format: "No. %04d", entry.permanentNumber)).font(.headline)
            Text(taxonName(entry.taxonID)).font(.title2)
            Text("首次已知发现：" + (entry.state.discovery?.firstKnownOn ?? "待核对")).foregroundStyle(.secondary)
            List(entry.state.evidence, id: \.recordID) { evidence in
                if let record = flow.records.first(where: { $0.selection.kind == evidence.kind && $0.selection.recordID == evidence.recordID }) {
                    VStack(alignment: .leading, spacing: 5) { Text(record.displayTitle); Text(record.ownerSummary + " · " + record.displayDate).font(.caption).foregroundStyle(.secondary); if let location = record.location { Text(compactLocationName(location.fields.name)).font(.caption) } }
                }
            }
            Button("关闭") { proposedDetail = nil }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(width: 640, height: 450)
    }
    private func openSource(_ record: LifeDexReviewRecord) {
        app.isLifeDexPreparationPresented = false
        if let observation = record.observation {
            Task { await app.openOuting(forObservation: observation.id) }
        } else if let photo = record.photo {
            app.selectedPersonID = photo.fields.photographerPersonID; app.photoFilter = PhotoBrowseFilter(); app.photoImportPaths = [photo.fields.relativePath]; app.selection = .photos
            Task { await app.reloadPhotoLibrary(); app.selectedPhotoID = photo.id; app.selectedPhotoIDs = [photo.id]; app.setInspectorVisible(true) }
        }
    }
}

private struct LifeDexEvidenceDetail: View {
    let record: LifeDexReviewRecord
    let openSource: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(record.displayTitle).font(.title2.weight(.semibold))
            if let photo = record.photo { StoredPhotoImage(photoID: photo.id, fill: false).frame(height: 180); Text("原始审核素材，不作为图鉴代表照片").font(.caption).foregroundStyle(.secondary) }
            LabeledContent("实际归属", value: record.ownerSummary)
            LabeledContent("原始日期", value: record.displayDate)
            LabeledContent("地点") { AtlasTypesetting.text(record.location.map { compactLocationName($0.fields.name) } ?? "未记录") }
            if let observation = record.observation {
                LabeledContent("原始学名", value: observation.fields.originalScientificName ?? "未提供")
                LabeledContent("来源记录", value: observation.fields.sourceRecordID ?? "独立观察")
            }
            Text(record.issueSummary).font(.callout).foregroundStyle(.secondary)
            if let assessment = record.assessment { Text("最近审核依据：" + assessment.reason).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            HStack { Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction); Spacer(); Button("在原页面核对") { openSource() }.atlasTextAction() }
        }.padding(24).frame(width: 640, height: record.photo == nil ? 420 : 570)
    }
}

private struct LifeDexOwnershipEditor: View {
    let record: LifeDexReviewRecord
    let people: [Person]
    let save: (Set<UUID>, String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var owners = Set<UUID>()
    @State private var reason = ""
    @State private var acknowledged = false
    @State private var working = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(record.photo == nil ? "核对实际观察者" : "核对实际摄影师").font(.title2.weight(.semibold))
            Text(record.displayTitle).foregroundStyle(.secondary).lineLimit(2)
            Text("当前归属：" + record.ownerSummary).font(.callout)
            ForEach(people) { person in
                Toggle(person.displayName, isOn: Binding(get: { owners.contains(person.id) }, set: { value in
                    if record.photo != nil { owners = value ? [person.id] : [] }
                    else if value { owners.insert(person.id) } else { owners.remove(person.id) }
                })).toggleStyle(.checkbox)
            }
            TextField("填写修正依据", text: $reason).textFieldStyle(.roundedBorder)
            Toggle("我已核对原始证据，确认实际人员归属", isOn: $acknowledged).toggleStyle(.checkbox)
            Text("只修正明确的人员归属并保存审核记录。不会改动原始文件或永久编号，修正后仍需重新确认个人证据。").font(.callout).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(AtlasStyle.Palette.amberText).font(.callout) }
            Spacer()
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("确认归属修正") { Task {
                    working = true
                    do { try await save(owners, reason); dismiss() } catch { self.error = error.localizedDescription }
                    working = false
                } }.disabled(!acknowledged || owners.isEmpty || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
            }
        }.padding(24).frame(width: 570, height: 450).interactiveDismissDisabled(working)
        .onAppear { owners = Set(record.owners.map(\.id)).intersection(people.map(\.id)) }
    }
}
