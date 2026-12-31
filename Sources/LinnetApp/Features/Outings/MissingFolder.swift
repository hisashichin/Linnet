import LinnetCore
import SwiftUI

/// A folder of photos that is not where it was: its disk is not connected, or it was moved or deleted. The library still
/// knows its photos, so the pages say why they show no pictures, and nothing is decided about photos nobody can see.
struct MissingFolder: Equatable, Sendable {
    enum Kind: Sendable { case originals, chosen, works }
    let kinds: [Kind]
    let path: String
    /// The disk it is on, when that is not connected.
    let disk: String?

    /// Which of these are not there, those on one missing disk as one.
    static func among(_ folders: [(kind: Kind, url: URL)], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [MissingFolder] {
        var result: [MissingFolder] = []
        for folder in folders where !exists(folder.url.path) {
            let parts = folder.url.standardizedFileURL.pathComponents
            let disk = parts.count > 2 && parts[1] == "Volumes" && !exists("/Volumes/" + parts[2]) ? parts[2] : nil
            if let disk, let index = result.firstIndex(where: { $0.disk == disk }) {
                if !result[index].kinds.contains(folder.kind) { result[index] = MissingFolder(kinds: result[index].kinds + [folder.kind], path: result[index].path, disk: disk) }
            } else { result.append(MissingFolder(kinds: [folder.kind], path: folder.url.path, disk: disk)) }
        }
        return result
    }

    var holdsOriginals: Bool { kinds.contains { $0 != .works } }
    var title: String {
        switch (disk != nil, holdsOriginals, kinds.contains(.works)) {
        case (true, true, true): L("原片文件夹和成片文件夹未连接")
        case (true, false, _): L("成片文件夹未连接")
        case (true, _, _): L("原片文件夹未连接")
        case (false, true, _): L("找不到原片文件夹")
        case (false, false, _): L("找不到成片文件夹")
        }
    }
    /// The same, where only the originals matter: at the desk.
    var ofOriginals: MissingFolder { MissingFolder(kinds: kinds.filter { $0 != .works }, path: path, disk: disk) }
    var advice: String { wordings[0] }
    /// The advice, then with less and less of the path: the folder's own name, which tells the most, is in all of them. Cut in the middle
    /// as a whole, the sentence lost that name, with the closing quote, where more of it follows the path (in Japanese).
    var wordings: [String] {
        if let disk { return [L("请连接磁盘“\(disk)”。")] }
        return Self.shortened((path as NSString).abbreviatingWithTildeInPath).map { L("“\($0)”可能已移动或删除。") }
    }
    static func shortened(_ path: String) -> [String] {
        let parts = path.components(separatedBy: "/")
        return [path] + [(3, 2), (2, 2), (1, 2), (1, 1)].filter { $0.0 + $0.1 < parts.count }.map { (parts.prefix($0.0) + ["…"] + parts.suffix($0.1)).joined(separator: "/") }
    }
}

/// Above an outing's photos: which folder is not there, and what brings the pictures back.
struct MissingFolderNote: View {
    let folder: MissingFolder
    @Environment(\.atlasOpenSettings) private var openSettings
    var body: some View {
        HStack(spacing: 8) {
            AtlasIcon(symbol: "externaldrive", size: 15).foregroundStyle(AtlasStyle.Palette.amberText)
            Text(folder.title).font(AtlasStyle.Scale.body.weight(.semibold)).fixedSize()
            let wordings = folder.wordings
            ViewThatFits(in: .horizontal) {
                ForEach(wordings.indices, id: \.self) { index in
                    // The shortest too long for one line takes two.
                    Text(wordings[index]).lineLimit(index + 1 < wordings.count ? 1 : 2).help(index > 0 ? folder.path : "")
                }
            }
            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).textSelection(.enabled)
            Spacer(minLength: 8)
            // One chosen for this outing alone is changed right here, below.
            if folder.kinds != [.chosen] {
                Button(L("打开设置")) { openSettings(.people) }
                    .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).fixedSize()
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 44).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.missingFolder")
    }
}
