import LinnetCore
import SwiftUI

/// 备份与恢复 as a window, from the File menu: the same backup card and full check as 设置 › 资料库, so the two never
/// drift apart. Nothing here overwrites or switches the library in use.
struct LibraryMaintenanceView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasSettingsPanelSize) private var settingsPanelSize
    private var panelSize: CGSize {
        guard let settingsPanelSize else { return CGSize(width: 760, height: 660) }
        return CGSize(width: min(760, settingsPanelSize.width - 32), height: min(660, settingsPanelSize.height - 32))
    }

    var body: some View {
        SettingsSheet(title: L("备份与恢复"), width: panelSize.width, height: panelSize.height) {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                MaintenanceProgressCard()
                LibraryBackupGroup { dismiss() }
                MaintenanceMessages(check: false)
                SettingsGroup(title: L("完整检查"), note: LibraryFullCheckRows.note) { LibraryFullCheckRows() }
                MaintenanceMessages(check: true)
            }
        } footer: {
            SettingsDoneFooter(disabled: model.isMaintaining) { dismiss() }
        }
        .interactiveDismissDisabled(model.isMaintaining)
    }
}

/// A backup, restore or full check under way: what it is doing, how far, the file, and the way to stop it.
struct MaintenanceProgressCard: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let progress = model.maintenanceProgress {
            SettingsGroup(title: L("正在进行")) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(progress.stage + " · \(progress.completed.grouped) / \(progress.total.grouped)").font(AtlasStyle.Scale.body).monospacedDigit()
                        Spacer()
                        if model.isMaintaining { Button(L("取消")) { model.cancelMaintenance() }.buttonStyle(SettingsButtonStyle()) }
                    }
                    Text(progress.filename).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle)
                    GeometryReader { proxy in
                        Capsule().fill(AtlasStyle.Palette.ink.opacity(0.1))
                            .overlay(alignment: .leading) {
                                Capsule().fill(AtlasStyle.Palette.blue).frame(width: proxy.size.width * CGFloat(progress.completed) / CGFloat(max(1, progress.total)))
                            }
                    }
                    .frame(height: 6)
                }
                .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 14)
            }
        }
    }
}

/// What the last backup, restore or check said, and why one failed, right under the card it was started from: at the
/// foot of the page a refused backup was out of sight.
struct MaintenanceMessages: View {
    @EnvironmentObject private var model: AppModel
    let check: Bool
    var body: some View {
        // As near the card it is about as a group's own note.
        Group {
            if model.maintenanceIsCheck == check, let error = model.maintenanceError { SettingsError(text: error) }
            if model.maintenanceIsCheck == check, let message = model.maintenanceMessage {
                Text(message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).textSelection(.enabled).padding(.horizontal, 2)
            }
        }
        .padding(.top, 8 - SettingsMetrics.groupGap)
    }
}

/// 备份: creating a full backup and restoring one, each on its own row with its result under it. Restoring first looks
/// into the chosen backup, then writes it to a new folder, then offers to open it.
struct LibraryBackupGroup: View {
    @EnvironmentObject private var model: AppModel
    /// Called once the restored library is open (a window showing this closes).
    var opened: () -> Void = {}
    /// What a backup holds. Works kept in the works folder are not in it: "0 张成片" read as if they were lost.
    private static func contents(_ backup: BackupInspection) -> String {
        (backup.readyPhotos > 0 ? L("\(backup.readyPhotos) 张成片 · ") : "") + L("\(backup.fileCount) 个文件 · ") + ByteCountFormatter.string(fromByteCount: backup.totalBytes, countStyle: .file)
    }

    var body: some View {
        SettingsGroup(title: L("备份")) {
            SettingsRow(title: L("创建完整备份"), detail: L("不含原片和成片文件夹，需另行备份")) {
                Button(L("创建备份…")) { Task { await model.chooseBackupDestination() } }.buttonStyle(SettingsButtonStyle()).disabled(model.snapshot == nil || model.isBusy)
                    .accessibilityIdentifier("settings.library.backup")
            }
            if let backup = model.createdBackup {
                SettingsDivider()
                SettingsRow(title: L("已创建备份"),
                            detail: Self.contents(backup)) {
                    if backup.photoIssues.isEmpty { SettingsStatus(text: L("完成")) }
                    Button { model.revealMaintenanceResult(backup.root) } label: { SettingsIconLabel(title: L("在 Finder 中显示"), symbol: "folder") }
                        .buttonStyle(SettingsButtonStyle()).disabled(model.isMaintaining)
                }
                LibraryPhotoIssues(issues: backup.photoIssues)
            }
            SettingsDivider()
            SettingsRow(title: L("从备份恢复"), detail: L("恢复到新文件夹，当前资料库不变")) {
                Button(L("选择备份…")) { Task { await model.chooseBackupToInspect() } }.buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
                    .accessibilityIdentifier("settings.library.restore")
            }
            if let backup = model.backupInspection {
                SettingsDivider()
                SettingsRow(title: L("备份于 ") + OutingText.fullTime(backup.createdAt),
                            detail: Self.contents(backup)) {
                    Button(L("恢复到新文件夹…")) { Task { await model.chooseRestoreDestination() } }.buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
                }
                LibraryPhotoIssues(issues: backup.photoIssues)
            }
            if let restored = model.restoredLibrary {
                SettingsDivider()
                SettingsRow(title: L("已恢复"), detail: (restored.readyPhotos > 0 ? L("\(restored.readyPhotos) 张成片 · ") : "") + L("\(restored.verifiedFiles) 个文件已校验")) {
                    SettingsStatus(text: L("完成"))
                    Button(L("打开恢复的资料库")) {
                        Task {
                            await model.openRestoredLibrary()
                            if model.snapshot?.root.standardizedFileURL == restored.root.standardizedFileURL { opened() }
                        }
                    }
                    // A checklist being compared belongs to the library it is compared with.
                    .buttonStyle(SettingsButtonStyle()).disabled(model.isBusy || model.isPlanningCSV)
                }
            }
        }
    }
}

/// 完整检查: the database and every work's content against its fingerprint, with the result and any problems under it.
struct LibraryFullCheckRows: View {
    @EnvironmentObject private var model: AppModel
    static var note: String { L("检查不会修改或删除任何内容。") }
    var body: some View {
        SettingsRow(title: L("完整检查"), detail: model.verification.map(summary) ?? L("另逐张核对成片文件 · 照片较多时需数分钟"),
                    detailColor: model.verification?.isHealthy == false ? AtlasStyle.Palette.red : AtlasStyle.Palette.soft) {
            if model.verification?.isHealthy == true { SettingsStatus(text: L("通过")) }
            Button(L("开始检查")) { model.runVerification() }.buttonStyle(SettingsButtonStyle()).disabled(model.snapshot == nil || model.isBusy)
                .accessibilityIdentifier("settings.library.fullCheck")
        }
        if let report = model.verification, report.databaseMessages != ["ok"] || !report.issues.isEmpty {
            SettingsDivider()
            SettingsDisclosure(title: L("问题明细"), detail: L("\(report.issueCount) 项")) {
                VStack(alignment: .leading, spacing: 8) {
                    if report.databaseMessages != ["ok"] {
                        Text(report.databaseMessages.joined(separator: "\n")).font(AtlasStyle.Scale.supporting.monospaced()).textSelection(.enabled)
                    }
                    ForEach(report.issues) { issue in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.relativePath).font(AtlasStyle.Scale.supporting.monospaced())
                            Text(issue.reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                        }
                        .textSelection(.enabled)
                    }
                    if report.issueCount > report.issues.count {
                        Text(L("仅显示前 \(report.issues.count) 项。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    }
                }
            }
        }
    }
    /// "已核对 57 张 · 文件问题 0 项 · 记录关联问题 0 项"
    private func summary(_ report: LibraryVerification) -> String {
        L("已核对 \(report.checkedPhotos) 张 · 待导入 \(report.pendingPhotos) 张 · 文件问题 \(report.issueCount) 项 · 记录关联问题 \(report.foreignKeyErrors) 项")
            + (report.unregisteredPhotoFiles > 0 ? L(" · 另有 \(report.unregisteredPhotoFiles) 个未登记文件（保留在完整备份中）") : "")
    }
}

/// The works a backup found missing or damaged, folded.
struct LibraryPhotoIssues: View {
    let issues: [LibraryFileIssue]
    var body: some View {
        if !issues.isEmpty {
            SettingsDivider()
            SettingsDisclosure(title: L("缺失或损坏的成片"), detail: L("\(issues.count) 张")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(issues.prefix(200)) { issue in
                        Text(issue.relativePath + " · " + issue.reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled)
                    }
                    if issues.count > 200 { Text(L("仅显示前 \(200) 项。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                }
            }
        }
    }
}
