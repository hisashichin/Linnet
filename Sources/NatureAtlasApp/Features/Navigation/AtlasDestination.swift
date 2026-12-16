import Foundation

enum AtlasDestination: String, CaseIterable, Identifiable {
    case dashboard, species, photos, statistics, inbox, imports, outings

    var id: String { rawValue }
    var title: String { L10n.text("nav.\(rawValue)") }
    /// The pages in the rail (with 整理 and settings below them). Imports is a page opened from 整理, with a way back.
    /// Home alone, then what was seen (outings, the atlas), the photos of it and the numbers; ⌘1–⌘6 follow this order.
    static let home: [Self] = [.dashboard]
    static let browsing: [Self] = [.outings, .species, .photos, .statistics]
    static let primary: [Self] = home + browsing
    static let secondary: [Self] = [.inbox]
    static let pages: [Self] = primary + secondary

    /// The rail page a destination belongs to: imports sit in 整理.
    var page: Self {
        switch self {
        case .imports: .inbox
        default: self
        }
    }

    var iconAsset: String {
        switch self {
        case .dashboard: "NavHouse"
        case .species: "NavBird"
        case .photos: "NavImages"
        case .statistics: "NavChartNoAxesColumn"
        case .inbox: "NavInbox"
        case .imports: "NavFileInput"
        case .outings: "IconBinoculars"
        }
    }

}
