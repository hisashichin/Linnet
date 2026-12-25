import NatureAtlasCore
import SwiftUI

extension AppModel {
    /// Records of a form that waited in a library from before eBird's rules were followed by themselves. A species met this
    /// way for the first time gets its names as after an import.
    func countFormsByEBirdRules() async {
        guard !isBusy, let store = try? await workspace.library(), ((try? await store.countFormsAsSpecies()) ?? 0) > 0 else { return }
        await enrichImportedTaxonomyIfEnabled()
        await refresh()
    }
    func enrichImportedTaxonomyIfEnabled() async {
        guard !isBusy, let libraryID = snapshot?.manifest.libraryID else { return }
        do {
            let store = try await workspace.library()
            guard try await store.taxonomySyncSettings().automaticAfterImport else {
                // What eBird's list saved here settles by itself needs no request.
                if try await store.countFormsAsSpecies() > 0 { await refresh() }
                return
            }
            isSyncingTaxonomy = true; isEnrichingAfterImport = true
            defer { isEnrichingAfterImport = false }
            taxonomySyncMessage = L("清单已导入，正在取得物种名称…")
            let service = TaxonomySyncService(store: store, client: taxonomyHTTPClient)
            let receipt = try await service.afterImport()
            let warnings = await service.lastWarnings
            guard snapshot?.manifest.libraryID == libraryID else { isSyncingTaxonomy = false; return }
            taxonomySyncMessage = receipt.map { $0.pendingReviews > 0 ? L("\($0.associatedObservations) 条记录已对应到物种，\($0.pendingReviews) 项待核对。") : L("\($0.associatedObservations) 条记录已对应到物种。") } ?? (warnings.isEmpty ? L("物种资料已是最新。") : L("清单已导入，部分物种资料尚未取得，可在“设置 › 物种资料”中检查更新。"))
            if receipt != nil && !warnings.isEmpty { taxonomySyncMessage = (taxonomySyncMessage ?? "") + L(" 另有 \(warnings.count) 项资料尚未取得。") }
            isSyncingTaxonomy = false; taxonomyEnrichRuns += 1
            await refresh()
        } catch {
            isSyncingTaxonomy = false
            taxonomySyncMessage = L("清单已导入，物种资料未能取得：") + describe(error)
        }
    }
    /// Names a bird, first fetching eBird's official table (3 MB, public, nothing about the library sent) when there is none
    /// yet. It used to come only with the first imported checklist: someone with photos alone could not confirm any bird.
    func withEBirdReference<T>(fetching: (() -> Void)? = nil, _ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch OriginalDecisionError.missingReference {
            guard !isSyncingTaxonomy else { throw OriginalDecisionError.missingReference }
            fetching?(); isSyncingTaxonomy = true; defer { isSyncingTaxonomy = false }
            do { _ = try await TaxonomySyncService(store: workspace.library(), client: taxonomyHTTPClient).checkEBirdReferenceUpdate() }
            catch TaxonomySyncError.offline { throw OriginalDecisionError.missingReference }
            catch { throw ObservationImportError.invalid(L("未能取得 eBird 分类表，此次没有确认：") + describe(error)) }
            return try await work()
        }
    }
}
