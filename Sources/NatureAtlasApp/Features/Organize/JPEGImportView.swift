import AppKit
import NatureAtlasCore
import SwiftUI

/// JPEG works on 整理's right side: the way to start, the check of the chosen photos, or one import looked back at. The
/// check and the look back are written as an outing is: a title row with the action, a row of cards, notes, then the
/// photos (or each file's outcome). A chosen photo's own details and choices are in the inspector, as on the works wall.
/// An earlier works import, looked back at: what it brought and each file. Works are no longer imported (the works
/// folder is read where it is); the imports made before stay on 整理's timeline.
struct JPEGImportView: View {
    @EnvironmentObject private var model: AppModel
    @State private var logFilter = JPEGLogFilter.all

    var body: some View {
        Group {
            if case .jpegBatch(let id) = model.shownOrganizeSection, let batch = model.importBatches.first(where: { $0.id == id }) {
                detail(batch).task(id: id) { logFilter = .all; await model.reloadImportLog() }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.jpegImport")
    }

    private func detail(_ batch: PhotoImportBatch) -> some View {
        ImportPage(step: nil) {
            // One next step on the right, while works are still to identify; the photos themselves are below.
            ImportTitleRow(title: ImportStatus.day(batch.createdAt) + "导入的成片", subtitle: ImportStatus.date(batch.createdAt) + " · " + ImportStatus.title(batch.status)) { EmptyView() }
            ImportCardRow {
                ImportCard(label: "新增", value: batch.readyCount.formatted(.number.grouping(.never)), detail: "张成片", valueColor: batch.readyCount > 0 ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink) { _ in EmptyView() }
                ImportCard(label: "已存在", value: batch.duplicateCount.formatted(.number.grouping(.never)), detail: "张，未再导入") { _ in EmptyView() }
                ImportCard(label: "失败", value: batch.failedCount.formatted(.number.grouping(.never)), detail: "张未能保存", valueColor: batch.failedCount > 0 ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.ink) { _ in EmptyView() }
                if batch.cancelledCount > 0 { ImportCard(label: "已取消", value: batch.cancelledCount.formatted(.number.grouping(.never)), detail: "张") { _ in EmptyView() } }
            }
            .accessibilityIdentifier("import.photos.summary")
            if model.photoRecoveryCount > 0 {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: "有 \(model.photoRecoveryCount) 次导入未完成。") {
                    Button("恢复检查") { Task { await model.recoverPhotos() } }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.amber)).disabled(model.isBusy)
                }
            }
            if batch.readyCount == 0 && batch.duplicateCount > 0 && batch.failedCount == 0 {
                ImportNote(icon: "checkmark.circle", text: "所选照片均已在资料库中，未新增成片。") { EmptyView() }
            }
            if let error = model.photoError { ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: error) { EmptyView() } }
            let options: [(value: JPEGLogFilter, title: String, count: Int)] = [(.ready, "新增", model.importLogItems.filter { $0.status == "ready" }.count),
                (.duplicate, "已存在", model.importLogItems.filter { $0.status == "duplicate" }.count), (.failed, "失败", model.importLogItems.filter { JPEGLogFilter.failed.matches($0.status) }.count)]
            let active = ImportFilterBar.active(logFilter, all: .all, options: options, total: model.importLogItems.count)
            ImportFilterBar(all: JPEGLogFilter.all, total: model.importLogItems.count, options: options, selection: $logFilter) { "import.photos.log.\($0)" }
            let shown = model.importLogItems.filter { active.matches($0.status) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 4)], spacing: 4) {
                ForEach(shown) { item in JPEGLogCell(item: item) }
            }
            if shown.isEmpty {
                Text("无符合条件的照片。").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.vertical, 24)
            }
        }
        .accessibilityIdentifier("import.photos.files")
    }
}

/// One file of a finished works import, as a square of the works wall: the work it became (or the work already holding
/// it), what became of it in the corner when it was not simply saved, its file name and any reason on hover.
private struct JPEGLogCell: View {
    let item: PhotoImportItem
    @State private var hovered = false
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let id = item.photoID {
                    GeometryReader { proxy in
                        StoredPhotoImage(photoID: id, fill: true, targetPixelSize: Int(ceil(proxy.size.width * (NSScreen.main?.backingScaleFactor ?? 2))))
                            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    }
                } else {
                    VStack(spacing: 6) {
                        AtlasIcon(symbol: "photo", size: 18).foregroundStyle(AtlasStyle.Palette.faint)
                        Text(item.originalFilename).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2).multilineTextAlignment(.center)
                    }.padding(8)
                }
            }
            .background(AtlasStyle.Palette.card)
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
            .brightness(hovered ? 0.05 : 0)
            .overlay(alignment: .topTrailing) {
                if item.status != "ready" {
                    Text(ImportStatus.title(item.status)).font(AtlasStyle.Scale.label.weight(.medium))
                        .foregroundStyle(item.status == "duplicate" ? .white : AtlasStyle.Palette.amber)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: .capsule).padding(6)
                }
            }
            .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(.white.opacity(hovered ? 0.5 : 0), lineWidth: 1.5) }
            .onHover { hovered = $0 }
            .help([item.originalFilename, item.message].compactMap { $0 }.joined(separator: "："))
            .accessibilityElement(children: .ignore).accessibilityLabel(item.originalFilename + "，" + ImportStatus.title(item.status))
    }
}

/// Which files of a finished works import are shown; saved in blue, failed in red, a skipped one in plain words.
enum JPEGLogFilter: Hashable {
    case all, ready, duplicate, failed
    func matches(_ status: String) -> Bool {
        switch self {
        case .all: true
        case .ready: status == "ready"
        case .duplicate: status == "duplicate"
        case .failed: !["ready", "duplicate"].contains(status)
        }
    }
    static func tone(_ status: String) -> AtlasStatusTone? {
        switch status { case "ready": .done; case "duplicate": nil; case "failed": .error; default: .attention }
    }
}

enum ImportStatus {
    static func date(_ timestamp: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp)
        guard let date else { return String(timestamp.prefix(16)).replacingOccurrences(of: "T", with: " ") }
        return OutingText.fullTime(date)
    }

    static func title(_ status: String) -> String {
        switch status {
        case "ready": "已保存"
        case "duplicate": "已存在，跳过"
        case "failed": "失败"
        case "cancelled": "已取消"
        case "needs_review": "需要检查"
        case "completed": "完成"
        case "recovered": "恢复完成"
        case "interrupted": "中断"
        default: "处理中"
        }
    }
}
