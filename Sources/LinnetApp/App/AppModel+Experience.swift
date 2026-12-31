import AppKit
import LinnetCore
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
        if let review { if destination == review.cover.page { review.close(); return }; self.review = nil; reviewWords = nil }
        if isViewingPhoto {
            // The page's own icon closes the viewer, back to the page. Another page puts it aside for this one, so coming
            // back shows the same photo, opened from the same place.
            if destination == selection { closePhotoViewer() }
            // Closed already, its photo still on the way back into its cover.
            else if selection == .species, speciesPage.flight.isClosing { speciesPage.flight.stop(); endPhotoViewer() }
            else if let page = selection, let id = photoBrowserID {
                parkedViewers[page] = ParkedViewer(photoID: id, context: photoBrowserContext)
                photoBrowserID = nil; photoBrowserContext = nil; isPhotoImmersive = false
            }
        }
        // Import pages are part of 添加; an old link to them lands there.
        let destination = destination == .imports ? AtlasDestination.inbox : destination
        // 添加's own icon, while on it, goes back to what it opens on.
        if destination == .inbox, selection?.page == .inbox, inboxPhotoScope != nil || organizeSection != nil { showAddPage(); Task { await reloadInbox() } }
        if selection?.page == .inbox, destination != .inbox { justImported = nil; organizeOrigin = nil }
        if selection != destination {
            selection = destination
            if let parked = parkedViewers.removeValue(forKey: destination) { photoBrowserContext = parked.context; photoBrowserID = parked.photoID }
        }
    }

    /// To a page with something to show there: one species, an outing's photos. The photo left open large on that page, how far its wall was
    /// scrolled and what lay open of a species belong to what it showed before.
    func navigate(to destination: AtlasDestination, showing prepare: () -> Void) {
        guard allowsNavigation else { return }
        parkedViewers[destination] = nil
        if destination == .photos { photoWallAnchor = nil } else if destination == .species { speciesPage.close() }
        prepare(); navigate(to: destination)
    }

    func openOverviewStatistics() async {
        guard snapshot != nil, allowsWorkspaceCommands else { return }
        statisticsYear = nil
        navigate(to: .statistics)
    }

    var libraryDisplayName: String { snapshot?.root.lastPathComponent ?? L("尚未打开资料库") }
    var hasPendingImportPreview: Bool { csvFile != nil }
    var canActivateLibrary: Bool {
        !isBusy && !isPlanningCSV && photoEditorSelection == nil && !isMaintenancePresented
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
    var inspectorPreferenceKey: String { "workspace.inspector." + (selection ?? .dashboard).rawValue + (selection == .photos ? ".chosen" : "") }

    /// Whether the page's inspector is wanted, as last left: yes unless it was closed by hand. In 整理 it is then open; on 照片 it comes with the
    /// photo chosen.
    var inspectorPreference: Bool { UserDefaults.standard.object(forKey: inspectorPreferenceKey) as? Bool ?? true }

    var showsInspector: Bool {
        if isViewingPhoto { return viewerInspectorShown }
        return offersInspector && (selection == .photos ? photoDrawerIsOut : isInspectorPresented)
    }
    /// On 照片 it comes over the wall's right side with the photo chosen, so that no photo moves, and goes with it.
    var photoDrawerIsOut: Bool { selection == .photos && isInspectorPresented && !selectedPhotoIDs.isEmpty && !isEmpty(.photos) }
    /// With no photo chosen there is nothing to show on 照片, and its button rests.
    var canToggleInspector: Bool { offersInspector && (isViewingPhoto || selection != .photos || !selectedPhotoIDs.isEmpty) }
    /// Beside the page, which gives it its room.
    var docksInspector: Bool { showsInspector && (isViewingPhoto || selection != .photos) }

    func toggleInspector() { setInspectorVisible(!showsInspector) }

    /// By its button: the same everywhere, it slides in or out and is remembered. Going to another page it is simply there or not.
    func setInspectorVisible(_ visible: Bool) {
        withAnimation(PhotoInspectorDrawer.motion(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
            if isViewingPhoto { viewerInspectorShown = visible; return }
            guard supportsInspector, selection != .photos || !selectedPhotoIDs.isEmpty else { return }
            isInspectorPresented = visible
        }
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
        case .outings: outingsModel.hasFilters
        default: false
        }
    }

    func resetCurrentPageFilters() {
        guard allowsWorkspaceCommands else { return }
        switch selection {
        case .photos: clearPhotoFilters()
        case .species: resetSpeciesFilters()
        case .outings: outingsModel.checklistKind = .all; outingsModel.minimumStars = 0; outingsModel.onlyPicked = false
        default: break
        }
    }

    func resetSpeciesFilters() { let search = speciesFilter.search; speciesFilter = SpeciesFilter(); speciesFilter.search = search; speciesPhotoScope = .all; speciesClassificationSearch = ""; personalLifeDex.personID = selectedPersonID; personalLifeDex.clearFilters() }

    func requestPageSearch() {
        guard canSearchCurrentPage else { return }
        searchFocusRequest = UUID()
    }
}
