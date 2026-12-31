import LinnetCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var toolbarPresentation = AtlasToolbarPresentation()
    @State private var chromeBreadth = AtlasShellStyle.defaultChromeBreadth
    /// Kept from the outings' own announcement: watching all of them here would redraw the window with every photo read.
    @State private var showsDesk = false
    @State private var showsMap = false
    /// The window's size, for sizing Settings. Kept out of SwiftUI's state: written on every frame of a resize, a state
    /// value redrew every page each frame. Only while Settings is open does a resize redraw (`settingsResize`).
    @State private var windowSize = WindowSize()
    @State private var settingsResize = 0
    private final class WindowSize { var value = CGSize(width: 1280, height: 768) }
    private var availableSize: CGSize { _ = settingsResize; return windowSize.value }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            // A container of its own, not a Group: the toolbar behind it stays the one toolbar when the assistant comes or goes
            // (through a Group it was taken down and built again, which crashed AppKit).
            ZStack {
                if let setup = model.setup {
                    SetupView(setup: setup).id(model.language).background { SetupWindowSize() }
                } else {
                    AtlasAppShell(chromeBreadth: chromeBreadth) {
                        AtlasInspectorSplit(isPresented: model.docksInspector, page: model.isViewingPhoto ? 360 : OrganizeMetrics.page, flight: model.selection == .species ? model.speciesPage.flight : nil) {
                            // The viewer lies over the page, which stays as it was underneath (the wall keeps its place).
                            ZStack {
                                workspace.modifier(KeepsItsWidth(isCovered: [.photos, .species, .dashboard].contains(model.selection) && model.isViewingPhoto))
                                if model.selection == .photos { PhotoInspectorDrawer(isOut: model.photoDrawerIsOut) }
                                if model.isViewingPhoto { viewer.transition(.opacity) }
                                if model.selection == .species { PhotoFlightLayer(flight: model.speciesPage.flight) }
                            }
                            .coordinateSpace(.named(PhotoFlight.space))
                        } inspector: { inspectorContent }
                    }
                    .overlay { CardPrompt() }
                    .id(model.language)
                    // Under the introduction nothing lights up or shows its name as the pointer passes.
                    .allowsHitTesting(model.tourStep == nil && model.review == nil).accessibilityHidden(model.review != nil)
                }
            }
            .overlay { OpeningCover(opening: model.opening) }
            .background {
                AtlasNativeToolbar(model: model, browser: model.personalLifeDex, presentation: toolbarPresentation, showsDesk: showsDesk, showsMap: showsMap,
                                   onChromeHeightChange: { chromeBreadth = $0 })
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .navigationTitle(shellTitle)
            .background {
#if DEBUG && SHELL_LAYOUT_VALIDATION
                AppShellGeometryProbe(page: model.selection?.rawValue ?? "dashboard", inspector: model.showsInspector)
#endif
            }
        }
        .toolbarBackground(Color(nsColor: AtlasShellStyle.frameColor(model.appearance.colorScheme ?? scheme)), for: .windowToolbar)
        // The year in review reaches up under the bar.
        .toolbarBackground(model.review == nil ? .visible : .hidden, for: .windowToolbar)
        .buttonStyle(AtlasButtonStyle())
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .background(PhotoFullScreen(model: model, shown: model.isPhotoImmersive))
        .background { PageTourLayer(model: model, step: model.tourStep).accessibilityHidden(true) }
        .background { ReviewLayer(model: model, stage: model.review).accessibilityHidden(true) }
        .modifier(ReviewCloses(model: model))
        .onChange(of: model.setup == nil) { _, ended in
            // A library with nobody in it, opened or made in 设置: what comes next is behind it.
            if !ended { toolbarPresentation.isSettingsPresented = false }
            guard ended, model.introducesPages else { return }
            model.introducesPages = false
            // After the window has grown back to its usual size.
            Task { try? await Task.sleep(for: .milliseconds(700)); model.beginTour() }
        }
        .onAppear { model.appearance.apply() }
        .onReceive(model.outingsModel.deskShown) { showsDesk = $0 }
        .onReceive(model.outingsModel.mapShown) { showsMap = $0 }
        .dialogIcon(Image("AppPlate"))
        .focusedSceneObject(model)
        .focusedSceneObject(toolbarPresentation)
        // Command availability also depends on native sheet ownership, which is not an @Published model field.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { _ in
            model.objectWillChange.send()
        }
        .environment(\.atlasOpenSettings, AtlasOpenSettings { toolbarPresentation.showSettings(for: model, at: $0) })
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            windowSize.value = size
            if toolbarPresentation.isSettingsPresented { settingsResize &+= 1 }
        }
        .tint(AtlasStyle.accent)
        .task { await model.loadIfNeeded() }
        .onChange(of: model.selectedPersonID) { _, _ in guard !model.isActivatingLibrary && !model.isRestoringBrowsePreferences else { return }; model.speciesNavigation = []; Task { await model.reloadPhotoLibrary(); await model.reloadSpecies(); await model.reloadReviewData() } }
        .overlay(alignment: .bottom) { PhotoCopyNotice() }
        .sheet(item: $model.photoEditorSelection) { PhotoEditorView(selection: $0) }
        .sheet(isPresented: $model.isMaintenancePresented) { LibraryMaintenanceView() }
        .sheet(item: $toolbarPresentation.sheet) { AtlasToolbarSheetView(kind: $0, presentation: toolbarPresentation) }
        .sheet(isPresented: $toolbarPresentation.isSettingsPresented) {
            AtlasSettingsView(page: $toolbarPresentation.settingsPage)
                .environmentObject(model)
                .frame(width: AtlasSettingsMetrics.size(in: availableSize).width,
                       height: AtlasSettingsMetrics.size(in: availableSize).height)
                .environment(\.atlasSettingsPanelSize, AtlasSettingsMetrics.size(in: availableSize))
                .presentationBackground(AtlasStyle.Surface.content)
                .presentationCornerRadius(AtlasSettingsMetrics.cornerRadius)
                .modifier(AtlasSheetEdge(radius: AtlasSettingsMetrics.cornerRadius))
                .presentationBackgroundInteraction(.disabled)
                .atlasLetsAppQuit()
        }
    }

    private var workspace: some View {
        Group {
            if model.snapshot == nil && model.declinedFormalLibrary {
                BrowseEmptyState(title: L("\(FormalLibrary.buildName)不打开正式资料库"), symbol: "books.vertical",
                                 message: L("~/Library/Application Support/NatureAtlasStudio\n只由正式版打开。请选择测试资料库，或使用测试版启动器。")) {
                    HStack {
                        Button(L10n.text("library.open")) { Task { await model.chooseExistingLibrary() } }
                        Button(L10n.text("library.create")) { Task { await model.chooseNewLibrary() } }
                    }
                }
                .accessibilityIdentifier("library.formalDeclined")
            } else if model.snapshot == nil && (model.isLoading || model.errorMessage == nil) {
                ProgressView(L10n.text("library.loading"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.snapshot == nil {
                startupFailure
            } else {
                VStack(spacing: 0) {
                    if let message = model.errorMessage {
                        WorkspaceErrorBanner(message: message, dismiss: model.dismissWorkspaceError)
                    }
                    AtlasPageScope(immersive: model.selection == .outings) { destinationContent.id(model.selection ?? .dashboard) }
                        // Home / End and ⌘↑ / ⌘↓: top and bottom of the page. Not over the viewer or the desk, nor on the
                        // map, whose ⌘↑ goes up a level.
                        .background { ScrollEdgeKeys(outings: model.outingsModel, viewing: model.isViewingPhoto, onOutings: model.selection == .outings) }
                }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
        }
    }

    private var shellTitle: String {
        model.setup != nil ? L("初次设置") : model.isPhotoImmersive ? L("照片") : (model.selection ?? .dashboard).page.title
    }

    /// Under the viewer, whose inspector takes room beside it, the wall stays as wide as it was: laid out twice, it came back some rows off.
    /// A species' page too: it came back a size smaller for a moment, and the atlas under it somewhere else.
    private struct KeepsItsWidth: ViewModifier {
        let isCovered: Bool
        @State private var width: CGFloat?
        func body(content: Content) -> some View {
            Color.clear.overlay(alignment: .topLeading) { content.frame(width: isCovered ? width : nil) }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !isCovered { width = $0 } }
        }
    }
    /// On a species' page the photo grows out of the cover; from everywhere else the viewer is there at once.
    @ViewBuilder private var viewer: some View {
        if model.selection == .species { PhotoViewer().modifier(ComesWithFlight(flight: model.speciesPage.flight)) } else { PhotoViewer() }
    }
    @ViewBuilder private var inspectorContent: some View {
        if model.isViewingPhoto {
            PhotoViewerInspector()
        } else if model.selection == .inbox && model.inboxTask?.isPhotoTask == true {
            // The works to identify are named here: suggestions, the day's checklist and a search, beside the works.
            OrganizeIdentifyPane()
        } else {
            AtlasInspectorEmpty(icon: "cursorarrow", title: L("未选择项目"), message: L("选择项目以查看详细信息"))
        }
    }

    @ViewBuilder private var destinationContent: some View {
        switch model.selection ?? .dashboard {
        case .dashboard: DashboardView()
        case .photos: PhotoLibraryView()
        case .imports: AddPage()
        case .species: SpeciesLibraryView()
        case .statistics: StatisticsView()
        case .inbox: AddPage()
        case .outings: OutingsView()
        }
    }

    private var startupFailure: some View {
        VStack(spacing: 0) {
            AtlasIcon(symbol: "books.vertical", size: 36).foregroundStyle(AtlasStyle.Palette.faint).padding(.bottom, 14)
            Text(L10n.text("library.openFailed")).font(AtlasStyle.Scale.section)
            Text(L10n.text("library.failureAdvice")).font(AtlasStyle.Scale.body)
                .foregroundStyle(AtlasStyle.Palette.soft).multilineTextAlignment(.center).padding(.top, 6)
            if let error = model.errorMessage {
                Text(error).font(AtlasStyle.Scale.supporting).textSelection(.enabled).multilineTextAlignment(.center)
                    .foregroundStyle(AtlasStyle.Palette.soft).frame(maxWidth: 480).padding(.top, 10)
            }
            HStack(spacing: 10) {
                Button(L10n.text("action.retry")) { Task { await model.loadIfNeeded() } }.buttonStyle(AtlasTintedButtonStyle(role: .main, symbol: "arrow.clockwise"))
                Button(L10n.text("library.open")) { Task { await model.chooseExistingLibrary() } }.buttonStyle(AtlasTintedButtonStyle(symbol: "folder"))
                Button(L10n.text("library.create")) { Task { await model.chooseNewLibrary() } }.buttonStyle(AtlasTintedButtonStyle(symbol: "plus"))
                Button(L("从备份恢复…")) { toolbarPresentation.showSettings(for: model, at: .library) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.uturn.backward"))
                    .accessibilityIdentifier("library.restore")
            }
            .padding(.top, 18)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG && SHELL_LAYOUT_VALIDATION
import AppKit

/// Read-only geometry evidence for opt-in local window-layout validation builds.
private struct AppShellGeometryProbe: NSViewRepresentable {
    let page: String
    let inspector: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        guard let directory = ProcessInfo.processInfo.environment["LINNET_SHELL_GEOMETRY_PATH"] else { return }
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            window.layoutIfNeeded()
            func rect(_ value: NSRect) -> [CGFloat] { [value.minX, value.minY, value.width, value.height] }
            func button(_ type: NSWindow.ButtonType) -> [CGFloat] {
                guard let button = window.standardWindowButton(type) else { return [] }
                let bounds = button.convert(button.bounds, to: nil)
                return [bounds.midX, window.frame.height - bounds.midY]
            }
            let appearance = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])?.rawValue ?? "unknown"
            let geometry: [String: Any] = [
                "page": page, "inspector": inspector, "appearance": appearance,
                "windowFrame": rect(window.frame), "contentLayoutRect": rect(window.contentLayoutRect),
                "toolbarStyle": window.toolbarStyle.rawValue, "toolbarPresent": window.toolbar != nil,
                "close": button(.closeButton), "minimize": button(.miniaturizeButton), "zoom": button(.zoomButton),
                "fullScreen": window.styleMask.contains(.fullScreen)
            ]
            let name = "\(page)-\(appearance)-\(Int(window.frame.width))x\(Int(window.frame.height))-\(inspector)-\(window.styleMask.contains(.fullScreen)).json"
            if let data = try? JSONSerialization.data(withJSONObject: geometry, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name), options: .atomic)
            }
        }
    }
}
#endif

/// On the dark appearance the settings sheet and the dimmed page behind it are nearly one grey: a hairline marks its edge.
private struct AtlasSheetEdge: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius).strokeBorder(Color.white.opacity(scheme == .dark ? (contrast == .increased ? 0.3 : 0.12) : 0), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}
