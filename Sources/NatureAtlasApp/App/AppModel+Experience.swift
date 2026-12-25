import AppKit
import NatureAtlasCore
import SwiftUI

enum AtlasAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { L10n.text("experience.appearance." + rawValue) }
    var colorScheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
    /// Set on the whole app rather than per view with preferredColorScheme: SwiftUI does not undo a scheme it once forced
    /// when the value returns to nil, so "跟随系统" left the settings sheet (and sometimes the window) in the old look.
    /// With the app's appearance every window, sheet and panel follows at once.
    var nsAppearance: NSAppearance? {
        switch self { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
    }
    @MainActor func apply() { NSApp?.appearance = nsAppearance }
    /// Chosen by the person: every window goes from the old look to the new in one fade, title bar and all. The Mac's own
    /// change of look is faded by the system.
    @MainActor func applyFading() {
        for window in NSApp?.windows ?? [] where window.isVisible {
            guard let layer = window.contentView?.superview?.layer else { continue }
            let fade = CATransition()
            fade.type = .fade; fade.duration = AtlasStyle.Motion.turn; fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "atlas.appearance")
        }
        apply()
    }
}

enum SpeciesPhotoScope: String, CaseIterable { case all = "全部", photographed = "已拍摄", unphotographed = "未拍摄" }
enum SpeciesSort: String, CaseIterable { case name = "按学名", firstObserved = "按首见日期", photos = "按成片数量" }

extension AppModel {
    func navigate(to destination: AtlasDestination) {
        guard allowsNavigation else { return }
        if isViewingPhoto {
            // The page's own icon closes the viewer, back to the page. Another page puts it aside for this one, so coming
            // back shows the same photo, opened from the same place.
            if destination == selection { closePhotoViewer() }
            else if let page = selection, let id = photoBrowserID {
                parkedViewers[page] = ParkedViewer(photoID: id, context: photoBrowserContext)
                photoBrowserID = nil; photoBrowserContext = nil; isPhotoImmersive = false
            }
        }
        // Import pages are part of 整理 now; an old link to them lands there.
        let destination = destination == .imports ? AtlasDestination.inbox : destination
        // 整理's own icon, while on 整理, goes back to the most pressing item and every work still to identify.
        if destination == .inbox, selection?.page == .inbox, inboxPhotoScope != nil || organizeSection != nil {
            organizeSection = nil; inboxPhotoScope = nil; Task { await reloadInbox() }
        }
        if selection?.page == .inbox, destination != .inbox { justImportedBatchID = nil }
        if selection != destination {
            if selection?.page == .species { speciesReturn = nil }
            selection = destination
            if let parked = parkedViewers.removeValue(forKey: destination) { photoBrowserContext = parked.context; photoBrowserID = parked.photoID }
        }
    }

    func openOverviewStatistics() async {
        guard snapshot != nil, allowsWorkspaceCommands else { return }
        statisticsYear = nil
        navigate(to: .statistics)
    }

    var libraryDisplayName: String { snapshot?.root.lastPathComponent ?? L("尚未打开资料库") }
    var hasPendingImportPreview: Bool { csvFile != nil }
    var canActivateLibrary: Bool {
        !isBusy && !isPlanningCSV && photoEditorSelection == nil &&
        !isMaintenancePresented && photoBrowserID == nil
    }
    var canChooseLibrary: Bool { canActivateLibrary && !isChoosingLibrary }
    /// 图鉴 has no Inspector: a click opens the species' own page.
    var supportsInspector: Bool { selection == .photos || (selection == .inbox && inboxTask?.isPhotoTask == true) }
    /// Whether there is nothing on this page yet, which is not a search that found nothing. Such a page is one message in
    /// the middle: no search, order, filter, size or inspector, which all come with the first thing to use them on.
    func isEmpty(_ page: AtlasDestination) -> Bool {
        switch page {
        // Each by what it read itself: outings and species also come from originals alone, which the library does not count.
        case .outings: emptyPages.contains(.outings)
        case .photos: snapshot?.inventory.photoRecords == 0 || emptyPages.contains(.photos)
        case .species: personalLifeDex.isKnownEmpty
        case .inbox, .imports: isEmpty(.photos)
        case .dashboard, .statistics: false
        }
    }
    /// The inspector can be opened here: the page has one, and something to show in it.
    var offersInspector: Bool { isViewingPhoto || supportsInspector && !isEmpty(selection ?? .dashboard) }
    var inspectorPreferenceKey: String { "workspace.inspector." + (selection ?? .dashboard).rawValue }

    /// The page's inspector as last left: open unless it was closed by hand. Only its button
    /// opens and closes it; choosing a photo never does, so the wall keeps its width and nothing moves under the pointer.
    var inspectorPreference: Bool { UserDefaults.standard.object(forKey: inspectorPreferenceKey) as? Bool ?? true }

    var showsInspector: Bool {
        if isViewingPhoto { return viewerInspectorShown }
        return offersInspector && isInspectorPresented
    }

    func toggleInspector() { setInspectorVisible(!showsInspector) }

    func setInspectorVisible(_ visible: Bool) {
        if isViewingPhoto { viewerInspectorShown = visible; return }
        guard supportsInspector else { return }
        isInspectorPresented = visible
    }

    var pageSearch: String {
        get {
            switch selection { case .photos: photoFilter.search; case .species: personalLifeDex.state.search; case .outings: outingsModel.search; default: "" }
        }
        set {
            switch selection {
            case .photos: photoFilter.search = newValue
            case .species: personalLifeDex.update(resetPage: true) { $0.search = newValue; $0.path = [] }
            case .outings: outingsModel.search = newValue
            default: break
            }
        }
    }

    var isLibraryEmpty: Bool {
        guard let inventory = snapshot?.inventory else { return false }
        return inventory.observations == 0 && inventory.photoRecords == 0
    }

    // A menu shortcut must not replace a page while its sheet has an unfinished form.
    var allowsWorkspaceCommands: Bool { !isBusy && !hasOpenForm }
    /// Pages can be turned while a first import's names are being fetched, which takes half a minute and only reads the
    /// network; everything that writes still waits (`allowsWorkspaceCommands`).
    var allowsNavigation: Bool { (!isBusy || isEnrichingAfterImport) && !hasOpenForm }
    /// Buttons on a page: they wait like the menus, but do not fade under 界面介绍, which covers them anyway.
    var holdsPageActions: Bool { !allowsWorkspaceCommands && tourStep == nil }
    private var hasOpenForm: Bool {
        setup != nil || tourStep != nil || isChoosingLibrary || photoEditorSelection != nil || isMaintenancePresented ||
        NSApp?.keyWindow?.sheetParent != nil || NSApp?.keyWindow?.attachedSheet != nil
    }

    var canSearchCurrentPage: Bool {
        snapshot != nil && allowsWorkspaceCommands && [.species, .photos, .outings].contains(selection ?? .dashboard)
            && !(selection == .outings && outingsModel.showsDesk) && !isEmpty(selection ?? .dashboard)
    }

    var hasPhotoFilters: Bool { photoImportPaths != nil || photoFilter.hasFilters }
    var hasSpeciesFilters: Bool { personalLifeDex.state.hasFilters || speciesFilter.observedOnly || speciesFilter.photographedOnly || speciesPhotoScope != .all || !speciesClassificationSearch.isEmpty }

    var hasCurrentPageFilters: Bool {
        switch selection {
        case .photos: hasPhotoFilters
        case .species: hasSpeciesFilters
        default: false
        }
    }

    func resetCurrentPageFilters() {
        guard allowsWorkspaceCommands else { return }
        switch selection {
        case .photos: clearPhotoFilters()
        case .species: resetSpeciesFilters()
        default: break
        }
    }

    func resetSpeciesFilters() { let search = speciesFilter.search; speciesFilter = SpeciesFilter(); speciesFilter.search = search; speciesPhotoScope = .all; speciesClassificationSearch = ""; personalLifeDex.personID = selectedPersonID; personalLifeDex.clearFilters() }

    func requestPageSearch() {
        guard canSearchCurrentPage else { return }
        searchFocusRequest = UUID()
    }
}
