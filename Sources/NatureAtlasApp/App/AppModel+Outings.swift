import Foundation
import NatureAtlasCore

/// A link into 出行 from another page: one outing to open, or a species whose outings to list.
enum OutingRequest: Equatable {
    case outing(OutingKey)
    case species(UUID)
    /// The outing of a day at a place, just imported.
    case day(String, place: String?)
    /// The map, on the country of all outings, or the world.
    case map
    /// The map at one eBird place (the outing key's `place`).
    case place(String)
    /// That outing, with the desk open on the photos still to identify (from the home page).
    case desk(OutingKey)
    /// Shown in the list (an outing, the desk, a species' outings), not on the map.
    var opensList: Bool {
        switch self { case .outing, .species, .desk, .day: true; case .map, .place: false }
    }
    /// The one outing it names.
    var outing: OutingKey? {
        switch self { case .outing(let key), .desk(let key): key; case .species, .map, .place, .day: nil }
    }
}

extension AppModel {
    /// Opens the outing an observation belongs to: the selected member's when they were there, otherwise the first
    /// observer's, switching to that member so the outing is listed.
    func openOuting(forObservation id: UUID) async {
        do {
            let keys = try await workspace.library().outingKeys(observationID: id)
            guard let key = keys.first(where: { $0.personID == selectedPersonID }) ?? keys.first else { navigate(to: .outings); return }
            openOuting(key)
        } catch { navigate(to: .outings) }
    }

    /// Opens one outing, whose member is the one shown.
    func openOuting(_ key: OutingKey) {
        if selectedPersonID != key.personID, perspectivePeople.contains(where: { $0.id == key.personID }) { selectedPersonID = key.personID }
        outingRequest = .outing(key); navigate(to: .outings)
    }

    /// A species' page from another page (a photo's bird), with the way back to it. What 图鉴 lists stays as it was left.
    func openSpecies(_ taxonID: UUID) {
        guard allowsNavigation, let origin = selection, origin.page != .species else { return }
        personalLifeDex.update { $0.selectedID = taxonID; $0.path = [taxonID] }
        selectedSpeciesID = taxonID
        navigate(to: .species); speciesReturn = origin
    }
    /// Back from a species' page: to the page it was opened from, else to 图鉴.
    /// A page's own icon, or its line in the menu. 图鉴's, while a species is open on it, goes back to the list, as 整理's
    /// goes to its most pressing item and the viewer's page closes the photo.
    func openPage(_ destination: AtlasDestination) {
        if destination == .species, selection?.page == .species, !personalLifeDex.state.path.isEmpty { speciesReturn = nil; personalLifeDex.update { $0.path = [] } }
        else { navigate(to: destination) }
    }
    func leaveSpeciesPage() {
        let origin = speciesReturn
        personalLifeDex.update { $0.path = [] }
        if let origin { navigate(to: origin) }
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
