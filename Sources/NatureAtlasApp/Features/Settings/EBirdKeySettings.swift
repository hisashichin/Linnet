import AppKit
import NatureAtlasCore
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
                    Button(L("移除")) { confirmsRemoval = true }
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
            Button(L("移除"), role: .destructive) { remove() }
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

/// IUCN statuses in 设置's 物种资料: how many of the atlas' species AviList's table gives, then the token that fills in
/// the rest. The token is kept only in the keychain; saving it starts the batch that asks for those species, and the row
/// says how many are kept and when, with 检查更新 to ask for them all again.
struct IUCNKeySettings: View {
    @State private var entry = ""
    @State private var hasKey = false
    @State private var message: String?
    @State private var kept: (count: Int, latest: Date?) = (0, nil)
    @State private var confirmsRemoval = false
    @ObservedObject private var sync = IUCNSync.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: sync.aviList.version.isEmpty ? "AviList" : sync.aviList.version, detail: aviListLine) { SettingsStatus(text: L("随 App 提供")) }
            SettingsDivider()
            // The token and what it has filled in are one row: saved, how many of the rest are kept, update and remove.
            if hasKey {
                SettingsRow(title: L("IUCN API 密钥（可选）"), detail: progress, detailColor: sync.problem == nil ? AtlasStyle.Palette.soft : AtlasStyle.Palette.red) {
                    if sync.running { ProgressView().controlSize(.small) }
                    Button(L("检查更新")) { message = nil; sync.start(force: true) }
                        .buttonStyle(SettingsButtonStyle()).disabled(sync.running || sync.uncovered.isEmpty || sync.offline).accessibilityIdentifier("iucn.refresh")
                    Button(L("移除")) { confirmsRemoval = true }
                        .buttonStyle(SettingsButtonStyle(destructive: true)).accessibilityIdentifier("iucn.key.remove")
                }
            } else {
                SettingsKeyEntry(title: L("IUCN API 密钥（可选）"), placeholder: L("粘贴 IUCN API 密钥"), entry: $entry, working: false,
                                 actionTitle: L("保存"), fieldIdentifier: "iucn.key.field", actionIdentifier: "iucn.key.save", save: save) {
                    // As eBird's row offers its key: the Red List's API site, where a free account gives a token.
                    Button { if let url = URL(string: "https://api.iucnredlist.org/") { NSWorkspace.shared.open(url) } } label: { SettingsLinkLabel(L("申请密钥")) }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            if let message {
                Text(message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    .padding(.horizontal, SettingsMetrics.rowInset).padding(.bottom, 12)
            }
        }
        .task(id: "\(sync.revision)-\(sync.running)") {
            hasKey = IUCNKeychain.hasKey
            let summary = await sync.store.summary(sync.uncovered); kept = (summary.kept, summary.latest)
        }
        .alert(L("移除 IUCN API 密钥？"), isPresented: $confirmsRemoval) {
            Button(L("移除"), role: .destructive) { remove() }
            Button(L("取消"), role: .cancel) {}
        } message: { Text(L("移除后不再补全 AviList 未涵盖的物种；已取得的保护等级保留。")) }
    }

    /// As eBird's: said removed only once the keychain no longer has it.
    private func remove() {
        let removed = IUCNKeychain.remove() && !IUCNKeychain.hasKey
        if removed { sync.stop() }
        hasKey = !removed
        message = removed ? L("已从钥匙串移除。") : L("钥匙串拒绝移除此密钥。可在“钥匙串访问”中搜索“IUCN Red List API”后手动删除。")
    }
    /// "全部成员的图鉴共 163 种，142 种有 IUCN 评估": every member's list, not the one 图鉴 shows.
    private var aviListLine: String {
        if sync.aviList.count == 0 { return L("无法读取随 App 提供的资料") }
        if sync.names.isEmpty { return L("图鉴中尚无物种") }
        return L("全部成员的图鉴共 \(sync.names.count) 种，\(sync.names.count - sync.uncovered.count) 种有 IUCN 评估")
    }
    /// "已保存 · 正在取得 12 / 21" while a batch runs; else "已保存 · 已补全 21 / 21 种 · 12月6日", and why the last
    /// batch stopped short.
    private var progress: String {
        if sync.running, sync.total > 0 { return L("已保存 · 正在取得 \(sync.done) / \(sync.total)") }
        let date = kept.latest.map { " · " + OutingText.full($0) } ?? ""
        let rest = sync.uncovered.count
        let line = sync.names.isEmpty ? L("已保存 · 图鉴中尚无物种") : rest == 0 ? L("已保存 · AviList 已涵盖全部物种") : L("已保存 · 已补全 \(kept.count) / \(rest) 种") + date
        return [line, sync.problem].compactMap { $0 }.joined(separator: L("；"))
    }

    private func save() {
        let key = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        guard IUCNKeychain.save(key) else { message = L("无法写入钥匙串。"); return }
        entry = ""; hasKey = true; message = sync.uncovered.isEmpty ? L("已保存。") : L("已保存，正在取得 AviList 未涵盖物种的保护等级。")
        sync.start(force: false)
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
