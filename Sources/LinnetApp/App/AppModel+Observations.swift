import AppKit
import LinnetCore
import UniformTypeIdentifiers

/// What the checklist file just imported brought, for the page that says so.
struct ImportedChecklists: Equatable {
    let batchID: UUID
    /// Outings the library had not, and those with something new or changed in them.
    let new: Int
    let changed: Int
    /// What else it did: records withdrawn or left out, and what became of the file. Mostly nothing.
    var notes: [String] = []
}

extension AppModel {
    /// The latest outing an import brought (of what is new in it, else of what it changed), not whichever was open last.
    func showImportedOuting(_ batch: ObservationImportBatch) async {
        var latest: [String: (day: String, place: String?)] = [:], offset = 0
        if let store = try? await workspace.library() {
            while let page = try? await store.observationImportLog(batchID: batch.id, limit: 1000, offset: offset), !page.isEmpty {
                for item in page where item.status == "inserted" || item.status == "updated" {
                    if let day = item.observedOn, day > latest[item.status]?.day ?? "" { latest[item.status] = (day, item.location) }
                }
                offset += page.count
            }
        }
        if let found = latest["inserted"] ?? latest["updated"] { outingRequest = .day(found.day, place: found.place) }
        navigate(to: .outings)
    }
    func chooseObservationCSV() async {
        guard !isBusy else { return }
        let panel = Self.ebirdDownloadPanel(for: currentPerspectivePerson?.displayName)
        guard await panel.begin() == .OK, let url = panel.url else { return }
        await prepareObservationCSV(url)
    }

    func prepareObservationCSV(_ url: URL) async {
        guard !isBusy else { return }
        // The last page of the import before lies over the one that says this file is being read.
        clearCSVPreview(); justImported = nil; openOrganize(.csv)
        isPreparingCSV = true; csvMessage = nil
        let task = Task.detached(priority: .userInitiated) { try ObservationCSVImporter.read(url) }; csvReadTask = task
        defer { if csvReadTask == task { isPreparingCSV = false; csvReadTask = nil } }
        let read = await task.result
        // Given up meanwhile, by a click: the page is left already.
        guard csvReadTask == task else { return }
        do {
            let file = try read.get()
            // eBird only for now: the reader still knows iNaturalist, but the app does not offer it yet.
            if file.format.source == .inaturalist { csvRefusal = CSVRefusal(filename: url.lastPathComponent, reason: L("此文件来自 iNaturalist，目前仅支持从 eBird 下载的 MyEBirdData（ZIP 或 CSV）。")); organizeSection = nil; return }
            csvFile = file; selectedCSVRowID = file.rows.first?.id
            let library = snapshot.map { [$0.root] } ?? [], content = file.sha256
            let source = await Task.detached(priority: .userInitiated) {
                ChecklistSource(url: url, others: ChecklistDownload.otherForms(of: url, content: content), place: SourcePlaces(destination: nil, keeping: library).disposal(of: url))
            }.value
            if csvFile?.sha256 == content { csvSource = source }
            // A MyEBirdData download is the whole account: the library should end up matching it.
            if file.format == .ebirdMyData { csvPolicy = .reconcileChecklists }
            if file.format == .ebirdLifeList { csvError = ObservationImportError.lifeList.localizedDescription }
            else {
                // A member's first file: their account is made under their name, as eBird's file does not say whose it is.
                if file.format == .ebirdMyData, csvMemberAccounts(file).isEmpty, let person = currentPerspectivePerson {
                    _ = try await sourceAccount(for: person); csvAccounts = try await workspace.library().sourceAccounts(limit: 10_000)
                }
                adoptCSVMember(); csvMessage = L("已读取 \(file.rows.count) 行。")
            }
        } catch is CancellationError { csvMessage = L("已取消，未导入任何记录。"); organizeSection = nil }
        catch {
            // Read, but something after failed: said on the check page. Not read at all: where a file is chosen.
            if csvFile == nil { csvRefusal = CSVRefusal(filename: url.lastPathComponent, reason: describe(error)); organizeSection = nil } else { csvError = describe(error) }
        }
    }

    /// A file is imported for the member being shown: they are its observer, and its account is theirs (their only one,
    /// or the one they used last).
    func adoptCSVMember() {
        guard let person = selectedPersonID, let file = csvFile else { return }
        csvObserverIDs = [person]
        let mine = csvMemberAccounts(file)
        if !mine.contains(where: { $0.id == csvAccountID }) {
            let last = csvBatches.lazy.compactMap(\.sourceAccountID).first { id in mine.contains { $0.id == id } }
            csvAccountID = last ?? (mine.count == 1 ? mine[0].id : nil)
        }
    }
    /// The member's own active accounts for the file's source.
    func csvMemberAccounts(_ file: ObservationImportFile) -> [SourceAccount] {
        csvAccounts.filter { $0.fields.source == file.format.source && $0.fields.isActive && $0.fields.personID == selectedPersonID }
    }

    /// Imports and the counts of 待处理 are the member's own: read again for the member now shown.
    func reloadMemberImports() async {
        do {
            let store = try await workspace.library()
            // What each brought comes with them: told of an import before it is known, it would say nothing changed.
            await reloadImportedChecklists()
            csvBatches = try await store.observationImportBatches(personID: selectedPersonID)
            importBatches = try await store.photoImportBatches(personID: selectedPersonID)
            leaveOthersRecord()
            if !csvBatches.contains(where: { $0.id == selectedCSVBatchID }) { selectedCSVBatchID = csvBatches.first?.id }
            if !importBatches.contains(where: { $0.id == selectedImportBatchID }) { selectedImportBatchID = importBatches.first?.id }
            await reloadImportLog()
        } catch { csvError = describe(error) }
        // A file being checked was chosen for the previous member: the check stops rather than move it to another name.
        if csvFile != nil, !isImportingCSV { csvReadTask?.cancel(); clearCSVPreview() }
        csvRefusal = nil
    }

    /// A record of the member shown before gives way to the list of the records of the one shown now.
    private func leaveOthersRecord() {
        let isOthers = switch organizeSection {
        case .csvBatch(let id): !csvBatches.contains { $0.id == id }
        case .jpegBatch(let id): !importBatches.contains { $0.id == id }
        case .photoCopy(let id): PhotoCopyStatus.shared.records.first { $0.id == id }?.personID != selectedPersonID
        // Asked again for the one shown now, from the page 添加 opens on.
        case .questions: true
        case .worksArrival(let key): !key.hasPrefix(selectedPersonID?.uuidString ?? "|")
        default: false
        }
        if isOthers { organizeSection = organizeTrail.contains(.records) ? .records : nil; organizeTrail = [] } else { organizeTrail = organizeTrail.filter { $0 == .records } }
    }

    func clearCSVPreview() {
        csvPreviewTask?.cancel(); csvRequestID = UUID(); isPlanningCSV = false
        csvFile = nil; csvSource = nil; csvPlan = nil; csvAccountID = nil; csvObserverIDs = []; selectedCSVRowID = nil; csvError = nil
    }

    func scheduleCSVPreview() {
        csvPreviewTask?.cancel(); csvRequestID = UUID(); csvPlan = nil
        guard csvFile != nil, csvAccountID != nil, !csvObserverIDs.isEmpty else { isPlanningCSV = false; return }
        isPlanningCSV = true
        csvPreviewTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            await self?.updateCSVPreview()
        }
    }

    func updateCSVPreview() async {
        let request = UUID(); csvRequestID = request
        guard let file = csvFile, let account = csvAccountID, !csvObserverIDs.isEmpty, file.format != .ebirdLifeList else { csvPlan = nil; isPlanningCSV = false; return }
        let observers = Array(csvObserverIDs), policy = csvPolicy
        isPlanningCSV = true; csvError = nil
        do {
            let plan = try await workspace.library().previewObservationImport(file, accountID: account, observerIDs: observers, policy: policy)
            if request == csvRequestID { csvPlan = plan; isPlanningCSV = false }
        } catch { if request == csvRequestID { csvError = describe(error); csvPlan = nil; isPlanningCSV = false } }
    }

    func createCSVAccount(personID: UUID, username: String, externalUserID: String) async throws {
        guard let file = csvFile, !isBusy else { throw ObservationImportError.missingSelection }
        isPreparingCSV = true; defer { isPreparingCSV = false }
        let store = try await workspace.library()
        var fields = SourceAccountFields(personID: personID, source: file.format.source, username: username)
        fields.externalUserID = externalUserID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : externalUserID.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = try await store.createSourceAccount(fields)
        csvAccounts = try await store.sourceAccounts(limit: 10_000); csvAccountID = saved.id
        // Actual observers remain an explicit selection, independent of the account owner.
    }

    var canStartCSVImport: Bool { !isBusy && !isPlanningCSV && csvPlan?.canImport == true }

    func startCSVImport() {
        guard canStartCSVImport, let plan = csvPlan else { return }
        isImportingCSV = true; csvError = nil; csvMessage = nil
        let checklists = csvFile.map { CSVChecklistChange.of($0, plan: plan) } ?? []
        let leaving = csvSource.flatMap { $0.leaves ? $0.url : nil }, content = csvFile?.sha256 ?? ""
        csvTask = Task { [weak self] in
            guard let self else { return }
            var completedImport = false
            do {
                let result = try await workspace.library().importObservations(plan) { [weak self] progress in
                    Task { @MainActor [weak self] in if self?.isImportingCSV == true { self?.csvProgress = progress } }
                }
                csvMessage = result.cancelled ? L("已取消，未导入任何记录。") : L("导入完成：新增 \(result.inserted)，更新 \(result.updated)，\(result.withdrawn > 0 ? L("作废 \(result.withdrawn)，") : "")已存在 \(result.duplicates)，冲突 \(result.conflicts)。")
                selectedCSVBatchID = result.batchID
                let new = checklists.filter { $0.kind == .new }, kept = plan.changedCount - plan.changesApplied
                justImported = result.cancelled ? nil : ImportedChecklists(batchID: result.batchID, new: new.count, changed: checklists.filter { $0.kind == .changed }.count, notes: [
                    result.withdrawn > 0 ? L("已作废 \(result.withdrawn) 条") : nil, kept > 0 ? L("\(kept) 条有变更，已保留原记录") : nil,
                    result.conflicts > kept ? L("\(result.conflicts - kept) 行与已有记录冲突，未导入") : nil].compactMap { $0 })
                completedImport = !result.cancelled
                clearCSVPreview()
                // Nothing came in, as when it is given up on the check page; busy no more, or that page could not be turned.
                if result.cancelled { isImportingCSV = false; leaveBatch(); if let csvMessage { PhotoCopyStatus.shared.show(csvMessage) } }
                // Photos added from the page that says what came in are begun on 添加.
                else { organizeOrigin = nil }
                // Only a file all of which is in the library now: its conflicts would have to be looked up in it.
                if completedImport, let leaving {
                    let gone = result.conflicts > 0 ? false : await Task.detached(priority: .userInitiated) { ChecklistDownload.discard(leaving, content: content) }.value
                    let after = gone ? L("原文件已移到废纸篓。") : result.conflicts > 0 ? L("存在冲突记录，原文件保留在原位置。") : L("原文件未能移到废纸篓，保留在原位置。")
                    csvMessage = (csvMessage ?? "") + after; justImported?.notes.append(after)
                }
            } catch where error is CancellationError || Task.isCancelled {
                // Given up before the first of it was read.
                clearCSVPreview(); isImportingCSV = false; leaveBatch(); PhotoCopyStatus.shared.show(L("已取消，未导入任何记录。"))
            } catch { csvError = describe(error); csvPlan = nil }
            isImportingCSV = false; csvProgress = nil; csvTask = nil
            await refresh()
            if completedImport { await enrichImportedTaxonomyIfEnabled() }
        }
    }

    /// The outings each import brought, for what 添加 says of them.
    func reloadImportedChecklists() async {
        guard let store = try? await workspace.library(), let found = try? await store.importedChecklists(personID: selectedPersonID), !Task.isCancelled else { return }
        if importedChecklists != found { importedChecklists = found }
    }

    func cancelCSVWork() { csvReadTask?.cancel(); csvTask?.cancel() }
    /// The file being read is let go of at once: one that is not on this Mac yet may take as long as it likes.
    func cancelCSVReading() {
        guard let task = csvReadTask, csvFile == nil else { return }
        task.cancel(); csvReadTask = nil; isPreparingCSV = false; leaveBatch()
    }

    /// The accounts, the imports and how their names are matched. `onlyIfChanged`: not when none of it was written since
    /// it was last read; naming a photo reads the other pages again, and with years of checklists this took a third of a second.
    func reloadObservationData(onlyIfChanged: Bool = false) async {
        do {
            let store = try await workspace.library()
            let tables = ["source_accounts", "observation_import_batches", "observation_import_items", "taxon_source_mappings", "taxa"]
            let written = "\(snapshot?.manifest.libraryID.uuidString ?? "")|\(selectedPersonID?.uuidString ?? "")|\(try await store.changeStamp(of: tables))|"
            if onlyIfChanged, written + (selectedCSVBatchID?.uuidString ?? "") == observationDataRead, csvError == nil { return }
            observationDataRead = nil
            csvAccounts = try await store.sourceAccounts(limit: 10_000)
            await reloadImportedChecklists()
            csvBatches = try await store.observationImportBatches(personID: selectedPersonID)
            if selectedCSVBatchID == nil || !csvBatches.contains(where: { $0.id == selectedCSVBatchID }) { selectedCSVBatchID = csvBatches.first?.id }
            await reloadCSVLog(); await reloadMappings()
            observationDataRead = written + (selectedCSVBatchID?.uuidString ?? "")
        } catch { csvError = describe(error) }
    }

    func reloadCSVLog(loadMore: Bool = false) async {
        guard let id = selectedCSVBatchID else { csvLog = []; return }
        do {
            let page = try await workspace.library().observationImportLog(batchID: id, offset: loadMore ? csvLog.count : 0)
            guard selectedCSVBatchID == id else { return }
            csvLog = loadMore ? csvLog + page : page; csvLogHasMore = page.count == 500
        } catch { csvError = describe(error) }
    }

    func reloadMappings(loadMore: Bool = false) async {
        do {
            let store = try await workspace.library()
            let page = try await store.taxonMappings(offset: loadMore ? mappings.count : 0)
            mappings = loadMore ? mappings + page : page; mappingHasMore = page.count == 500
            mappingTaxa = try await store.taxa(limit: 10_000)
        } catch { csvError = describe(error) }
    }

    /// Opens, on 名称待对照, the name a species' records do not agree with it about.
    func openMapping(of taxonID: UUID) async {
        guard let store = try? await workspace.library() else { return }
        requestedMappingID = try? await store.mappingInQuestion(taxonID: taxonID, personID: selectedPersonID)
        if requestedMappingID == nil { PhotoCopyStatus.shared.show(L("未找到与此物种对应的清单名称。")) }
    }

    func correctMapping(_ mapping: TaxonSourceMapping, existingTaxonID: UUID?, newTaxon: TaxonFields?, reason: String) async throws -> Int {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isPreparingCSV = true
        let moved: Int
        do { moved = try await workspace.library().correctTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: existingTaxonID, newTaxon: newTaxon, reason: reason) }
        catch { isPreparingCSV = false; throw error }
        isPreparingCSV = false
        await reloadObservationData(); await updateCSVPreview(); await refresh()
        return moved
    }

    func withdrawObservation(_ id: UUID, reason: String) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        do { try await workspace.library().withdrawObservations([id], reason: reason) } catch { isEditingArchive = false; throw error }
        isEditingArchive = false
        await refresh()
    }

    func restoreArchive(observations: [UUID] = [], photos: [UUID] = []) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        do {
            let store = try await workspace.library()
            if !observations.isEmpty { try await store.restoreWithdrawnObservations(observations) }
            if !photos.isEmpty { try await store.restoreRemovedPhotos(photos) }
        } catch { isEditingArchive = false; throw error }
        isEditingArchive = false
        await refresh()
        // A restored work whose file is still gone is back in 整理 → 找不到的成片 at once.
        if !photos.isEmpty { await reloadWorksFolderInfo() }
    }

    func removePhotos(_ selection: PhotoEditorSelection, reason: String) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        do { try await workspace.library().removePhotos(selection.details.map(\.editToken), reason: reason) } catch { isEditingArchive = false; throw error }
        isEditingArchive = false
        // Settings brings them back; ⌘Z is still about what was done before.
        photoFeedback = L("已移除 \(selection.details.count) 张照片 · 可在“设置 › 资料库”中恢复"); photoAssociationCanUndo = false
        leaveViewer(of: Set(selection.details.map(\.photo.id)))
        await refresh()
    }

    func confirmMapping(_ mapping: TaxonSourceMapping, existingTaxonID: UUID?, newTaxon: TaxonFields?) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isPreparingCSV = true
        do { try await workspace.library().confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: existingTaxonID, newTaxon: newTaxon) }
        catch { isPreparingCSV = false; throw error }
        isPreparingCSV = false
        await reloadObservationData(); await updateCSVPreview()
        await refresh()
    }
}

/// The file a checklist import is read from: what else is the same download, and whether they go to the Trash afterwards.
struct ChecklistSource: Equatable {
    static let key = "import.trash.ebird"
    let url: URL
    let others: [URL]
    let place: SourceDisposal
    /// As last chosen.
    var wantsTrash = UserDefaults.standard.bool(forKey: key)
    var leaves: Bool { wantsTrash && place.canMove }
    var note: String {
        guard place.canMove else { return L("所在位置不支持移到废纸篓") }
        guard leaves else { return L("原文件保留在原位置") }
        return others.isEmpty ? L("导入完成后移到废纸篓") : url.pathExtension.lowercased() == "zip" ? L("导入完成后移到废纸篓，包括解压出的文件") : L("导入完成后移到废纸篓，包括对应的压缩包")
    }
    mutating func choose(trash: Bool) { wantsTrash = trash; UserDefaults.standard.set(trash, forKey: Self.key) }
}

/// Why a file chosen for import could not be read; the library is as it was.
struct CSVRefusal: Equatable {
    let filename: String
    let reason: String
    var text: String { L("无法读取“\(filename)”：\(reason)") }
}
