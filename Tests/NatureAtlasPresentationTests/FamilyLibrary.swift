import Foundation
import NatureAtlasCore

extension AppModel {
    /// Opens a new library with two members, as the tests that browse need; a new library of the app itself is empty.
    func activateWithFamily(_ root: URL) async {
        do {
            let store = try await LibraryStore.open(root: root, mode: .create)
            for (name, code) in [("Helen Clark", "HC"), ("Wendy Cole", "WC")] {
                _ = try await store.savePerson(PersonInput(displayName: name, photographerCode: code))
            }
            try await store.close()
        } catch { return }
        await activate(root, mode: .existing)
    }
}
