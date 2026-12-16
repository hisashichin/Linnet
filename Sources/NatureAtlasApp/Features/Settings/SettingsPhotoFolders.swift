import AppKit
import NatureAtlasCore
import SwiftUI

/// 成员与设备's 照片文件夹: each member's originals folder (原片总目录) and works folder (成片文件夹) on this Mac, the
/// member's name above the two rows, a line between members.
struct SettingsPhotoFoldersGroup: View {
    @EnvironmentObject private var model: AppModel
    /// Redraws the rows after a folder is changed (the paths live in UserDefaults, outside any published state).
    @State private var edits = 0

    var body: some View {
        SettingsGroup(title: "照片文件夹", note: "原片按拍摄时间和 GPS 归入出行，成片文件夹里的新照片进入“待鉴定成片”。位置只保存在这台 Mac 上。", identifier: "settings.photoFolders") {
            // One block per member: the name close above its two rows, the rows evenly apart, the room between members.
            ForEach(Array(model.perspectivePeople.enumerated()), id: \.element.id) { index, person in
                if index > 0 { SettingsDivider() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(person.displayName).font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.soft)
                        .padding(.horizontal, SettingsMetrics.rowInset).padding(.bottom, 4)
                    folderRow("原片总目录", path: originalsPath(person.id), identifier: "settings.originals." + person.id.uuidString) {
                        Task { await model.chooseOriginalsFolder(for: person.id); edits += 1 }
                    }
                    folderRow("成片文件夹", path: worksPath(person.id), identifier: "settings.works." + person.id.uuidString) {
                        Task { await model.chooseWorksFolder(for: person.id); edits += 1 }
                    }
                }
                .padding(.top, 12).padding(.bottom, 8)
            }
        }
    }

    /// A folder: what it is, where it is (or 未设置 in amber), and 设置 / 更改.
    private func folderRow(_ title: String, path: String?, identifier: String, choose: @escaping () -> Void) -> some View {
        HStack(spacing: AtlasStyle.Spacing.medium) {
            Text(title).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).frame(width: 72, alignment: .leading)
            Text(path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "未设置")
                .font(AtlasStyle.Scale.supporting).monospacedDigit()
                .foregroundStyle(path == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.ink)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                .help(path ?? "")
            Button(path == nil ? "设置" : "更改", action: choose).buttonStyle(SettingsButtonStyle(compact: true))
                .accessibilityLabel((path == nil ? "设置" : "更改") + title).accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 2)
    }

    private func originalsPath(_ person: UUID) -> String? {
        _ = edits
        return UserDefaults.standard.string(forKey: OutingsModel.originalsKey(library: model.snapshot?.manifest.libraryID, person: person))
    }
    private func worksPath(_ person: UUID) -> String? { _ = edits; return model.worksFolder(person)?.path }


}
