import NatureAtlasCore
import SwiftUI

struct PhotoEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let selection: PhotoEditorSelection
    @State private var rating = -1
    @State private var featured = -1
    @State private var representative = -1
    @State private var changesTitle = false
    @State private var changesDescription = false
    @State private var title = ""
    @State private var description = ""
    @State private var photographerID: UUID?
    @State private var changesCapture = false
    @State private var capture = ""
    @State private var captureOffset = ""
    @State private var changesCamera = false
    @State private var cameraID: UUID?
    @State private var showsRemoval = false
    @State private var taxonSearch = ""
    @State private var taxonID: UUID?
    @State private var taxonStatus = AssociationStatus.candidate
    @State private var taxonChanges: [UUID: AssociationStatus] = [:]
    @State private var removedTaxa = Set<UUID>()
    @State private var observationSearch = ""
    @State private var observationResults: [ObservationJournalEntry] = []
    @State private var observationTotal = 0
    @State private var addedObservations: [UUID: Observation] = [:]
    @State private var removedObservations = Set<UUID>()
    @State private var error: String?
    @State private var searchError: String?

    private var hasReference: Bool { selection.details.contains { $0.photo.fields.mediaRole == .externalReference } }
    private var existingTaxa: [Taxon] { Array(Dictionary(selection.details.flatMap { $0.taxa.map { ($0.taxon.id, $0.taxon) } }, uniquingKeysWith: { a, _ in a }).values).sorted { $0.fields.scientificName < $1.fields.scientificName } }
    private var existingObservations: [Observation] { Array(Dictionary(selection.details.flatMap { $0.observations.map { ($0.observation.id, $0.observation) } }, uniquingKeysWith: { a, _ in a }).values).sorted { $0.fields.observedOn > $1.fields.observedOn } }
    private var matchingTaxa: [Taxon] {
        Array(model.mappingTaxa.filter { taxonSearch.isEmpty || ($0.fields.scientificName + " " + $0.fields.displayName(preferredLanguages: [.chinese, .japanese, .english])).localizedCaseInsensitiveContains(taxonSearch) }.prefix(200))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(selection.details.count == 1 ? "编辑照片" : "批量编辑照片").font(.title2.weight(.semibold))
                    Text("已选择 \(selection.details.count) 张 · 仅应用下方明确指定的修改").foregroundStyle(.secondary)
                }
                Spacer()
                if model.isEditingArchive { ProgressView().controlSize(.small) }
            }.padding(.horizontal, 22).padding(.top, 20)
            Form {
                metadataSection
                taxaSection
                observationsSection
            }.formStyle(.grouped)
            VStack(alignment: .leading, spacing: 10) {
                Text(reviewText).font(.callout).fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).font(.callout).foregroundStyle(AtlasStyle.Palette.amberText).textSelection(.enabled) }
                HStack {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.isEditingArchive)
                    Button("移除照片…") { showsRemoval = true }.disabled(model.isBusy).accessibilityIdentifier("photo.remove")
                    Spacer()
                    Button("保存到 \(selection.details.count) 张照片") {
                        let edit = makeEdit()
                        Task {
                            do { try await model.savePhotoEdit(selection, edit: edit); dismiss() }
                            catch { self.error = model.describe(error) }
                        }
                    }.keyboardShortcut(.defaultAction).disabled(model.isBusy || makeEdit().isEmpty)
                }
            }.padding(.horizontal, 22).padding(.bottom, 20)
        }.frame(width: 700, height: 720)
        .onAppear {
            if let photo = selection.details.count == 1 ? selection.details.first?.photo : nil { title = photo.fields.title; description = photo.fields.description }
            addedObservations = Dictionary(uniqueKeysWithValues: selection.initialObservations.map { ($0.id, $0) })
            if let first = selection.details.first?.photo.fields {
                capture = first.correctedCaptureLocal ?? first.captureLocal ?? ""
                captureOffset = first.correctedCaptureLocal == nil ? "" : first.correctedOffsetMinutes.map(String.init) ?? ""
                cameraID = first.cameraDeviceID
            }
        }
        .task(id: observationSearch) { await searchObservations() }
        .sheet(isPresented: $showsRemoval) {
            ArchiveReasonSheet(title: "移除 \(selection.details.count) 张照片", message: "照片不再出现在图库、图鉴和统计中；JPEG 仍留在资料库里，可在设置的“资料库”中恢复，或重新导入同一文件补回。已发编号不变。", action: "移除") { reason in
                try await model.removePhotos(selection, reason: reason)
                dismiss()
            }
        }
    }

    private var metadataSection: some View {
        Section("成片信息") {
            Picker("星级", selection: $rating) {
                Text("保持原样").tag(-1); Text("清除星级").tag(0)
                ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
            }
            changePicker("精选", selection: $featured)
            changePicker("个人代表作", selection: $representative).disabled(hasReference)
            Toggle("修改标题", isOn: $changesTitle)
            if changesTitle { TextField("标题（留空即清除）", text: $title) }
            Toggle("修改描述", isOn: $changesDescription)
            if changesDescription { TextField("描述（留空即清除）", text: $description, axis: .vertical).lineLimit(2...5) }
            Picker("摄影师修正", selection: $photographerID) {
                Text("保持各自摄影师").tag(nil as UUID?)
                ForEach(model.snapshot?.people.filter(\.isActive) ?? []) { Text($0.displayName).tag($0.id as UUID?) }
            }.disabled(hasReference)
            Toggle("修正拍摄时间", isOn: $changesCapture)
            if changesCapture {
                TextField("当地时间 yyyy-MM-ddTHH:mm:ss（留空即恢复文件里的时间）", text: $capture)
                TextField("与 UTC 相差的分钟数（可留空，例如日本 540）", text: $captureOffset).disabled(capture.trimmingCharacters(in: .whitespaces).isEmpty)
                if selection.details.count > 1 { Text("会把全部所选照片设为同一时间。").font(.caption).foregroundStyle(AtlasStyle.Palette.amberText) }
            }
            Toggle("修正设备", isOn: $changesCamera)
            if changesCamera {
                Picker("设备", selection: $cameraID) {
                    Text("未知设备").tag(nil as UUID?)
                    ForEach(model.snapshot?.cameras.filter(\.isActive) ?? []) { Text($0.displayName).tag($0.id as UUID?) }
                }
            }
            if hasReference { Text("所选包含外部参考图片：原作者和许可会保留，不能指定个人摄影师、个人代表作或观察证据。").font(.caption).foregroundStyle(.secondary) }
            DisclosureGroup("所选文件") {
                ForEach(selection.details, id: \.photo.id) { Text($0.photo.fields.originalFilename).font(.caption).lineLimit(1) }
            }
        }
    }

    private var taxaSection: some View {
        Section("物种鉴定 · 可关联多个物种") {
            Text("候选仅保留待确认标注；确认表示已核对照片内容。物种关联不会自动建立观察证据。").font(.caption).foregroundStyle(.secondary)
            if !existingTaxa.isEmpty {
                DisclosureGroup("现有关联 \(existingTaxa.count) 个物种") {
                    ForEach(existingTaxa) { taxon in
                        HStack {
                            Text(taxon.fields.displayName(preferredLanguages: [.chinese, .japanese, .english]))
                            Text(existingTaxonStatus(taxon.id)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(removedTaxa.contains(taxon.id) ? "撤销移除" : "移除关联") { toggleRemoval(taxon.id) }
                        }
                    }
                }
            }
            TextField("搜索内部物种", text: $taxonSearch)
            Picker("选择物种", selection: $taxonID) {
                Text("请选择").tag(nil as UUID?)
                ForEach(matchingTaxa) { Text($0.fields.displayName(preferredLanguages: [.chinese, .japanese, .english]) + " · " + $0.fields.scientificName).tag($0.id as UUID?) }
            }
            HStack {
                Picker("鉴定", selection: $taxonStatus) { Text("候选 · 待确认").tag(AssociationStatus.candidate); Text("已人工确认").tag(AssociationStatus.confirmed) }.frame(maxWidth: 300)
                Button("加入本次修改") {
                    if let taxonID { taxonChanges[taxonID] = taxonStatus; removedTaxa.remove(taxonID) }
                }.disabled(taxonID == nil)
            }
            ForEach(taxonChanges.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                HStack {
                    Label(taxonName(id) + " · " + (taxonChanges[id] == .confirmed ? "确认" : "候选"), atlasIcon: "leaf")
                    Spacer(); Button("撤销此修改") { taxonChanges.removeValue(forKey: id) }
                }.font(.callout)
            }
            if model.mappingTaxa.isEmpty { Text("先在物种图鉴新建内部分类，或到导入中心确认来源分类映射。").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var observationsSection: some View {
        Section("观察证据 · 人工选择") {
            if hasReference { Text("外部图片不能成为个人观察证据。").foregroundStyle(.secondary) }
            else {
                Text("观察者与摄影师独立保留。选择记录只建立证据关联，不改变观察者、数量或鉴定。").font(.caption).foregroundStyle(.secondary)
                if !existingObservations.isEmpty {
                    DisclosureGroup("现有观察关联 \(existingObservations.count) 条") {
                        ForEach(existingObservations) { observation in
                            HStack {
                                Text(observationLabel(observation)).font(.caption)
                                Spacer()
                                Button(removedObservations.contains(observation.id) ? "撤销移除" : "移除关联") {
                                    if removedObservations.contains(observation.id) { removedObservations.remove(observation.id) }
                                    else { removedObservations.insert(observation.id); addedObservations.removeValue(forKey: observation.id) }
                                }
                            }
                        }
                    }
                }
                TextField("搜索观察名称、地点或来源 ID", text: $observationSearch)
                Text("匹配 \(observationTotal) 条，显示前 50 条；可继续缩小搜索。").font(.caption).foregroundStyle(.secondary)
                if let searchError { Text(searchError).font(.caption).foregroundStyle(AtlasStyle.Palette.amberText) }
                if !observationResults.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(observationResults) { entry in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(observationLabel(entry.observation)).font(.callout)
                                        Text(entry.observers.map(\.displayName).joined(separator: "、") + " · " + (entry.location?.fields.name ?? "地点未记录")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(addedObservations[entry.id] == nil ? "关联" : "已加入") {
                                        addedObservations[entry.id] = entry.observation; removedObservations.remove(entry.id)
                                    }.disabled(addedObservations[entry.id] != nil)
                                }
                            }
                        }
                    }.frame(height: 150)
                }
                ForEach(addedObservations.values.sorted { $0.id.uuidString < $1.id.uuidString }) { observation in
                    HStack {
                        Text("将关联：" + observationLabel(observation)).font(.caption)
                        Spacer(); Button("撤销此修改") { addedObservations.removeValue(forKey: observation.id) }
                    }
                }
            }
        }
    }

    private func changePicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) { Text("保持原样").tag(-1); Text("设为是").tag(1); Text("设为否").tag(0) }
    }
    private func taxonName(_ id: UUID) -> String { model.mappingTaxa.first { $0.id == id }?.fields.displayName(preferredLanguages: [.chinese, .japanese, .english]) ?? id.uuidString }
    private func existingTaxonStatus(_ id: UUID) -> String {
        let links = selection.details.flatMap(\.taxa).filter { $0.taxon.id == id }
        return "\(links.count) 张 · \(links.filter { $0.link.fields.status == .confirmed }.count) 已确认" + (removedTaxa.contains(id) ? " · 将移除" : "")
    }
    private func toggleRemoval(_ id: UUID) { if removedTaxa.contains(id) { removedTaxa.remove(id) } else { removedTaxa.insert(id); taxonChanges.removeValue(forKey: id) } }
    private func observationLabel(_ observation: Observation) -> String { observation.fields.observedOn + " · " + (observation.fields.originalCommonName ?? observation.fields.originalScientificName ?? "未鉴定") + " · " + (observation.fields.sourceRecordID ?? "手动记录") }
    private func makeEdit() -> PhotoEdit {
        var edit = PhotoEdit()
        if rating >= 0 { edit.rating = .set(rating == 0 ? nil : Int64(rating)) }
        if featured >= 0 { edit.featured = .set(featured == 1) }
        if !hasReference, representative >= 0 { edit.personalRepresentative = .set(representative == 1) }
        if changesTitle { edit.title = .set(title) }; if changesDescription { edit.description = .set(description) }
        if !hasReference, let photographerID { edit.photographerID = .set(photographerID) }
        if changesCapture {
            let time = capture.trimmingCharacters(in: .whitespacesAndNewlines)
            edit.correctedCaptureLocal = .set(time.isEmpty ? nil : time)
            edit.correctedOffsetMinutes = .set(time.isEmpty ? nil : Int64(captureOffset.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        if changesCamera { edit.cameraDeviceID = .set(cameraID) }
        edit.taxa = taxonChanges.map { .identify($0.key, $0.value) } + removedTaxa.map { .remove($0) }
        edit.addObservations = Set(addedObservations.keys); edit.removeObservations = removedObservations
        return edit
    }
    private var reviewText: String {
        let edit = makeEdit()
        var changes: [String] = []
        if rating >= 0 { changes.append(rating == 0 ? "清除星级" : "\(rating) 星") }
        if featured >= 0 { changes.append(featured == 1 ? "设为精选" : "取消精选") }
        if representative >= 0 && !hasReference { changes.append(representative == 1 ? "设为个人代表作" : "取消个人代表作") }
        if changesTitle { changes.append("替换标题") }; if changesDescription { changes.append("替换描述") }
        if let photographerID, !hasReference { changes.append("摄影师改为 " + (model.snapshot?.people.first { $0.id == photographerID }?.displayName ?? "")) }
        if changesCapture { changes.append(capture.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "恢复文件里的拍摄时间" : "修正拍摄时间") }
        if changesCamera { changes.append("修正设备") }
        if !taxonChanges.isEmpty { changes.append("标注 \(taxonChanges.count) 个物种") }; if !removedTaxa.isEmpty { changes.append("移除 \(removedTaxa.count) 个物种关联及相应封面") }
        if !edit.addObservations.isEmpty { changes.append("关联 \(edit.addObservations.count) 条观察") }; if !removedObservations.isEmpty { changes.append("移除 \(removedObservations.count) 条观察关联") }
        return changes.isEmpty ? "请选择要修改的项目。" : "将应用到全部 \(selection.details.count) 张：" + changes.joined(separator: "；") + "。"
    }
    private func searchObservations() async {
        guard !hasReference else { return }
        do {
            try await Task.sleep(for: .milliseconds(200))
            var filter = ObservationJournalFilter(); filter.search = observationSearch
            let page = try await model.workspace.library().observationJournal(filter, limit: 50)
            guard !Task.isCancelled else { return }
            observationResults = page.entries; observationTotal = page.total; searchError = nil
        } catch is CancellationError { }
        catch { if !Task.isCancelled { searchError = model.describe(error) } }
    }
}
