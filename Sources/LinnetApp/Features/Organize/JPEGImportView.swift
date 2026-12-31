import AppKit
import LinnetCore
import SwiftUI

/// One file of a finished works import, as a square of the works wall: the work it became (or the work already holding
/// it), what became of it in the corner when it was not simply saved, its file name and any reason on hover.
struct JPEGLogCell: View {
    let item: PhotoImportItem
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
            .overlay(alignment: .bottomLeading) {
                if item.status != "ready" {
                    AtlasPhotoTag(on: AtlasStyle.Radius.photo) { Text(ImportStatus.title(item.status)).foregroundStyle(item.status == "duplicate" ? .white : item.status == "failed" ? AtlasStyle.Palette.red : AtlasStyle.Palette.amber) }
                }
            }
            .help([item.originalFilename, item.message].compactMap { $0 }.joined(separator: L("：")))
            .accessibilityElement(children: .ignore).accessibilityLabel(item.originalFilename + L("，") + ImportStatus.title(item.status))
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
        case "ready": L("已保存")
        case "duplicate": L("已存在")
        case "failed": L("失败")
        case "cancelled": L("已取消")
        case "needs_review": L("需要检查")
        case "completed": L("完成")
        case "recovered": L("恢复完成")
        case "interrupted": L("中断")
        default: L("处理中")
        }
    }
    private static let states: Set<String> = ["failed", "needs_review", "planned", "copying", "staged", "published", "running", "conflict", "kept"]
    /// "CSV · failed · " as the library keeps it, in words, without the part that is empty.
    static func told(_ detail: String) -> String {
        detail.components(separatedBy: " · ").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0 == "conflict" ? L("与清单不一致") : $0 == "kept" ? L("保留原记录") : states.contains($0) ? title($0) : $0.hasPrefix("SQLite") ? AddChecklistRecord.reason($0) : $0 }.joined(separator: " · ")
    }
}
