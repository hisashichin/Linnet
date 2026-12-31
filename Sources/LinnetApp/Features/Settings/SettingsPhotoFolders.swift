import AppKit
import LinnetCore
import SwiftUI

/// 成员与相机's 照片文件夹: each member's originals folder (原片文件夹) and works folder (成片文件夹) on this Mac, the
/// member's name above the two rows, a line between members.
struct SettingsPhotoFoldersGroup: View {
    @EnvironmentObject private var model: AppModel
    /// Redraws the rows after a folder is changed (the paths live in UserDefaults, outside any published state).
    @State private var edits = 0

    var body: some View {
        SettingsGroup(title: L("照片文件夹"), note: L("原片和成片按拍摄时间和 GPS 归入出行。文件夹位置只保存在本机。"), identifier: "settings.photoFolders") {
            // One block per member: the name close above its two rows, the rows evenly apart, the room between members.
            ForEach(Array(model.perspectivePeople.enumerated()), id: \.element.id) { index, person in
                if index > 0 { SettingsDivider() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(person.displayName).font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.soft)
                        .padding(.horizontal, SettingsMetrics.rowInset).padding(.bottom, 4)
                    PhotoFolderRow(title: L("原片文件夹", as: "title"), path: originalsPath(person.id), identifier: "settings.originals." + person.id.uuidString) {
                        Task { await model.chooseOriginalsFolder(for: person.id); edits += 1 }
                    }
                    PhotoFolderRow(title: L("成片文件夹", as: "title"), path: worksPath(person.id), identifier: "settings.works." + person.id.uuidString) {
                        Task { await model.chooseWorksFolder(for: person.id); edits += 1 }
                    }
                }
                .padding(.top, 12).padding(.bottom, 8)
            }
        }
    }

    private func originalsPath(_ person: UUID) -> String? {
        _ = edits
        return UserDefaults.standard.string(forKey: OutingsModel.originalsKey(library: model.snapshot?.manifest.libraryID, person: person))
    }
    private func worksPath(_ person: UUID) -> String? { _ = edits; return model.worksFolder(person)?.path }
}

/// A folder: what it is, where it is (or 未设置 in amber), 未连接 or 找不到 when it is not there now, and 设置… / 更改….
private struct PhotoFolderRow: View {
    let title: String
    let path: String?
    let identifier: String
    let choose: () -> Void
    /// Counts disks connected and taken away; and the times the app came to the front, where a folder may have been moved in Finder meanwhile.
    @ObservedObject private var contents = PhotoContents.shared
    @State private var returns = 0
    /// What was found at a path: said only of that one, not of the folder chosen since.
    private struct Found { let path: String, missing: MissingFolder? }
    @State private var found: Found?
    private struct Look: Equatable { let path: String?, disks: Int, returns: Int }

    private static var titleWidth: CGFloat { switch InterfaceLanguage.current { case .chinese: 72; case .japanese: 104; case .english: 128 } }
    var body: some View {
        HStack(spacing: AtlasStyle.Spacing.medium) {
            Text(title).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).frame(width: Self.titleWidth, alignment: .leading)
            Text(path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? L("未设置"))
                .font(AtlasStyle.Scale.supporting).monospacedDigit()
                .foregroundStyle(path == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.ink)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                .help(path ?? "")
            if let found, found.path == path, let missing = found.missing {
                Text(missing.word).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).fixedSize()
            }
            Button(path == nil ? L("设置…", as: "button") : L("更改…"), action: choose).buttonStyle(SettingsButtonStyle(compact: true))
                .accessibilityLabel(path == nil ? L("设置\(title)") : L("更改\(title)")).accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 2)
        .task(id: Look(path: path, disks: contents.disks, returns: returns)) {
            guard let path else { return }
            // Each row on its own and away from the main thread: a network disk may take its time to answer, and holds up neither the window nor the other rows.
            let missing = await Task.detached(priority: .userInitiated) { MissingFolder.among([(kind: .originals, url: URL(fileURLWithPath: path, isDirectory: true))]).first }.value
            if !Task.isCancelled { found = Found(path: path, missing: missing) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in returns += 1 }
    }
}
extension MissingFolder {
    /// In a word, where the row says which folder it is.
    var word: String { disk != nil ? L("未连接") : L("找不到") }
}
