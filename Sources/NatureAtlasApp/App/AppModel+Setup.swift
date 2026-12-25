import AppKit
import NatureAtlasCore
import UniformTypeIdentifiers

extension AppModel {
    /// The assistant shows while the open library has nobody in it: a new one, whether the app's first or made in 设置.
    func beginSetupIfNeeded() {
        if snapshot?.people.isEmpty == true { if setup == nil { setup = SetupModel() } } else { setup = nil }
    }
    /// After the last step: the library is read again with its members, and the home page shows.
    func endSetup(first: UUID?) async {
        selection = .dashboard
        await refresh()
        if let first { choosePerspective(first) }
        _ = try? await connectLibrary()
        introducesPages = true
        setup = nil
        watchPhotoFolders()
        await enrichImportedTaxonomyIfEnabled()
    }

    func setPhotoFolders(_ person: UUID, library: UUID, originals: URL, works: URL) {
        UserDefaults.standard.set(originals.standardizedFileURL.path, forKey: OutingsModel.originalsKey(library: library, person: person))
        UserDefaults.standard.set(works.standardizedFileURL.path, forKey: Self.worksKey(library: library, person: person))
    }
    /// A member added in 设置 gets the standard folders too, as in the assistant.
    func giveStandardFolders(to person: Person) async {
        guard let library = snapshot?.manifest.libraryID, originalsFolder(person.id) == nil, worksFolder(person.id) == nil else { return }
        let originals = MemberFolders.standard(.originals, name: person.displayName), works = MemberFolders.standard(.works, name: person.displayName)
        do { for folder in [originals, works] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } } catch { return }
        setPhotoFolders(person.id, library: library, originals: originals, works: works)
        if let store = try? await workspace.library() { await syncWorksFolders(store) }
    }

    /// The member's eBird account, made under their name when they have none: eBird's file does not say whose it is.
    func sourceAccount(for person: Person, source: DataSource = .ebird) async throws -> SourceAccount {
        let store = try await workspace.library()
        if let mine = try await store.sourceAccounts(limit: 10_000).first(where: { $0.fields.source == source && $0.fields.isActive && $0.fields.personID == person.id }) { return mine }
        return try await store.createSourceAccount(SourceAccountFields(personID: person.id, source: source, username: person.displayName))
    }
    /// A member's first download, with nothing in the library to compare it with: written without the check page.
    func importFirstDownload(_ file: ObservationImportFile, for person: Person, progress: @escaping @Sendable (ObservationImportProgress) -> Void) async throws -> ObservationImportResult {
        let account = try await sourceAccount(for: person), store = try await workspace.library()
        let plan = try await store.previewObservationImport(file, accountID: account.id, observerIDs: [person.id], policy: .reconcileChecklists)
        guard plan.canImport, !plan.needsConfirmation else { throw ObservationImportError.stalePreview }
        return try await store.importObservations(plan, progress: progress)
    }

    static func ebirdDownloadPanel(for name: String?) -> NSOpenPanel {
        let panel = NSOpenPanel(); panel.title = L("导入 eBird 清单")
        panel.allowedContentTypes = [.zip, .commaSeparatedText, .plainText]; panel.allowsMultipleSelection = false
        panel.message = name.map { L("选择从 eBird 下载的 MyEBirdData（ZIP 或 CSV），记录归入 \($0)。") } ?? L("选择从 eBird 下载的 MyEBirdData（ZIP 或 CSV）。")
        return panel
    }
    static let ebirdDownloadPage = URL(string: "https://ebird.org/downloadMyData")!
}
