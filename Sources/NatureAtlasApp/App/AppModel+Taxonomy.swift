import NatureAtlasCore
import SwiftUI

extension AppModel {
    func enrichImportedTaxonomyIfEnabled() async {
        guard !isBusy, let libraryID = snapshot?.manifest.libraryID else { return }
        do {
            let store = try await workspace.library()
            guard try await store.taxonomySyncSettings().automaticAfterImport else { return }
            isSyncingTaxonomy = true; isEnrichingAfterImport = true
            defer { isEnrichingAfterImport = false }
            taxonomySyncMessage = "原始观察已保存，正在补充分类资料…"
            let service = TaxonomySyncService(store: store, client: taxonomyHTTPClient)
            let receipt = try await service.afterImport()
            let warnings = await service.lastWarnings
            guard snapshot?.manifest.libraryID == libraryID else { isSyncingTaxonomy = false; return }
            taxonomySyncMessage = receipt.map { "分类补充：\($0.associatedObservations) 条观察已匹配，\($0.pendingReviews) 项待核对。" } ?? (warnings.isEmpty ? "分类缓存已检查，没有新变化。" : "原始观察已保存，部分分类资料尚未取得，稍后可重新检查。")
            if receipt != nil && !warnings.isEmpty { taxonomySyncMessage = (taxonomySyncMessage ?? "") + " 另有 \(warnings.count) 项资料暂未取得。" }
            isSyncingTaxonomy = false; taxonomyEnrichRuns += 1
            await refresh()
        } catch {
            isSyncingTaxonomy = false
            taxonomySyncMessage = "观察导入已保留；分类资料稍后重试：" + describe(error)
        }
    }
}
