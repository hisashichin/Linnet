import AppKit
import NatureAtlasCore

extension AppModel {
    func runVerification() {
        guard !isBusy else { return }
        beginMaintenance(check: true)
        maintenanceTask = Task { [weak self] in
            guard let self else { return }
            do {
                verification = try await workspace.library().verifyLibrary(progress: maintenanceReporter())
                maintenanceMessage = verification?.isHealthy == true ? L("检查通过，未发现问题。") : L("检查发现问题，见“问题明细”。")
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func chooseBackupDestination() async {
        guard !isBusy else { return }
        let panel = NSSavePanel(); panel.canCreateDirectories = true; panel.title = L("创建完整备份")
        panel.message = L("不含原片和成片文件夹，需另行备份。")
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "Linnet-Backup-" + formatter.string(from: Date())
        panel.directoryURL = snapshot?.root.deletingLastPathComponent()
        guard await panel.begin() == .OK, let target = panel.url else { return }
        beginMaintenance()
        maintenanceTask = Task { [weak self] in
            guard let self else { return }
            do {
                let backup = try await workspace.library().createBackup(at: target, allowsPhotoIssues: true, progress: maintenanceReporter())
                createdBackup = backup
                maintenanceMessage = backup.photoIssues.isEmpty ? L("完整备份已创建并校验：") + target.path
                    : L("备份已创建，但资料库中有 \(backup.photoIssues.count) 张照片缺失或损坏。补齐后请重新备份。")
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func chooseBackupToInspect() async {
        guard !isBusy else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.title = L("选择完整备份"); panel.message = L("选择备份文件夹，恢复前先检查其内容。")
        panel.directoryURL = createdBackup?.root.deletingLastPathComponent() ?? snapshot?.root.deletingLastPathComponent()
        guard await panel.begin() == .OK, let root = panel.url else { return }
        backupInspection = nil; beginMaintenance()
        maintenanceTask = Task { [weak self] in
            guard let self else { return }
            do {
                let reporter = maintenanceReporter()
                let work = Task.detached(priority: .userInitiated) { try LibraryBackup.inspect(at: root, progress: reporter) }
                backupInspection = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                let missing = backupInspection?.photoIssues.count ?? 0
                maintenanceMessage = missing == 0 ? L("备份完好，可恢复到新文件夹。") : L("备份内容完整，但其中 \(missing) 张照片在备份时已缺失或损坏，其余内容可以恢复。")
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func chooseRestoreDestination() async {
        guard !isBusy, let inspection = backupInspection else { return }
        let panel = NSSavePanel(); panel.canCreateDirectories = true; panel.title = L("恢复到新文件夹")
        panel.message = L("当前资料库不变。")
        panel.nameFieldStringValue = "Linnet-Restored"; panel.directoryURL = snapshot?.root.deletingLastPathComponent()
        guard await panel.begin() == .OK, let target = panel.url else { return }
        beginMaintenance()
        maintenanceTask = Task { [weak self] in
            guard let self else { return }
            do {
                if let current = snapshot?.root { try LibraryBackup.checkIndependentLocations(current, target) }
                let reporter = maintenanceReporter()
                let work = Task.detached(priority: .userInitiated) { try LibraryBackup.restore(inspection, to: target, progress: reporter) }
                restoredLibrary = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                let missing = restoredLibrary?.photoIssues.count ?? 0
                maintenanceMessage = L("已恢复到新文件夹，当前资料库不变。") + (missing == 0 ? "" : L("其中 \(missing) 张照片仍需补齐。"))
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func openRestoredLibrary() async {
        guard !isBusy, let restoredLibrary else { return }
        isMaintenancePresented = false
        await activate(restoredLibrary.root, mode: .existing)
    }
    /// What was backed up, looked into or restored is about the library just left: in the restored one it still said
    /// "当前资料库不变" and offered to open what was already open.
    func clearMaintenanceResults() {
        createdBackup = nil; backupInspection = nil; restoredLibrary = nil
        maintenanceMessage = nil; maintenanceError = nil; maintenanceProgress = nil
    }
    func revealMaintenanceResult(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func cancelMaintenance() { maintenanceTask?.cancel() }
    private func beginMaintenance(check: Bool = false) { maintenanceIsCheck = check; isMaintaining = true; maintenanceError = nil; maintenanceMessage = nil; maintenanceProgress = nil }
    private func endMaintenance() { isMaintaining = false; maintenanceProgress = nil; maintenanceTask = nil }
    private func handleMaintenanceError(_ error: Error) {
        if error is CancellationError { maintenanceMessage = L("已取消。") }
        else { maintenanceError = describe(error) }
    }
    private func maintenanceReporter() -> @Sendable (LibraryOperationProgress) -> Void {
        { [weak self] progress in
            guard progress.total < 100 || progress.completed % 20 == 0 || progress.completed == progress.total else { return }
            Task { @MainActor [weak self] in if self?.isMaintaining == true { self?.maintenanceProgress = progress } }
        }
    }
}
