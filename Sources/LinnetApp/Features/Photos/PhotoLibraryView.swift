import AppKit
import LinnetCore
import SwiftUI

struct PhotoLibraryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasPageInset) private var pageInset
    @Environment(\.atlasContentMaxWidth) private var contentLimit
    @Environment(\.undoManager) private var undoManager
    @State private var showsAssociation = false
    /// The member's outings, followed here: the outings list is its own object, and the wall did not redraw when it was
    /// read again, so the days stayed without their outings until something else changed.
    @State private var outings: [Outing] = []
    @State private var showsObservationAssociation = false
    @State private var gridFocusRequest = UUID()
    /// Not observed here: a name arriving redraws its square (`NamedPhotoCell`), not the whole wall.
    @State private var names = PhotoNameCache()
    @AppStorage(PhotoWallSize.key) private var wallSize = 1
    @FocusState private var timelineFocused: Bool
    /// Where each day's header sits in the wall, to tell which days are on screen; a reference, so the headers moving
    /// on every frame of a scroll redraw only the index beside the wall, and only when the days on screen change.
    @State private var wallDays = WallDays()
    /// Where each built square sits on the wall, kept out of view state (a class) so scrolling redraws nothing; read only on
    /// leaving the page, to remember the photo at its top-left.
    @State private var squarePlaces = SquarePlaces()
    /// Hides the wall while it finds its way back to where it was left, so the steps are not seen.
    @State private var veil = WallVeil()
    /// The wall's AppKit scroll view, scrolled directly to go back: a SwiftUI scroll to a photo stays the wall's target
    /// and is done again later (when the keys move to another page), which took the wall back there as it was left.
    @State private var scroller = WallScroller()
    /// Set by the arrow keys so only they, not clicks, scroll the wall to the chosen photo.
    @State private var keyboardMoved = false
    @State private var wallHeight: CGFloat = 600
    @State private var wallWidth: CGFloat = 1000
    /// Whether the wall has had its real size yet (until then it is laid out at the stand-in size above).
    @State private var wallMeasured = false
    /// How far the wall has stepped aside, so that a photo at its right is not under the inspector.
    @State private var aside = WallAside()
    @State private var follow = WallFollow()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The photo to return to once the wall is measured.
    @State private var pendingReturn: SquarePlaces.Key?

    var isInbox = false

    var body: some View {
        VStack(spacing: 0) {
            // The works wall carries its own numbers and its inspector holds what a photo needs, so no bar is inserted
            // over it on selection (the page would jump); the bar stays for the inbox and an import batch.
            if isInbox {
                inboxTitle
                // Where these works come from: the member's works folder, and when it was last looked through.
                WorksFolderBar().padding(.horizontal, pageInset).padding(.bottom, 12)
            } else if model.photoImportPaths != nil { photoToolbar }
            if let error = (isInbox ? nil : model.photoBrowseError) ?? model.photoError { Text(error).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.red).padding(.horizontal, pageInset) }
            if let feedback = model.photoFeedback {
                HStack {
                    Label(feedback, atlasIcon: "checkmark.circle").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    if model.photoAssociationCanUndo { Button(L("撤销")) { undoManager?.undo() }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.uturn.backward")) }
                    Spacer()
                    AtlasCloseButton(title: L("关闭提示")) { model.photoFeedback = nil }
                }.padding(.horizontal, pageInset).padding(.top, isInbox || model.photoImportPaths != nil ? 0 : 12).padding(.bottom, 10)
            }
            if model.activePhotos.isEmpty && (isInbox ? model.isBrowsingInbox : model.isBrowsingPhotos) {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.activePhotos.isEmpty { emptyState }
            else { gallery }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("page.photos")
        .onAppear {
            // The works wall has no filter panel any more; filters left from before would hide photos with no way back.
            if !isInbox, model.hasPhotoFilters { model.clearPhotoFilters() }
            // Several are chosen only to be dragged out; back on the works wall it is the one looked at last.
            if !isInbox, model.activeSelectedPhotoIDs.count > 1, let id = model.activeSelectedPhotoID { model.selectPhoto(id, extending: false, range: false) }
        }

        .onChange(of: showsAssociation) { _, shown in if !shown { gridFocusRequest = UUID() } }
        .onChange(of: showsObservationAssociation) { _, shown in if !shown { gridFocusRequest = UUID() } }
        // On 整理 the page itself takes drops (a CSV or works), so the grid does not claim them.
        .modifier(PhotoWallDrop(enabled: !isInbox))
    }

    /// 整理's works under the title row its other pages use: the title, a line of what it holds and what to do, the scope
    /// (when only one import's works are shown) on the right; 20 above, 16 before the grid.
    private var inboxTitle: some View {
        let total = model.activePhotoTotal, selected = model.activeSelectedPhotoIDs.count
        // Before the works are read the count is not known: "读取中…", not "0 张".
        // With no works at all the page's middle says so, and the title stays the one picked in the left column.
        let none = model.isEmpty(.photos), subtitle = none ? "" : model.isBrowsingInbox && total == 0 ? L("正在读取…") : selected > 0 && !model.showsRecentWorks ? L("已选 \(selected) / \(total) 张") : L("\(total) 张")
        return ImportTitleRow(title: model.showsRecentWorks && !none ? L("最近的成片") : L("待鉴定成片"), subtitle: subtitle) {
            // With photos still to come the page's middle says so, and the line under the title.
            if model.isBrowsingInbox, !model.activePhotos.isEmpty { ProgressView().controlSize(.small) }
            if model.inboxPhotoScope != nil {
                AtlasStatusChip(model.inboxScopeName, tone: .neutral)
                Button(L("查看全部")) { model.inboxPhotoScope = nil; Task { await model.reloadInbox() } }.buttonStyle(AtlasButtonStyle(kind: .secondary))
            }
        }
        .padding(.horizontal, pageInset).padding(.top, 20)
        .modifier(LetsGoOfPhotos(action: letGoOfPhotos))
    }
    /// A click on the blank of 整理's photo column lets go of the choice, as one between the squares does (the grid
    /// itself sees those); the title above and the strip under the grid are SwiftUI's, so they say it themselves.
    private func letGoOfPhotos() { model.clearPhotoSelection(); gridFocusRequest = UUID() }

    private var photoToolbar: some View {
        HStack(spacing: 12) {
            photoScopeTitle
            Spacer(minLength: 8)
            // On 整理 the species bar under the grid does the identifying; the size is the toolbar's, as on the works wall.
            if !isInbox {
                HStack(spacing: 2) { selectionTools }.labelStyle(.iconOnly)
                    .disabled(model.activePhotoSelectionIsUpdating || model.activeSelectedPhotoIDs.count > 500)
            }
        }
        .buttonStyle(AtlasButtonStyle(kind: .toolbar)).controlSize(.small)
        .atlasContentHeader()
    }
    @ViewBuilder private var photoScopeTitle: some View {
        Text(model.activeSelectedPhotoIDs.isEmpty ? L("\(model.activePhotoTotal) 张照片") : L("已选 \(model.activeSelectedPhotoIDs.count) / \(model.activePhotoTotal) 张")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
        if (isInbox ? model.isBrowsingInbox : model.isBrowsingPhotos) { ProgressView().controlSize(.small) }
        if !isInbox, model.photoImportPaths != nil { Text(model.photoPathsTitle ?? L("导入批次")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
        if !isInbox, model.hasPhotoFilters {
            Button(L("清除筛选")) { model.clearPhotoFilters() }.buttonStyle(AtlasTintedButtonStyle())
        }
    }
    @ViewBuilder private var selectionTools: some View {
        if !model.activeSelectedPhotoIDs.isEmpty {
            AtlasButton(L("指定物种"), atlasIcon: "leaf") { showsAssociation.toggle() }
                .atlasFloatingMenu(isPresented: $showsAssociation, width: 390) {
                    PhotoAssociationPicker(onClose: { showsAssociation = false }, inheritedUndoManager: undoManager).environmentObject(model)
                }
                .keyboardShortcut("l", modifiers: [.command, .shift]).atlasTooltipText(L("指定物种 · ⇧⌘L")).accessibilityLabel(L("指定物种")).accessibilityIdentifier("photos.associate")
            AtlasButton(L("关联观察记录"), atlasIcon: "binoculars") { showsObservationAssociation.toggle() }
                .atlasFloatingMenu(isPresented: $showsObservationAssociation, width: 440) {
                    PhotoObservationPicker(onClose: { showsObservationAssociation = false }, inheritedUndoManager: undoManager).environmentObject(model)
                }
                .disabled(selectionIncludesReference).atlasTooltipText(selectionIncludesReference ? L("外部参考图片不能关联观察记录") : L("关联观察记录"))
                .accessibilityLabel(L("关联观察记录")).accessibilityIdentifier("photos.associateObservation")
            Menu {
                Button(L("编辑所选…")) { Task { await model.editSelectedPhotos() } }
                Button(L("切换精选")) { applyQuickCommand(.toggleFeatured) }
                Menu(L("星级")) {
                    Button(L("清除星级 · 0")) { applyQuickCommand(.rating(nil)) }
                    ForEach(1...5, id: \.self) { stars in Button(L("\(stars) 星 · \(stars)")) { applyQuickCommand(.rating(Int64(stars))) } }
                }
                Button(L("取消选择")) { model.clearPhotoSelection() }
            } label: { Label(L("更多操作"), atlasIcon: "ellipsis.circle").atlasMenuLabel() }
                .atlasMenuControl(L("更多照片操作")).fixedSize()
        }
    }

    @ViewBuilder private var gallery: some View {
        if isInbox { inboxGrid } else { timeline }
    }
    /// The toolbar's small / medium / large is the grid's nine, seven or five a row; a pinch moves between the same three.
    private var wallZoom: Binding<Double> {
        Binding(get: { Double(wallSize) }, set: { wallSize = Int(PhotoGridDensity.snapped(min(2, $0))) })
    }
    private var inboxGrid: some View {
        VStack(spacing: 0) {
            NativePhotoGrid(photos: model.activePhotos, zoomPosition: wallZoom, selectedIDs: model.activeSelectedPhotoIDs, focusedID: model.activeSelectedPhotoID, mode: .square, horizontalInset: pageInset, focusRequest: gridFocusRequest,
                isActive: { model.selection == (isInbox ? .inbox : .photos) && !model.isPhotoImmersive },
                anchorID: $model.activePhotoScrollAnchorID,
                content: { photo, size in AnyView(photoCell(photo, size: size).environmentObject(model)) },
                keyAction: { key, characters, modifiers, columns in galleryKey(key, characters: characters, modifiers: modifiers, columns: columns) },
                selectionAction: { ids, focused in model.selectPhotoIDs(ids, focused: focused) })
            morePhotos.frame(maxWidth: .infinity).modifier(LetsGoOfPhotos(action: letGoOfPhotos))
        }
    }
    // MARK: The works wall

    /// Newest first: a light title per month, then one section per day headed by its outing (pinned while its photos
    /// scroll by), and the photos in a dense square grid. An index of days on the left once there are a few.
    private var timeline: some View {
        var months = PhotoTimeline.months(model.activePhotos, outings: outings, oldestFirst: !isInbox && model.photoWallOldestFirst)
#if DEBUG
        if PhotoTimeline.demoEnabled { months = PhotoTimeline.demo(from: model.activePhotos) }
#endif
        // The wall's own width: the page, held to the content limit, less its sides.
        let sideGap = max(0, (wallWidth - AtlasPageMetrics.contentWidth(wallWidth, limit: contentLimit)) / 2)
        let order = months.flatMap { $0.days.map(\.id) }
        let firstDays = Set(months.compactMap { $0.days.first?.id })
        let _ = wallDays.layout(order: order, height: wallHeight)
        let indexDays = indexDays(months), indexed = indexDays.count >= PhotoTimeline.indexDays
        // The index takes the first 36 points from the panel's edge; on a narrow window the
        // wall steps in that far so the lines never sit on the photos (on a wide one the centring already leaves the room).
        let leading = indexed ? max(pageInset, 36 - sideGap) : pageInset
        let columns = PhotoTimeline.columns(size: wallSize, width: AtlasPageMetrics.contentWidth(wallWidth, limit: contentLimit) - leading - pageInset)
        let _ = squarePlaces.side = (AtlasPageMetrics.contentWidth(wallWidth, limit: contentLimit) - leading - pageInset - 4 * CGFloat(columns - 1)) / CGFloat(max(1, columns))
        return ScrollViewReader { proxy in
            ZStack(alignment: .leading) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        // Spacing carries the levels, no rules: the page's numbers stand apart (40), a month title sits close to its
                        // first day (12), days are 30 apart and months further (44).
                        timelineNumbers(months).padding(.bottom, 40)
                        // One flat list of month titles and day sections, so the year scale can scroll to a day that
                        // has not been built yet (a lazy stack only finds rows by the identity of its own ForEach).
                        ForEach(PhotoWallItem.items(months)) { item in
                            switch item {
                            case let .month(month):
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(PhotoTimeline.monthTitle(month.id)).font(AtlasStyle.Scale.date)
                                    Text(L("\(month.count) 张") + (month.outingCount > 0 ? L(" · \(month.outingCount) 次出行") : "")).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                                }
                                .padding(.top, month.id == months.first?.id ? 0 : 44).padding(.bottom, 4)
                            case let .day(day):
                                Section {
                                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
                                        ForEach(day.photos) { photo in
                                            timelineCell(photo).id(photo.id)
                                                .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named("photos.wall")).origin } action: { squarePlaces.points[SquarePlaces.Key(day: day.id, photo: photo.id)] = $0 }
                                                .onDisappear { squarePlaces.points[SquarePlaces.Key(day: day.id, photo: photo.id)] = nil }
                                        }
                                    }
                                } header: {
                                    timelineHeader(day, first: firstDays.contains(day.id))
                                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("photos.wall")).minY } action: { wallDays.place(day.id, $0) }
                                        // A header the lazy wall lets go of is no longer on screen; keeping its last place
                                        // would leave that day lit in the index after a jump.
                                        .onDisappear { wallDays.place(day.id, nil) }
                                }
                            }
                        }
                        if model.hasMorePhotos {
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(20)
                                .onAppear { Task { await model.reloadPhotoLibrary(loadMore: true) } }
                        }
                    }
                    .padding(.leading, leading).padding(.trailing, pageInset).padding(.vertical, 24)
                    .background(WallScrollerProbe(scroller: scroller))
                    .background { if !isInbox { WallDragOut(model: model, places: squarePlaces, scroller: scroller) } }
                    // Held to the same width as other pages and centred; the blank either side still belongs to the wall.
                    .frame(maxWidth: contentLimit ?? .infinity)
                    // A click on the blank between and below the photos lets go of the selection.
                    .frame(maxWidth: .infinity, minHeight: wallHeight, alignment: .top)
                    // All of it that is not a photo or a button, words and the rows they stand in too: behind everything, those rows (which
                    // cover the photos that pass under them) kept the clicks to themselves.
                    .contentShape(.rect)
                    .onTapGesture {
                        // The second click of a double-click, the wall having stepped aside under it.
                        if !isInbox, (NSApp.currentEvent?.clickCount ?? 1) >= 2, let chosen = model.activeSelectedPhotoID { model.openPhotoBrowser(chosen); return }
                        model.clearPhotoSelection(); timelineFocused = true
                    }
                }
                .coordinateSpace(name: "photos.wall")
                .modifier(WallVeilHiding(veil: veil))
                .onGeometryChange(for: CGSize.self) { $0.size } action: {
                    wallHeight = $0.height; wallWidth = $0.width
                    if !wallMeasured { wallMeasured = true; DispatchQueue.main.async { settle() } }
                }
                .modifier(WallStepsAside(aside: aside))
                .background { if !isInbox, model.photoDrawerIsOut { WallSideways(aside: aside, scroller: scroller, still: reduceMotion, most: { mostAside }) } }
                // The index sits at the page's left edge (the wall keeps the same edge as every other page), clear of
                // the scroll bar on the right.
                if indexed {
                    WallDayTicks(days: wallDays, index: indexDays) { entry in Task { await show(entry, first: entry.days[0] == indexDays.first, proxy) } }
                        // A fixed step in from the panel's left edge (next to the sidebar), whatever the
                        // window's width; on a wide window the centred wall moves away from it.
                        .frame(width: 30).padding(.leading, 10).padding(.vertical, 24).modifier(WallStepsAside(aside: aside, hides: true))
                }
            }
            .focusable().focused($timelineFocused).focusEffectDisabled()
            // The wall is first laid out at a stand-in size and gets its real one a moment later, which changes its
            // columns and so where every photo sits: it returns to its place, and takes the keys, only once measured
            // (done before, the place was found at the stand-in size and lost when the real one came).
            .onAppear {
                // 整理's wall keeps its place through its page's memory and takes the keys at once.
                guard !isInbox else { takeKeys(); return }
                veil.hidden = true
                if let anchor = model.photoWallAnchor, months.flatMap(\.days).contains(where: { $0.id == anchor.day }) { pendingReturn = anchor }
                if wallMeasured { settle() }
            }
            .onDisappear {
                // The photo highest on screen (then leftmost) among those still at least partly in view, and how far its top
                // was from the wall's top edge.
                guard !isInbox else { return }
                let side = max(40, squarePlaces.side)
                let top = squarePlaces.points.filter { $0.value.y > -side + 1 }.min { ($0.value.y, $0.value.x) < ($1.value.y, $1.value.x) }
                model.photoWallAnchor = top?.key
                model.photoWallAnchorOffset = -(top?.value.y ?? 0)
                model.photoWallScrolled = scroller.offset
            }
            .onKeyPress { press in
                let handled = wallKey(press.key, characters: press.characters, modifiers: press.modifiers, months: months, columns: columns)
                if handled, [.leftArrow, .rightArrow, .upArrow, .downArrow].contains(press.key) { keyboardMoved = true }
                return handled ? .handled : .ignored
            }
            // In the other order the wall starts again from its top (the toolbar's sort, or 清除 on the page).
            .onChange(of: model.photoWallOldestFirst) { _, _ in if !isInbox { scroller.scroll(to: 0) } }
            .onChange(of: isInbox ? nil : model.photoDrawerIsOut ? model.selectedPhotoID : nil) { _, id in stepAside(for: id) }
            .onChange(of: model.activeSelectedPhotoID) { old, id in
                guard keyboardMoved, let id else { return }
                keyboardMoved = false
                if isInbox { proxy.scrollTo(id) } else { bring(id, after: old) }
            }
            // Back from the viewer: the last photo looked at is brought into view and the wall takes the keys again.
            .onChange(of: model.photoRevealRequest) { _, id in
                guard let id else { return }
                model.photoRevealRequest = nil; proxy.scrollTo(id); timelineFocused = true
            }
            // The member's own outings: read again when another member was picked elsewhere (整理's member menu does not
            // open 出行), or every day would say it had no outing.
            .onReceive(model.outingsModel.$outings) { outings = $0 }
            .task(id: "\(model.snapshot?.manifest.libraryID.uuidString ?? "")|\(model.selectedPersonID?.uuidString ?? "")") {
                let outings = model.outingsModel
                if outings.outings.isEmpty || outings.loadedPerson != model.selectedPersonID { await outings.load(model, detail: false) }
            }
        }
    }
    /// How far the wall can step aside: until its last column stands clear of the inspector.
    private var mostAside: CGFloat {
        let sides = max(0, (wallWidth - AtlasPageMetrics.contentWidth(wallWidth, limit: contentLimit)) / 2)
        return max(0, PhotoInspectorDrawer.width + 16 - pageInset - sides)
    }
    /// Only as far as it takes, together with the inspector, and back when that goes.
    private func stepAside(for id: UUID?) {
        var step: CGFloat = 0
        if let id {
            guard let x = squarePlaces.points.first(where: { $0.key.photo == id })?.value.x else { return }
            let room = wallWidth - PhotoInspectorDrawer.width - 16, side = squarePlaces.side
            step = aside.aim
            if x + side - step > room { step = x + side - room }
            if x - step < 16 { step = max(0, x - 16) }
        }
        guard abs(step - aside.aim) > 0.5 else { return }
        aside.go(to: step, still: reduceMotion)
    }
    /// The photo an arrow key went to, brought wholly into view: under the day's title that stays at the top, above the foot. A lazy wall does
    /// not know a photo it has not built (asked to scroll to one it did nothing, and the choice went on out of sight), so the wall sets off that
    /// way and learns on the way where it is.
    private func bring(_ id: UUID, after last: UUID?) {
        let title: CGFloat = 66, foot: CGFloat = 16, order = model.activePhotos.map(\.id)
        let isBelow = (order.firstIndex(of: id) ?? 0) > (last.flatMap(order.firstIndex) ?? 0)
        follow.go(scroller, still: reduceMotion) {
            guard model.activeSelectedPhotoID == id else { return nil }
            let side = squarePlaces.side
            guard let y = squarePlaces.points.first(where: { $0.key.photo == id })?.value.y else { return (side + 4) * (isBelow ? 2 : -2) }
            if model.photoDrawerIsOut { stepAside(for: id) }
            return y < title ? y - title : max(0, y + side - wallHeight + foot)
        }
    }
    /// The days the index stands for: all that match, read or not; those on the wall while it shows a list of its own.
    private func indexDays(_ months: [PhotoTimelineMonth]) -> [PhotoIndexDay] {
#if DEBUG
        if PhotoTimeline.demoEnabled { return PhotoIndexDay.read(months) }
#endif
        guard !isInbox, let counts = model.photoDays else { return PhotoIndexDay.read(months) }
        return PhotoIndexDay.ordered(counts, outings: outings, oldestFirst: model.photoWallOldestFirst)
    }
    /// To where a line of the index begins, read first when the wall does not reach it yet. A lazy wall only guesses how
    /// long what it has not built is, so it is asked again once it is there.
    private func show(_ entry: PhotoIndexEntry, first: Bool, _ proxy: ScrollViewProxy) async {
        // The first line begins with the page's own numbers.
        guard !first else { scroller.scroll(to: 0); return }
        guard await model.readPhotoWall(to: entry.reach) else { return }
        for pause in [0, 60, 120] {
            if pause > 0 { try? await Task.sleep(for: .milliseconds(pause)) } else { await Task.yield() }
            proxy.scrollTo(entry.target, anchor: .top)
        }
    }
    /// Once the wall has its real size: the keys, then back to the photo that was at its top-left when the page was left,
    /// hidden until it is there so neither the steps nor the settling show as a jump. Only the works wall of 照片: 整理's
    /// wall is the same view and keeps its own place (its page remembers it).
    private func settle() {
        guard !isInbox else { return }
        takeKeys()
        guard let anchor = pendingReturn else { veil.hidden = false; return }
        pendingReturn = nil
        DispatchQueue.main.async { goBack(to: anchor, attempt: 0) }
    }
    /// Takes the keyboard for the arrow keys, but never from someone typing a search: a search that went from no results
    /// to some brought the wall back mid-word and the next letters were lost.
    private func takeKeys() { if !(NSApp.keyWindow?.firstResponder is NSTextView) { timelineFocused = true } }
    /// Back to where the wall was scrolled, then the anchor photo moved by what is left until it sits where it sat (the
    /// columns differ when the window's width changed; a lazy wall's estimated length settles as it builds). The photo
    /// goes back to where it sat, not to the top edge: above it when part of its row was scrolled past, below it when the
    /// page's numbers or a title were above it.
    private func goBack(to anchor: SquarePlaces.Key, attempt: Int) {
        let top = -model.photoWallAnchorOffset
        if let landed = squarePlaces.points[anchor]?.y {
            let left = landed - top
            if abs(left) <= 1 || attempt >= 12 { veil.hidden = false; return }
            scroller.scroll(by: left)
        } else if attempt >= 12 { veil.hidden = false; return }
        else { scroller.scroll(to: model.photoWallScrolled) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { goBack(to: anchor, attempt: attempt + 1) }
    }
    /// The wall's own numbers: works, outings among them, and species with a finished photo (not those with an original only,
    /// which are on the atlas but not on this wall).
    private func timelineNumbers(_ months: [PhotoTimelineMonth]) -> some View {
        // Of every photo that matches, not only of the pages loaded so far.
        let outings = isInbox ? months.reduce(0) { $0 + $1.outingCount } : model.photoDays.map { days in self.outings.filter { days[$0.date] != nil }.listCount } ?? months.reduce(0) { $0 + $1.outingCount }
        let browser = model.personalLifeDex, species = browser.worksCount(browser.cards)
        return HStack(alignment: .firstTextBaseline, spacing: 22) {
            timelineMetric(model.activePhotoTotal, L("张成片", as: model.activePhotoTotal == 1 ? "one" : nil))
            if outings > 0 { timelineMetric(outings, L("次出行", as: outings == 1 ? "one" : nil)) }
            if !model.hasPhotoFilters && model.photoFilter.search.isEmpty && species > 0 { timelineMetric(species, L("种")) }
            let words = PhotoSearch.split(model.photoFilter.search)
            // The search (整理's wall has none); the order shows only on its toolbar button.
            if !isInbox, !words.isEmpty {
                AtlasRefineNote(words: words, only: model.photoOnlySpecies == nil ? nil : model.photoFilter.search.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    model.photoFilter.search = ""
                }
            }
            if model.isBrowsingPhotos { ProgressView().controlSize(.small) }
        }
    }
    private func timelineMetric(_ value: Int, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value.grouped).font(AtlasStyle.Scale.metric).monospacedDigit()
            Text(unit).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
        }
    }
    /// "11月19日 · 周四 · 上野恩賜公園  31 张 … 打开出行 →"; a day with no outing says so. No species count: the outing's
    /// checklist is not what the photos show, and next to their number it read as theirs.
    private func timelineHeader(_ day: PhotoTimelineDay, first: Bool) -> some View {
        let places = day.places
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            // "10月20日 · 周二 · 上野恩賜公園": date, weekday and place in one line, split by dots.
            // The day in Chinese, each place in its own language (a Japanese place keeps its Japanese glyphs).
            Text.run([Text(PhotoTimeline.dayTitle(day.id))] + places.map { AtlasTypesetting.text($0) }, separator: " · ")
                .font(AtlasStyle.Scale.cardTitle.weight(.semibold)).lineLimit(1)
            if places.isEmpty {
                Text(L("没有出行记录 · \(day.photos.count) 张")).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            } else {
                Text(L("\(day.photos.count) 张")).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            }
            Spacer(minLength: 8)
            if day.outings.count == 1, let outing = day.outings.first {
                Button(L("打开出行")) { open(outing) }
                    .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).disabled(model.holdsPageActions)
            } else if day.outings.count > 1 {
                // Several outings that day: choose one, earliest first, rather than being sent to whichever is listed first.
                Menu { outingChoices(OutingsModel.earliestFirst(day.outings)) } label: { Text(L("打开出行")).atlasMenuLabel() }
                    .menuStyle(.button).menuIndicator(.hidden)
                    .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).fixedSize()
                    .disabled(model.holdsPageActions).accessibilityLabel(L("打开出行"))
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        // A little more room above each day than below it, so the header reads with its own photos; the first day of a
        // month sits close under the month's title.
        .padding(.top, first ? 12 : 30).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AtlasStyle.Palette.content)
    }
    private func timelineCell(_ photo: Photo) -> some View {
        NamedPhotoCell(names: names, photo: photo, selected: model.activeSelectedPhotoIDs.contains(photo.id),
                          hover: { if $0 { names.request(photo.id, model: model) } },
                          select: {
                              // The second click of a double-click opens the photo the first one chose: that first click may
                              // have brought the inspector up and moved the photos, so the second can land on a neighbour.
                              // ⌘ and ⇧ add to the choice, to be dragged out together (`WallDragOut`); that is all several are for here.
                              let modifiers = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags, adds = modifiers.contains(.command), spans = modifiers.contains(.shift)
                              if !adds, !spans, (NSApp.currentEvent?.clickCount ?? 1) >= 2, let chosen = model.activeSelectedPhotoID { model.openPhotoBrowser(chosen); return }
                              model.selectPhoto(photo.id, extending: adds, range: spans); timelineFocused = true
                          },
                          open: { model.openPhotoBrowser(photo.id) }) { wallActions(photo) }
    }

    /// The works wall's keys. Each day is a grid of its own, so up and down go by where the squares sit
    /// (`PhotoTimeline.neighbor`), not a row's length through one long list (that slid sideways wherever a day ended in a
    /// short row). With nothing chosen, an arrow chooses the photo at the top left of what is on screen.
    private func wallKey(_ key: KeyEquivalent, characters: String, modifiers: EventModifiers, months: [PhotoTimelineMonth], columns: Int) -> Bool {
        guard [.leftArrow, .rightArrow, .upArrow, .downArrow].contains(key) else { return galleryKey(key, characters: characters, modifiers: modifiers, columns: columns) }
        let days = months.flatMap { $0.days.map { $0.photos.map(\.id) } }
        guard let first = days.first(where: { !$0.isEmpty })?.first else { return false }
        let next: UUID
        if let current = model.activeSelectedPhotoID, days.contains(where: { $0.contains(current) }) {
            next = PhotoTimeline.neighbor(of: current, in: days, columns: columns, key: key)
        } else {
            let side = max(40, squarePlaces.side)
            next = squarePlaces.points.filter { $0.value.y > -side + 1 }.min { ($0.value.y, $0.value.x) < ($1.value.y, $1.value.x) }?.key.photo ?? first
        }
        model.selectPhoto(next, extending: false, range: false); return true
    }

    private func galleryKey(_ key: KeyEquivalent, characters: String, modifiers: EventModifiers, columns: Int) -> Bool {
        if isInbox, modifiers.contains(.command), characters.lowercased() == "a" { Task { await model.selectAllFilteredPhotos() }; return true }
        if key == .space || key == .return { if let id = model.activeSelectedPhotoID { model.openPhotoBrowser(id); return true }; return false }
        if key == .escape { model.clearPhotoSelection(); return true }
        let offset: Int
        switch key { case .leftArrow: offset = -1; case .rightArrow: offset = 1; case .upArrow: offset = -columns; case .downArrow: offset = columns; default: return false }
        guard !model.activePhotos.isEmpty else { return false }
        let current = model.activePhotos.firstIndex { $0.id == model.activeSelectedPhotoID } ?? (offset > 0 ? -1 : 0)
        let next = min(max(current + offset, 0), model.activePhotos.count - 1)
        model.selectPhoto(model.activePhotos[next].id, extending: false, range: isInbox && modifiers.contains(.shift)); return true
    }

    /// The works wall's own square (corners 4, a light edge and a little brightness under the pointer, a thick blue
    /// ring when chosen); here ⌘ and ⇧ add to the choice, and the latest works carry their species at the foot.
    private func photoCell(_ photo: Photo, size: CGSize) -> some View {
        PhotoTimelineCell(photo: photo, selected: model.activeSelectedPhotoIDs.contains(photo.id), name: nil, hover: { _ in },
                          select: {
                              if (NSApp.currentEvent?.clickCount ?? 1) >= 2, let chosen = model.activeSelectedPhotoID { model.openPhotoBrowser(chosen); return }
                              let modifiers = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                              model.selectPhoto(photo.id, extending: modifiers.contains(.command), range: modifiers.contains(.shift)); gridFocusRequest = UUID()
                          },
                          open: { model.openPhotoBrowser(photo.id) }, captioned: model.organizeSpeciesNames[photo.id]) { photoActions(photo) }
            .overlay(alignment: .bottomLeading) { if let name = model.organizeSpeciesNames[photo.id] { SpeciesCaption(name: name).allowsHitTesting(false) } }
            .accessibilityLabel(PhotoSpokenName.text(photo, name: model.organizeSpeciesNames[photo.id].flatMap { $0.isEmpty ? nil : $0 }
                ?? (model.inboxTask == .unidentifiedPhotos ? L("未鉴定") : nil)))
            .accessibilityIdentifier("photo." + photo.id.uuidString)
            .accessibilityValue(model.activeSelectedPhotoIDs.contains(photo.id) ? L("已选择") : L("未选择"))
    }

    private func open(_ outing: Outing) { model.outingRequest = .outing(outing.id); model.navigate(to: .outings) }
    /// One item per outing: "上野恩賜公園 · 08:00–10:30".
    @ViewBuilder private func outingChoices(_ list: [Outing]) -> some View {
        ForEach(list) { outing in
            Button { open(outing) } label: {
                Text.run([AtlasTypesetting.text(locationNameParts(outing.placeName).primary, region: outing.regionCode), OutingText.time(outing).map { Text($0) }].compactMap { $0 }, separator: " · ")
            }
        }
    }
    /// The works wall's right-click menu: look at it, go to its outing, edit it, find it in Finder.
    @ViewBuilder private func wallActions(_ photo: Photo) -> some View {
        Button(L("查看大图")) { model.openPhotoBrowser(photo.id) }
        switch model.outingsModel.outing(of: photo) {
        case .one(let outing): Button(L("打开本次出行")) { open(outing) }
        case .several(let list): Menu(L("打开出行")) { outingChoices(list) }
        case .none: EmptyView()
        }
        Button(L("编辑照片…")) { Task { await model.editSelectedPhotos(ids: [photo.id]) } }.disabled(model.isBusy)
        Divider()
        Button(L("在 Finder 中显示")) { Task { await model.revealPhoto(photo.id) } }
    }
    /// 整理's right-click menu: look at it, mark it as not a bird, edit it, find it in Finder. Species go in the bar under the grid.
    @ViewBuilder private func photoActions(_ photo: Photo) -> some View {
        Button(L("查看大图")) { model.openPhotoBrowser(photo.id) }
        Button(L("标为非鸟类")) { Task { await model.markPhotosNonBird(actionIDs(for: photo), undoManager: undoManager) } }.disabled(model.isBusy)
        // Which photos is asked when it is pressed: the menu is made with the square, before others are added to the choice.
        Button(L("编辑照片…")) { Task { await model.editSelectedPhotos(ids: actionIDs(for: photo)) } }.disabled(model.isBusy)
        Divider()
        Button(L("在 Finder 中显示")) { Task { await model.revealPhoto(photo.id) } }
    }
    private var selectionIncludesReference: Bool { model.activePhotos.contains { model.activeSelectedPhotoIDs.contains($0.id) && $0.fields.mediaRole == .externalReference } }
    private func actionIDs(for photo: Photo) -> Set<UUID> { model.activeSelectedPhotoIDs.contains(photo.id) ? model.activeSelectedPhotoIDs : [photo.id] }
    private func applyQuickCommand(_ command: PhotoQuickCommand, ids: Set<UUID>? = nil) {
        let selected = ids ?? model.activeSelectedPhotoIDs
        Task { await model.performPhotoQuickCommand(command, ids: selected) }
    }
    @ViewBuilder private var morePhotos: some View {
        if isInbox ? model.inboxHasMore : model.hasMorePhotos {
            Button(L("载入更多 · 已显示 \(model.activePhotos.count) / \(model.activePhotoTotal)")) { Task { if isInbox { await model.reloadInbox(loadMore: true) } else { await model.reloadPhotoLibrary(loadMore: true) } } }.disabled((isInbox ? model.isBrowsingInbox : model.isBrowsingPhotos)).padding(16)
        }
    }
    @ViewBuilder private var emptyState: some View {
        if isInbox {
            // Nothing to identify because there are no works yet is not the same as all of them done.
            if model.isEmpty(.photos) {
                BrowseEmptyState(title: L("尚无成片"), symbol: "photo.on.rectangle", message: L("添加成片后在此鉴定物种。")) {
                    Button(L("添加成片")) { Task { await model.chooseWorksToAdd() } }.buttonStyle(AtlasTintedButtonStyle(role: .main)).disabled(model.isBusy)
                }
            } else { BrowseEmptyState(title: L("成片均已鉴定"), symbol: "checkmark.circle", message: "") { } }
        } else if !model.photoFilter.search.isEmpty {
            // A search that found nothing: say what can be searched, not how to import.
            NothingFound(title: L("没有匹配的照片"), message: L("可搜索鸟名（中文、日文、英文或学名）、地点或日期（如 2026年11月、11月19日），多个词以空格分隔。"),
                         clearSearch: { model.photoFilter.search = "" })
        } else { BrowseEmptyState(title: model.hasPhotoFilters ? L("没有匹配的照片") : L("尚无成片"), symbol: "photo.on.rectangle",
                                  message: model.currentPerspectivePerson.map { L("成片取自 \($0.displayName) 的成片文件夹。") } ?? L("成片取自成片文件夹。")) {
            if model.hasPhotoFilters { Button(L("清除筛选")) { model.clearPhotoFilters() }.buttonStyle(AtlasTintedButtonStyle()) }
            Button(L("添加成片")) { Task { await model.chooseWorksToAdd() } }.buttonStyle(AtlasTintedButtonStyle(role: .main)).disabled(model.isBusy)
        }
        }
    }
}


/// Which days of the wall are on screen: a day is while its header is above the bottom and the next day's header below the
/// top. Headers report their place on every frame of a scroll; only a change in the days on screen is published.
@MainActor final class WallDays: ObservableObject {
    private var tops: [String: CGFloat] = [:]
    private var order: [String] = []
    private var height: CGFloat = 600
    @Published private(set) var visible: Set<String> = []
    /// Called from the wall's body with the days in order and its height; publishes after the body, if at all.
    func layout(order: [String], height: CGFloat) {
        guard order != self.order || height != self.height else { return }
        self.order = order; self.height = height
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }
    func place(_ day: String, _ top: CGFloat?) { tops[day] = top; refresh() }
    private func refresh() {
        let value = Set(order.indices.filter { i in
            (tops[order[i]] ?? .infinity) < height && (i + 1 < order.count ? (tops[order[i + 1]] ?? .infinity) : .infinity) > 0
        }.map { order[$0] })
        if value != visible { visible = value }
    }
}

/// The index beside the wall, the only part that follows the days on screen.
private struct WallDayTicks: View {
    @ObservedObject var days: WallDays
    let index: [PhotoIndexDay]
    let go: (PhotoIndexEntry) -> Void
    var body: some View { PhotoTimelineTicks(days: index, visible: days.visible, go: go) }
}

/// A square with its species name, which is read when the pointer first reaches it; only this square redraws when it arrives.
private struct NamedPhotoCell<Menu: View>: View {
    @ObservedObject var names: PhotoNameCache
    let photo: Photo
    let selected: Bool
    let hover: (Bool) -> Void
    let select: () -> Void
    let open: () -> Void
    @ViewBuilder let menu: () -> Menu
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    var body: some View {
        PhotoTimelineCell(photo: photo, selected: selected, name: names.names[photo.id], hover: hover, select: select, open: open, menu: menu)
            // VoiceOver has no pointer to reach the square with: while it is on, the name is read as the square appears.
            .onChange(of: voiceOver, initial: true) { _, on in if on { hover(true) } }
    }
}

/// The works wall's AppKit scroll view, found from inside its content.
final class WallScroller {
    weak var scrollView: NSScrollView?
    /// How far the wall is scrolled from its top.
    var offset: CGFloat {
        guard let scrollView, let document = scrollView.documentView else { return 0 }
        let visible = scrollView.documentVisibleRect
        return max(0, document.isFlipped ? visible.minY : document.frame.height - visible.maxY)
    }
    func scroll(to offset: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView, room = max(0, document.frame.height - clip.bounds.height)
        let target = min(max(0, offset), room)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: document.isFlipped ? target : room - target))
        scrollView.reflectScrolledClipView(clip)
    }
    func scroll(by amount: CGFloat) { scroll(to: offset + amount) }
    /// Told when the reader takes the wall in hand, so that nothing else goes on moving it.
    var letsGo: (() -> Void)?
}
private struct WallScrollerProbe: NSViewRepresentable {
    let scroller: WallScroller
    func makeNSView(context: Context) -> Probe { let view = Probe(); view.scroller = scroller; return view }
    func updateNSView(_ view: Probe, context: Context) { view.scroller = scroller; view.find() }
    final class Probe: NSView {
        weak var scroller: WallScroller?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); find() }
        func find() {
            guard let scroll = enclosingScrollView, scroll !== scroller?.scrollView else { return }
            scroller?.scrollView = scroll
            NotificationCenter.default.removeObserver(self)
            NotificationCenter.default.addObserver(self, selector: #selector(taken), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        }
        @objc private func taken() { scroller?.letsGo?() }
    }
}

/// Whether the wall is hidden, read only by its own modifier: the wall's view does not depend on it. When the wall's view
/// was drawn again on showing it, the scroll view could go back to a day it had been scrolled to on the way.
final class WallVeil: ObservableObject {
    @Published var hidden = false
}
private struct WallVeilHiding: ViewModifier {
    @ObservedObject var veil: WallVeil
    func body(content: Content) -> some View { content.opacity(veil.hidden ? 0 : 1) }
}

/// The wall's squares' places, written as they move and read once on leaving; a class, so writing it redraws nothing.
/// Keyed by day as well as photo, as the wall's days are.
final class SquarePlaces {
    struct Key: Hashable { let day: String; let photo: UUID }
    var points: [Key: CGPoint] = [:]
    /// A square's side at the wall's current size, to tell a photo still partly in view.
    var side: CGFloat = 0
    func photo(at point: CGPoint) -> UUID? {
        points.first { CGRect(origin: $0.value, size: CGSize(width: side, height: side)).contains(point) }?.key.photo
    }
}

/// The blank of a strip lets go of the photos chosen; its buttons keep their own clicks.
private struct LetsGoOfPhotos: ViewModifier {
    let action: () -> Void
    func body(content: Content) -> some View { content.contentShape(.rect).onTapGesture(perform: action) }
}

/// Works dropped on the works wall are offered to be copied into the works folder.
private struct PhotoWallDrop: ViewModifier {
    let enabled: Bool
    @EnvironmentObject private var model: AppModel
    func body(content: Content) -> some View {
        if enabled {
            content.dropDestination(for: URL.self) { urls, _ in
                guard !model.isBusy, !PhotoDragOut.dragging else { return false }; Task { await model.offerPhotoCopy(urls, kind: .dropped) }; return true
            }
        } else { content }
    }
}

/// The species a work is identified as, at its lower left (整理's look back at the latest works).
private struct SpeciesCaption: View {
    let name: String
    var body: some View {
        AtlasPhotoTag(on: AtlasStyle.Radius.photo) { Text(name.isEmpty ? L("未鉴定") : name) }
    }
}
