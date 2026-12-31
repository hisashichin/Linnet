import AppKit
import LinnetCore
import SwiftUI

/// The eBird key, as a row of 设置's eBird card. The person enters their own key; it is checked once with eBird and then
/// kept only in the keychain.
struct EBirdKeySettings: View {
    /// The region lists kept on this Mac, said after the key's state.
    var regions: String? = nil
    /// In the setup assistant the row is named for the key itself, the line above it having said what it gives.
    var title = L("API 密钥（可选）")
    @State private var entry = ""
    @State private var hasKey = false
    @State private var working = false
    @State private var message: String?
    @State private var failed = false
    @State private var confirmsRemoval = false
    private static let store = EBirdRegionStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasKey {
                // Titled by what it gives, as 保护等级's token row is; the key's state and the lists it fetched below.
                SettingsRow(title: title, detail: regions ?? L("保存在本机钥匙串中")) {
                    SettingsStatus(text: L("已保存"))
                    Button(L("移除…", as: "key")) { confirmsRemoval = true }
                        .buttonStyle(SettingsButtonStyle(destructive: true)).accessibilityIdentifier("ebird.key.remove")
                }
            } else {
                SettingsKeyEntry(title: title, placeholder: L("粘贴 eBird API 密钥"), entry: $entry, working: working,
                                 actionTitle: L("检查并保存"), fieldIdentifier: "ebird.key.field", actionIdentifier: "ebird.key.save", save: save) {
                    Button { if let url = URL(string: "https://ebird.org/api/keygen") { NSWorkspace.shared.open(url) } } label: { SettingsLinkLabel(L("申请密钥")) }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            if working || message != nil {
                HStack(spacing: 8) {
                    if working { ProgressView().controlSize(.small); Text(L("正在向 eBird 核对…")) } else if let message { Text(message) }
                }
                .font(AtlasStyle.Scale.supporting).foregroundStyle(failed ? AtlasStyle.Palette.red : AtlasStyle.Palette.soft)
                .padding(.horizontal, SettingsMetrics.rowInset).padding(.bottom, 12)
                .accessibilityIdentifier("ebird.key.message")
            }
        }
        .task { hasKey = EBirdKeychain.hasKey }
        .alert(L("移除 eBird API 密钥？"), isPresented: $confirmsRemoval) {
            Button(L("移除", as: "key"), role: .destructive) { remove() }
            Button(L("取消"), role: .cancel) {}
        } message: { Text(L("移除后不再更新地区名录；已取得的名录仍可使用。")) }
    }

    /// Takes the key out of the keychain, and says so only when it is gone: the keychain can refuse (an item saved by an
    /// earlier build of the app), and the row had said 移除 while the key stayed and came back on the next visit.
    private func remove() {
        let removed = EBirdKeychain.remove() && !EBirdKeychain.hasKey
        hasKey = !removed; failed = !removed
        message = removed ? L("已从钥匙串移除。已取得的地区名录仍可使用。")
            : L("钥匙串拒绝移除此密钥。可在“钥匙串访问”中搜索“eBird API”后手动删除。")
    }

    private func save() {
        let key = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !working else { return }
        working = true; message = nil; failed = false
        Task {
            defer { working = false }
            do {
                try await Self.store.verify(key: key)
                guard EBirdKeychain.save(key) else { failed = true; message = L("密钥有效，但无法写入钥匙串。"); return }
                entry = ""; hasKey = true; message = L("密钥有效，已保存。")
            } catch { failed = true; message = (error as? EBirdRegionError)?.errorDescription ?? L("无法连接 eBird：") + error.localizedDescription }
        }
    }
}

/// The Red List in use and how much of the atlas it has assessed. A later one is mentioned in blue, as eBird's newer table is, with the button
/// that fetches it; else 检查更新 asks now.
struct RedListRow: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var sync = IUCNSync.shared
    @ObservedObject private var updates = RedListUpdates.shared
    var body: some View {
        SettingsRow(title: [L("IUCN 红色名录"), sync.birds.version].filter { !$0.isEmpty }.joined(separator: " "), detail: line, detailColor: updates.problem == nil ? AtlasStyle.Palette.soft : AtlasStyle.Palette.red) {
            if updates.step != nil { ProgressView().controlSize(.small).accessibilityIdentifier("iucn.redList.progress") }
            if updates.isUpdating {
                Button(L("停止")) { updates.stop() }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("iucn.redList.stop")
            } else if let day = updates.newer {
                Text(L("新版已发布 · \(OutingText.full(day))")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.blue).lineLimit(1).fixedSize().accessibilityIdentifier("iucn.redList.newer")
                Button(L("下载更新")) { updates.update() }.buttonStyle(SettingsButtonStyle()).disabled(sync.offline).accessibilityIdentifier("iucn.redList.update")
            } else {
                Button(L("检查更新")) { updates.check(client: app.taxonomyHTTPClient) }.buttonStyle(SettingsButtonStyle()).disabled(updates.step != nil || sync.offline).accessibilityIdentifier("iucn.redList.check")
            }
        }
    }
    /// What goes on or went wrong, else "全部成员的图鉴共 163 种，154 种有 IUCN 评估": every member's list, not the one 图鉴 shows.
    private var line: String {
        switch updates.step {
        case .checking: return L("正在检查…")
        case .downloading(let done, let total): return total.map { L("正在下载 \(AppUpdate.megabytes(done)) / \(AppUpdate.megabytes($0)) MB") } ?? L("正在下载…")
        case .reading: return L("正在整理…")
        case nil: break
        }
        if let problem = updates.problem { return problem }
        if sync.birds.count == 0 { return L("无法读取随 App 提供的资料") }
        let day = updates.foundCurrent.map { " · " + L("\(OutingText.full($0))检查，已是最新", as: "inline") } ?? ""
        return (sync.species.isEmpty ? L("图鉴中尚无物种", as: "detail") : L("全部成员的图鉴共 \(sync.species.count) 种，\(sync.assessed) 种有 IUCN 评估")) + day
    }
}

/// A key not yet given: its name, a field on the raised fill (no system focus ring), and the step to save it.
struct SettingsKeyEntry<Extra: View>: View {
    let title: String
    let placeholder: String
    @Binding var entry: String
    let working: Bool
    let actionTitle: String
    var fieldIdentifier = ""
    var actionIdentifier = ""
    let save: () -> Void
    @ViewBuilder var extra: Extra
    var body: some View {
        HStack(spacing: AtlasStyle.Spacing.small) {
            Text(title).font(AtlasStyle.Scale.body)
            SecureField(placeholder, text: $entry).textFieldStyle(.plain).font(AtlasStyle.Scale.body)
                .padding(.horizontal, 10).frame(height: 28)
                .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
                .disabled(working).onSubmit(save).accessibilityIdentifier(fieldIdentifier)
            Button(actionTitle, action: save).buttonStyle(SettingsButtonStyle(prominent: true))
                .disabled(working || entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier(actionIdentifier)
            extra
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 9)
        .frame(minHeight: SettingsMetrics.rowMinHeight)
    }
}
