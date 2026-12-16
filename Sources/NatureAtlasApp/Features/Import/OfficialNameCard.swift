import AppKit
import NatureAtlasCore
import SwiftUI

/// The only place that turns source names into species in bulk: a check against the official table saved on this Mac,
/// then an explicit confirm. Getting and updating the table is 设置 › 物种资料's (检查更新), not this card's.
struct OfficialNameCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasOpenSettings) private var openSettings
    @Binding var plan: TaxonomyMatchPlan?
    /// Of the names waiting, how many the check can confirm and how many it leaves to a person.
    let tally: (automatic: Int, review: Int)?
    @State private var references: [TaxonomyReferenceManifest] = []
    /// Until the saved tables are read the card says nothing about them, so it does not first claim there is none.
    @State private var loaded = false
    @State private var message: String?
    @State private var error: String?
    @State private var working: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasStyle.Spacing.small) {
            HStack(spacing: AtlasStyle.Spacing.small) {
                VStack(alignment: .leading, spacing: AtlasStyle.Spacing.xxs) {
                    Text(references.first.map { "按官方名称表 v\($0.version) 核对" } ?? "尚未取得官方名称表")
                        .font(AtlasStyle.Scale.cardTitle.weight(.semibold))
                    Text(references.isEmpty ? "取得后可一次核对全部待对照的名称；名称表在 设置 › 物种资料 中取得。" : "按学名与官方序号核对，不一致的留待人工确认")
                        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                }
                Spacer(minLength: 8)
                if references.isEmpty {
                    Button("前往设置") {
                        UserDefaults.standard.set(AtlasSettingsCategory.taxonomy.rawValue, forKey: "workspace.settings.section"); openSettings()
                    }
                    .buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.right", height: 28))
                } else {
                    Button("核对") { run("正在核对…") { plan = try await model.workspace.library().previewInstalledEBirdMatch() } }
                        .buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.right", height: 28))
                        .accessibilityIdentifier("mapping.official.preview")
                }
            }
            .disabled(working != nil || model.isBusy)
            if let working { ProgressView(working).controlSize(.small).font(AtlasStyle.Scale.supporting) }
            if let plan, let tally {
                Divider()
                HStack(spacing: AtlasStyle.Spacing.small) {
                    Text("可自动确认 \(tally.automatic) 个 · 需人工确认 \(tally.review) 个")
                        .font(AtlasStyle.Scale.body.monospacedDigit())
                    Spacer(minLength: 8)
                    Button("确认 \(tally.automatic) 个") { apply(plan) }
                        .buttonStyle(AtlasButtonStyle(kind: .primary))
                        .disabled(plan.automaticCount == 0 || working != nil || model.isBusy)
                        .accessibilityIdentifier("mapping.official.apply")
                }
                let outdated = plan.rows.filter { $0.reason == "release_not_installed" }.count
                if outdated > 0 {
                    Text("有 \(outdated) 条观察的官方序号不属于本机已保存的名称表（最新为 v\(plan.reference.version)）。eBird 每年更新分类，请先在 设置 › 物种资料 中检查更新；若已是最新版本，请从 eBird 重新导出 CSV。")
                        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mapping.official.outdated")
                }
            }
            if let message { Text(message).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            if let error {
                Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).textSelection(.enabled)
            }
        }
        .padding(14)
        .opacity(loaded ? 1 : 0)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .task(id: model.snapshot?.manifest.libraryID) { plan = nil; message = nil; await reload() }
    }

    private func reload() async {
        do { references = try await model.workspace.library().installedEBirdReferences() } catch { self.error = model.describe(error) }
        loaded = true
    }
    private func run(_ title: String, _ operation: @escaping () async throws -> Void) {
        working = title; error = nil; message = nil
        Task { do { try await operation() } catch { self.error = model.describe(error) }; working = nil; await reload() }
    }
    private func apply(_ plan: TaxonomyMatchPlan) {
        run("正在确认…") {
            let receipt = try await model.workspace.library().applyEBirdTaxonomy(planID: plan.id)
            self.plan = nil
            message = "已确认 \(receipt.applied.count) 条观察，新建 \(receipt.createdTaxa) 个物种。编号需在图鉴中审核后发放。"
            await model.reloadObservationData(); await model.refresh(); await model.reloadInbox()
        }
    }
}
