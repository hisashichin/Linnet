import NatureAtlasCore

extension InboxCategory {
    var isPhotoTask: Bool {
        switch self {
        case .unassociatedPhotos, .unidentifiedPhotos, .candidatePhotos, .missingDates, .missingDevices, .unlinkedObservations, .observationCandidates: true
        default: false
        }
    }
}
