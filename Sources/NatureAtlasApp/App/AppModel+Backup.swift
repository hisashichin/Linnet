import AppKit
import NatureAtlasCore

extension AppModel {
    func runVerification() {
        guard !isBusy else { return }
        beginMaintenance()
        maintenanceTask = Task { [weak self] in
            guard let self else { return }
            do {
                verification = try await workspace.library().verifyLibrary(progress: maintenanceReporter())
                maintenanceMessage = verification?.isHealthy == true ? "完整检查通过。" : "完整检查发现需要处理的项目，见“问题明细”。"
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func chooseBackupDestination() async {
        guard !isBusy else { return }
        let panel = NSSavePanel(); panel.canCreateDirectories = true; panel.title = "创建完整备份"
        panel.message = "备份记录、以前导入的成片和缩略图，保存到新文件夹。原片与成片文件夹不在其中。"
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "NatureAtlas-Backup-" + formatter.string(from: Date())
        panel.directoryURL = snapshot?.root.deletingLastPathComponent()
        guard await panel.begin() == .OK, let target = panel.url else { return }
        beginMaintenance()
        maintenanceTask = Task { [weak self] in
            guard let self else { return }
            do {
                let backup = try await workspace.library().createBackup(at: target, allowsPhotoIssues: true, progress: maintenanceReporter())
                createdBackup = backup
                maintenanceMessage = backup.photoIssues.isEmpty ? "完整备份已创建并校验：" + target.path
                    : "备份已创建，但资料库中有 \(backup.photoIssues.count) 张照片缺失或损坏，备份中也没有完好的文件。重新导入原图补回后，请再备份一次。"
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func chooseBackupToInspect() async {
        guard !isBusy else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.title = "选择完整备份"; panel.message = "选择之前创建的备份文件夹。只检查，不改动当前资料库。"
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
                maintenanceMessage = missing == 0 ? "备份检查通过，选择新目录即可恢复。" : "备份内容完整，但其中 \(missing) 张照片在备份时已缺失或损坏，其余内容可以恢复。"
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func chooseRestoreDestination() async {
        guard !isBusy, let inspection = backupInspection else { return }
        let panel = NSSavePanel(); panel.canCreateDirectories = true; panel.title = "恢复到新文件夹"
        panel.message = "恢复的资料库放在新文件夹，当前资料库不变。"
        panel.nameFieldStringValue = "NatureAtlas-Restored"; panel.directoryURL = snapshot?.root.deletingLastPathComponent()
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
                maintenanceMessage = "已恢复到新目录并完成校验，当前资料库不变。" + (missing == 0 ? "" : "其中 \(missing) 张照片仍需用原图补回。")
            } catch { handleMaintenanceError(error) }
            endMaintenance()
        }
    }
    func openRestoredLibrary() async {
        guard !isBusy, let restoredLibrary else { return }
        isMaintenancePresented = false
        await activate(restoredLibrary.root, mode: .existing)
    }
    func revealMaintenanceResult(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func cancelMaintenance() { maintenanceTask?.cancel() }
    private func beginMaintenance() { isMaintaining = true; maintenanceError = nil; maintenanceMessage = nil; maintenanceProgress = nil }
    private func endMaintenance() { isMaintaining = false; maintenanceProgress = nil; maintenanceTask = nil }
    private func handleMaintenanceError(_ error: Error) {
        if error is CancellationError { maintenanceMessage = "已取消，未留下不完整的备份或恢复副本。" }
        else { maintenanceError = describe(error) }
    }
    private func maintenanceReporter() -> @Sendable (LibraryOperationProgress) -> Void {
        { [weak self] progress in
            guard progress.total < 100 || progress.completed % 20 == 0 || progress.completed == progress.total else { return }
            Task { @MainActor [weak self] in if self?.isMaintaining == true { self?.maintenanceProgress = progress } }
        }
    }
}
