import NatureAtlasCore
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
        SettingsSheet(title: "备份与恢复", subtitle: "备份和恢复都在新目录中进行，不会覆盖或切换当前资料库", width: panelSize.width, height: panelSize.height) {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                MaintenanceProgressCard()
                LibraryBackupGroup { dismiss() }
                SettingsGroup(title: "完整检查", note: LibraryFullCheckRows.note) { LibraryFullCheckRows() }
                MaintenanceMessages()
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
            SettingsGroup(title: "正在进行") {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(progress.stage + " · \(progress.completed) / \(progress.total)").font(AtlasStyle.Scale.body).monospacedDigit()
                        Spacer()
                        if model.isMaintaining { Button("取消") { model.cancelMaintenance() }.buttonStyle(SettingsButtonStyle()) }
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

/// What the last backup, restore or check said, and why one failed.
struct MaintenanceMessages: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let error = model.maintenanceError { SettingsError(text: error) }
        if let message = model.maintenanceMessage {
            Text(message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).textSelection(.enabled)
        }
    }
}

/// 备份: creating a full backup and restoring one, each on its own row with its result under it. Restoring first looks
/// into the chosen backup, then writes it to a new folder, then offers to open it.
struct LibraryBackupGroup: View {
    @EnvironmentObject private var model: AppModel
    /// Called once the restored library is open (a window showing this closes).
    var opened: () -> Void = {}
    var body: some View {
        SettingsGroup(title: "备份", note: "备份与恢复都写入新目录，不会覆盖或切换当前资料库。") {
            SettingsRow(title: "创建完整备份", detail: "将数据库、资料库中的成片、导入记录和缩略图保存到新目录；成片文件夹与原片不在其中") {
                Button("创建备份…") { Task { await model.chooseBackupDestination() } }.buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
                    .accessibilityIdentifier("settings.library.backup")
            }
            if let backup = model.createdBackup {
                SettingsDivider()
                SettingsRow(title: "已创建备份",
                            detail: "\(backup.readyPhotos) 张已校验的成片 · \(backup.fileCount) 个文件 · " + ByteCountFormatter.string(fromByteCount: backup.totalBytes, countStyle: .file)) {
                    if backup.photoIssues.isEmpty { SettingsStatus(text: "完成") }
                    Button { model.revealMaintenanceResult(backup.root) } label: { SettingsIconLabel(title: "在 Finder 中显示", symbol: "folder") }
                        .buttonStyle(SettingsButtonStyle()).disabled(model.isMaintaining)
                }
                LibraryPhotoIssues(issues: backup.photoIssues)
            }
            SettingsDivider()
            SettingsRow(title: "从备份恢复", detail: "先检查备份内容（备份时间、成片数量），再恢复到新目录") {
                Button("选择备份…") { Task { await model.chooseBackupToInspect() } }.buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
                    .accessibilityIdentifier("settings.library.restore")
            }
            if let backup = model.backupInspection {
                SettingsDivider()
                SettingsRow(title: "备份于 " + OutingText.fullTime(backup.createdAt),
                            detail: "\(backup.readyPhotos) 张成片 · 资料库 \(backup.libraryID.uuidString.prefix(8))") {
                    Button("恢复到新目录…") { Task { await model.chooseRestoreDestination() } }.buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
                }
                LibraryPhotoIssues(issues: backup.photoIssues)
            }
            if let restored = model.restoredLibrary {
                SettingsDivider()
                SettingsRow(title: "已恢复", detail: "\(restored.readyPhotos) 张成片 · \(restored.verifiedFiles) 个文件已校验") {
                    SettingsStatus(text: "完成")
                    Button("打开恢复的资料库") {
                        Task {
                            await model.openRestoredLibrary()
                            if model.snapshot?.root.standardizedFileURL == restored.root.standardizedFileURL { opened() }
                        }
                    }
                    .buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
                }
            }
        }
    }
}

/// 完整检查: the database and every work's content against its fingerprint, with the result and any problems under it.
struct LibraryFullCheckRows: View {
    @EnvironmentObject private var model: AppModel
    static let note = "检查只读取，不修改或删除任何记录。成片文件夹中的照片也逐张核对；找不到的成片放回成片文件夹后，扫描时按内容自动对上。"
    var body: some View {
        SettingsRow(title: "完整检查", detail: model.verification.map(summary) ?? "在快速检查之外逐张核对成片内容 · 照片多时需数分钟",
                    detailColor: model.verification?.isHealthy == false ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft) {
            if model.verification?.isHealthy == true { SettingsStatus(text: "通过") }
            Button("开始检查") { model.runVerification() }.buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
                .accessibilityIdentifier("settings.library.fullCheck")
        }
        if let report = model.verification, report.databaseMessages != ["ok"] || !report.issues.isEmpty {
            SettingsDivider()
            SettingsDisclosure(title: "问题明细", detail: "\(report.issueCount) 项") {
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
                        Text("仅显示前 \(report.issues.count) 项。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    }
                }
            }
        }
    }
    /// "已核对 57 张 · 文件问题 0 项 · 记录关联问题 0 项"
    private func summary(_ report: LibraryVerification) -> String {
        "已核对 \(report.checkedPhotos) 张 · 待导入 \(report.pendingPhotos) 张 · 文件问题 \(report.issueCount) 项 · 记录关联问题 \(report.foreignKeyErrors) 项"
            + (report.unregisteredPhotoFiles > 0 ? " · 另有 \(report.unregisteredPhotoFiles) 个未登记文件（保留在完整备份中）" : "")
    }
}

/// The works a backup found missing or damaged, folded.
struct LibraryPhotoIssues: View {
    let issues: [LibraryFileIssue]
    var body: some View {
        if !issues.isEmpty {
            SettingsDivider()
            SettingsDisclosure(title: "缺失或损坏的成片", detail: "\(issues.count) 张") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(issues.prefix(200)) { issue in
                        Text(issue.relativePath + " · " + issue.reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
