import AppKit
import NatureAtlasCore

extension AppModel {
    private var perspectivePreferenceKey: String? {
        snapshot.map { "workspace.perspective.v1." + $0.manifest.libraryID.uuidString + "." + $0.root.standardizedFileURL.path }
    }
    func persistPerspective() {
        guard let key = perspectivePreferenceKey else { return }
        guard let selectedPersonID else { return }
        UserDefaults.standard.set(selectedPersonID.uuidString, forKey: key)
    }
    func restorePerspective() {
        let saved = perspectivePreferenceKey.flatMap { UserDefaults.standard.string(forKey: $0) }.flatMap(UUID.init(uuidString:))
        // A display code or renamed member can never redirect a saved UUID to another person. There is no joint view:
        // with nothing saved, or a member no longer available, the first available member is shown.
        let available = snapshot?.people.filter(\.isAvailableForPerspective) ?? []
        selectedPersonID = saved.flatMap { id in available.contains { $0.id == id } ? id : nil } ?? available.first?.id
    }
    func choosePerspective(_ id: UUID) {
        guard !isBusy, !isActivatingLibrary, perspectivePeople.contains(where: { $0.id == id }) else { return }
        selectedPersonID = id
    }
    func reloadMemberAvatars() async {
        let token = UUID(); avatarLoadRequest = token
        guard let snapshot else { memberAvatars = [:]; return }
        do {
            let data = try await workspace.library().personAvatars()
            guard avatarLoadRequest == token, self.snapshot?.root == snapshot.root,
                  self.snapshot?.manifest.libraryID == snapshot.manifest.libraryID else { return }
            guard data != memberAvatarData else { return }
            memberAvatars = data.compactMapValues(NSImage.init(data:)); memberAvatarData = data
        } catch {
            if avatarLoadRequest == token { memberAvatars = [:] }
        }
    }
    func setMemberAvatar(_ personID: UUID, data: Data?, crop: PersonAvatarCrop = PersonAvatarCrop()) async throws {
        guard !isBusy, let identity = snapshot?.manifest.libraryID else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        defer { isEditingArchive = false }
        let store = try await workspace.library()
        if let data { try await store.setPersonAvatar(personID: personID, imageData: data, crop: crop) }
        else { try await store.resetPersonAvatar(personID: personID) }
        guard snapshot?.manifest.libraryID == identity else { return }
        await reloadMemberAvatars()
    }
}
