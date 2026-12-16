import Foundation
import NatureAtlasCore

/// A link into 出行 from another page: one outing to open, or a species whose outings to list.
enum OutingRequest: Equatable {
    case outing(OutingKey)
    case species(UUID)
    /// The map, on the world.
    case map
    /// The map at one eBird place (the outing key's `place`).
    case place(String)
    /// That outing, with the desk open on the photos still to identify (from the home page).
    case desk(OutingKey)
    /// Shown in the list (an outing, the desk, a species' outings), not on the map.
    var opensList: Bool {
        switch self { case .outing, .species, .desk: true; case .map, .place: false }
    }
}

extension AppModel {
    /// Opens the outing an observation belongs to: the selected member's when they were there, otherwise the first
    /// observer's, switching to that member so the outing is listed.
    func openOuting(forObservation id: UUID) async {
        do {
            let keys = try await workspace.library().outingKeys(observationID: id)
            guard let key = keys.first(where: { $0.personID == selectedPersonID }) ?? keys.first else { navigate(to: .outings); return }
            if selectedPersonID != key.personID, perspectivePeople.contains(where: { $0.id == key.personID }) { selectedPersonID = key.personID }
            outingRequest = .outing(key); navigate(to: .outings)
        } catch { navigate(to: .outings) }
    }

    /// Lists only the outings that recorded this species.
    func showSpeciesOutings(_ taxonID: UUID) {
        outingRequest = .species(taxonID); navigate(to: .outings)
    }

    /// A recorded location on 出行's map: the outing there, on its province, with the place picked.
    func openMapLocation(_ id: UUID) async {
        let source = try? await workspace.library().locations(limit: 100_000).first { $0.id == id }?.fields.sourceLocationID
        outingRequest = .place(source.map { "source:" + $0 } ?? "location:" + id.uuidString)
        navigate(to: .outings)
    }
}
