import Foundation
import LinnetCore

/// A link into 出行 from another page: one outing to open, or a species whose outings to list.
enum OutingRequest: Equatable {
    case outing(OutingKey)
    /// Under the name its page showed: the outings may be read before the names they are to be told in.
    case species(UUID, name: String)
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
        leavingSpecies {
            if selectedPersonID != key.personID, perspectivePeople.contains(where: { $0.id == key.personID }) { selectedPersonID = key.personID }
            outingRequest = .outing(key); navigate(to: .outings)
        }
    }

    /// A species' page from another page (a photo's bird, a species on the home page), with the way back to it. What 图鉴 lists stays as it
    /// was left.
    func openSpecies(_ taxonID: UUID, photo: Photo? = nil) {
        guard allowsNavigation, let origin = selection, origin.page != .species else { return }
        navigate(to: .species) {
            speciesPhoto = photo
            personalLifeDex.update { $0.selectedID = taxonID; $0.path = [taxonID] }
            selectedSpeciesID = taxonID
        }
        speciesReturn = origin
    }
    /// A page's own icon, or its line in the menu. 图鉴's, while a species is open on it, goes back to the list, 出行's from the desk to the
    /// outing, as 添加's goes to its ways in and the viewer's page closes the photo.
    func openPage(_ destination: AtlasDestination) {
        if destination == .species, selection?.page == .species, !personalLifeDex.state.path.isEmpty {
            // With it a photo of its open large, on the way back into its cover or not.
            speciesPage.flight.stop(); endPhotoViewer()
            speciesReturn = nil; personalLifeDex.update { $0.path = [] }
        } else if destination == .outings, selection == .outings, outingsModel.showsDesk, !isViewingPhoto { outingsModel.closeDesk() }
        else { navigate(to: destination) }
    }
    /// The menu's 年度回顾: onto the home page, whose cover it grows from, without the photo that may have been left open over it.
    func showReview() { parkedViewers[.dashboard] = nil; openPage(.dashboard); wantsReview = true }
    /// Back from a species' page: to the page it was opened from, else to 图鉴.
    func leaveSpeciesPage() {
        let origin = speciesReturn
        personalLifeDex.update { $0.path = [] }
        if let origin { navigate(to: origin) }
    }

    /// The species whose page led to the page now open, where its title stands: not over the desk or the map, which have their own way back.
    var speciesBackTitle: String? {
        guard let speciesLeft, !isViewingPhoto, selection == .photos || selection == .outings && !outingsModel.showsDesk && outingsModel.browsing != .map else { return nil }
        return speciesName(speciesLeft.id)
    }
    /// Back to the species' page, on the day it was left on, with its own way back as it was.
    func returnToSpecies() {
        guard let left = speciesLeft, allowsNavigation else { return }
        if personalLifeDex.state.path.last != left.id { personalLifeDex.update { $0.selectedID = left.id; $0.path = [left.id] } }
        navigate(to: .species)
        speciesReturn = left.origin
    }

    /// Lists only the outings that recorded this species.
    func showSpeciesOutings(_ taxonID: UUID) {
        guard let name = speciesName(taxonID) else { return }
        leavingSpecies { outingRequest = .species(taxonID, name: name); navigate(to: .outings) }
    }
    /// A species as 图鉴 names it.
    func speciesName(_ taxonID: UUID) -> String? {
        let preference = SpeciesNamePreference(rawValue: UserDefaults.standard.string(forKey: SpeciesNamePreference.key) ?? "") ?? .automatic
        return personalLifeDex.cards.first { $0.id == taxonID }.map { personalLifeDex.names($0.taxon, preference: preference).primary }
    }

    /// A recorded location on 出行's map: the outing there, on its province, with the place picked.
    func openMapLocation(_ id: UUID) async {
        let source = try? await workspace.library().locations(limit: 100_000).first { $0.id == id }?.fields.sourceLocationID
        outingRequest = .place(source.map { "source:" + $0 } ?? "location:" + id.uuidString)
        navigate(to: .outings)
    }
}

extension OutingsModel {
    /// Whether what a link leads to is among the outings as they were last read: one that has just come in is not yet.
    func has(_ request: OutingRequest) -> Bool {
        switch request {
        case let .outing(key), let .desk(key): OutingIndex(outings)[key] != nil
        case let .day(date, place): outings.contains { $0.date == date && (place == nil || $0.placeName == place) }
        case .species, .map, .place: true
        }
    }
    /// Goes where a link from another page leads, with what it leads to in the list: searched or filtered away it was not there, and
    /// the page went on to the newest outing that was.
    func follow(_ request: OutingRequest) {
        browsing = request.opensList ? .list : .map; search = ""
        switch request {
        case let .outing(key), let .desk(key): select(key)
        case .map: mapPlace = nil; mapLevel = firstMapLevel
        case let .place(place):
            if let here = outings.filter({ $0.id.place == place }).max(by: { $0.date < $1.date }) { showOnMap(here) } else { mapPlace = nil; mapLevel = firstMapLevel }
        case let .day(date, place):
            // Just imported: the outing of that day at that place, else another of the day.
            checklistKind = .all
            let day = outings.filter { $0.date == date }
            if let found = day.first(where: { $0.placeName == place }) ?? day.first { select(found.id) }
        case let .species(id, name):
            // Its name goes into the toolbar's search, so the list shows its outings the way a typed search would. Only that species: a
            // name such as 白鹭 is contained in 中白鹭 and 大白鹭 too.
            checklistKind = .all; searchOnly(id, name: name)
            let shown = shown
            if let first = shown.first, !shown.contains(where: { $0.id == selectedID }) { select(first.id) }
            return
        }
        if selected != nil, !shown.contains(where: { $0.id == selectedID }) { checklistKind = .all }
    }
    /// What 重置本页筛选 takes away; a search stays, as on 图鉴. The desk covers all that is filtered.
    var hasFilters: Bool { !showsDesk && (checklistKind != .all || filtering) }
}
