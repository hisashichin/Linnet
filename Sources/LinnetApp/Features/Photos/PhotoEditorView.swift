import LinnetCore
import SwiftUI

/// 编辑照片, one or several: written as 设置's windows are, with the photo it is about at the top. Each field shows what the
/// photo has and is saved only when changed; where several photos differ it says 各不相同 and leaves them so. Species and
/// observations can only be taken off here: they are given in the photo inspector and with the wall's own buttons.
struct PhotoEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let selection: PhotoEditorSelection
    @State private var draft: PhotoEditDraft
    @State private var showsAll: Bool
    @State private var showsRemoval = false
    @State private var error: String?
    @FocusState private var timeFocused: Bool
    /// As high as the window it opens over has room for.
    private let room: CGFloat

    init(selection: PhotoEditorSelection) {
        self.selection = selection
        _draft = State(initialValue: PhotoEditDraft(photos: selection.details.map(\.photo), confirmsCapture: selection.correctsCapture))
        _showsAll = State(initialValue: !selection.correctsCapture)
        room = max(360, min(680, (NSApp.mainWindow?.frame.height ?? 900) - 230))
    }

    private var photos: [Photo] { selection.details.map(\.photo) }
    private var several: Bool { photos.count > 1 }
    private var hasReference: Bool { photos.contains { $0.fields.mediaRole == .externalReference } }
    private var inFolder: Bool { photos.contains { $0.fields.storage == .folder } }

    var body: some View {
        SettingsSheet(title: title, subtitle: subtitle, width: 560, maxHeight: room, picture: AnyView(picture)) {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                if selection.correctsCapture {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(question).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.amberText).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
                            .background(AtlasStyle.Palette.amber.opacity(0.10), in: .rect(cornerRadius: AtlasStyle.Radius.card))
                        SettingsGroup { captureRows }
                    }
                    more
                }
                if showsAll { work; shooting; species; observations }
                if let error { SettingsError(text: error) }
            }
            .disabled(model.isEditingArchive)
        } footer: {
            Button(L("取消")) { dismiss() }.buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction).disabled(model.isEditingArchive)
            if showsAll { Button(several ? L("移除照片…") : L("移除照片…", as: "one")) { showsRemoval = true }.buttonStyle(SettingsButtonStyle(destructive: true)).disabled(model.isBusy).accessibilityIdentifier("photo.remove") }
            Spacer()
            Button(model.isEditingArchive ? L("正在保存…") : several ? L("保存到 \(photos.count) 张照片") : L("保存"), action: save)
                .buttonStyle(SettingsButtonStyle(prominent: true)).keyboardShortcut(.return, modifiers: .command)
                .disabled(model.isBusy || !draft.canSave).accessibilityIdentifier("photo.save")
        }
        .interactiveDismissDisabled(model.isEditingArchive)
        .sheet(isPresented: $showsRemoval) {
            ArchiveReasonSheet(title: L("移除 \(photos.count) 张照片"), message: L("照片不再出现在照片页、图鉴和统计中，文件保留在原处。可在“设置 › 资料库”中恢复。", as: several ? nil : "one"), action: L("移除")) { reason in
                try await model.removePhotos(selection, reason: reason)
                dismiss()
            }
        }
    }

    private func save() {
        guard !model.isBusy, draft.canSave else { return }
        error = nil
        Task {
            do { try await model.savePhotoEdit(selection, edit: draft.edit); dismiss() }
            catch { self.error = model.describe(error) }
        }
    }

    // MARK: What is being edited

    private var lacksTime: Bool { draft.shownMoment?.local == nil }
    private var title: String {
        if selection.correctsCapture { return lacksTime ? L("补充拍摄时间") : L("修正拍摄时间") }
        return several ? L("编辑 \(photos.count) 张照片") : L("编辑照片")
    }
    private var subtitle: String {
        let camera = PhotoEditDraft.Field(photos.map(\.fields.cameraDeviceID)).shared.flatMap { $0 }.flatMap(cameraName)
        guard several else {
            let second = selection.correctsCapture ? speciesName : camera
            return ([photos.first?.fields.originalFilename] + [second]).compactMap { $0 }.joined(separator: " · ")
        }
        let days = photos.compactMap { PhotoTimeline.captured($0).map { String($0.prefix(10)) } }.sorted()
        let when: String? = if let first = days.first, let last = days.last { first == last ? OutingText.full(first) : OutingText.full(first) + " – " + OutingText.full(last) } else { nil }
        return [when, camera].compactMap { $0 }.joined(separator: " · ")
    }
    private var speciesName: String? {
        guard let taxa = selection.details.first?.taxa, taxa.count == 1, let taxon = taxa.first?.taxon else { return nil }
        return model.personalLifeDex.names(taxon, preference: preference).primary
    }
    /// What is to be settled, and what it settles.
    private var question: String {
        let then = speciesName.map { L("确定后，\($0)按这一天计入图鉴。") } ?? ""
        if lacksTime { return L("照片中没有拍摄时间。") + then }
        let fields = photos.first?.fields
        let written = fields?.originalEXIFDateTime.map { OutingText.full(String($0.prefix(10)).replacingOccurrences(of: ":", with: "-")) }
        let used = draft.shownMoment?.local.map { OutingText.full(String($0.prefix(10))) }
        guard let written, let used, written != used else { return L("请确认拍摄时间。") + then }
        return L("照片中的拍摄日期前后不一致：\(written)和\(used)。") + then
    }

    @ViewBuilder private var picture: some View {
        let shown = Array(photos.prefix(several ? 3 : 1))
        ZStack(alignment: .leading) {
            ForEach(Array(shown.enumerated().reversed()), id: \.element.id) { index, photo in
                StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 320).frame(width: 72, height: 54)
                    .background(AtlasStyle.Palette.raised).clipShape(.rect(cornerRadius: AtlasStyle.Radius.thumbnail))
                    .overlay { if several { RoundedRectangle(cornerRadius: AtlasStyle.Radius.thumbnail).strokeBorder(AtlasStyle.Palette.content, lineWidth: 1.5) } }
                    .scaleEffect(1 - CGFloat(index) * 0.08, anchor: .trailing).offset(x: CGFloat(index) * 8)
            }
        }
        .frame(width: 72 + CGFloat(shown.count - 1) * 8, height: 54, alignment: .leading).accessibilityHidden(true)
    }

    private var more: some View {
        Button { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) { showsAll.toggle() } } label: {
            HStack(spacing: 6) {
                AtlasIcon(symbol: "chevron.right", size: 10).rotationEffect(.degrees(showsAll ? 90 : 0))
                Text(L("更多"))
            }
            .font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft).atlasTextHover()
        }
        .buttonStyle(.plain).accessibilityIdentifier("photo.more")
    }

    // MARK: The work

    private var work: some View {
        SettingsGroup {
            SettingsRow(title: L("星级")) {
                if draft.rating.differs { differing }
                HStack(spacing: 0) {
                    let current = Int(draft.rating.value.flatMap { $0 } ?? 0)
                    ForEach(1...5, id: \.self) { star in
                        Button { draft.rating.value = .some(star == current ? nil : Int64(star)) } label: {
                            AtlasIcon(symbol: star <= current ? "star.fill" : "star", size: 15)
                                .foregroundStyle(star <= current ? AtlasStyle.Palette.amber : AtlasStyle.Palette.faint)
                                .frame(width: 26, height: 26).atlasHover(radius: AtlasStyle.Radius.thumbnail).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityLabel(L("\(star) 星"))
                        .accessibilityAddTraits(star == current ? .isSelected : []).accessibilityIdentifier("photo.star.\(star)")
                    }
                }
                .padding(.trailing, -5)
            }
            SettingsDivider()
            SettingsRow(title: L("精选")) {
                if draft.featured.differs { differing }
                Toggle(L("精选"), isOn: Binding(get: { draft.featured.value ?? false }, set: { draft.featured.value = $0 })).labelsHidden().toggleStyle(SettingsSwitchStyle())
            }
            SettingsDivider()
            SettingsRow(title: L("标题")) { textField(L("标题"), \.title) }
            SettingsDivider()
            SettingsRow(title: L("描述")) { textField(L("描述"), \.description, lines: 5) }
        }
    }
    private var differing: some View { Text(L("多个值")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
    private func textField(_ name: String, _ field: WritableKeyPath<PhotoEditDraft, PhotoEditDraft.Field<String>>, lines: Int = 1) -> some View {
        SettingsTextField(placeholder: draft[keyPath: field].shared == nil ? L("多个值") : L("未填写"),
                          text: Binding(get: { draft[keyPath: field].value ?? "" },
                                        // Emptied again where they differ, it is back to leaving each as it is.
                                        set: { draft[keyPath: field].value = $0.isEmpty && draft[keyPath: field].shared == nil ? nil : $0 }),
                          width: 330, lines: lines, onSubmit: save).accessibilityLabel(name)
    }

    // MARK: How it was taken

    private var shooting: some View {
        SettingsGroup(title: L("拍摄")) {
            if !selection.correctsCapture { captureRows; SettingsDivider() }
            SettingsRow(title: L("相机")) {
                let cameras = model.snapshot?.cameras.filter(\.isActive) ?? []
                SettingsMenu(value: draft.camera.value.map { $0.flatMap(cameraName) ?? L("未记录") } ?? L("多个值"), identifier: "photo.camera") { close in
                    choice(L("未记录"), draft.camera.value == .some(nil), close) { draft.camera.value = .some(nil) }
                    ForEach(cameras) { camera in choice(camera.displayName, draft.camera.value == .some(camera.id), close) { draft.camera.value = .some(camera.id) } }
                }
            }
            if !hasReference {
                SettingsDivider()
                // A work in a member's folder is that member's: its file is looked for there.
                SettingsRow(title: L("成员"), detail: inFolder ? L("由照片所在的成片文件夹决定") : nil) {
                    let name = draft.member.value.map { $0.flatMap(memberName) ?? L("未记录") } ?? L("多个值")
                    if inFolder { Text(name).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft) } else {
                        SettingsMenu(value: name, identifier: "photo.member") { close in
                            ForEach(model.snapshot?.people.filter(\.isActive) ?? []) { person in
                                choice(person.displayName, draft.member.value == .some(person.id), close) { draft.member.value = .some(person.id) }
                            }
                        }
                    }
                }
            }
        }
    }
    @ViewBuilder private var captureRows: some View {
        SettingsRow(title: L("拍摄时间"), detail: captureDetail) {
            if draft.isCorrected, !draft.usesFileTime {
                Button(L("恢复")) { draft.restoreFileTime() }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("photo.capture.restore")
            }
            SettingsDayField(day: draft.day, placeholder: several && draft.shownMoment == nil ? L("多个值") : L("选择日期"),
                             wanted: selection.correctsCapture && draft.day == nil) { draft.setDay($0); if draft.time.isEmpty { timeFocused = true } }
            SettingsTextField(placeholder: L("时:分"), text: Binding(get: { draft.time }, set: { draft.setTime($0) }), width: 88, monospaced: true, onSubmit: save)
                .focused($timeFocused).accessibilityLabel(L("拍摄时间")).accessibilityIdentifier("photo.capture.time")
        }
        // For several with times of their own there is no zone to show until one time is given for all.
        if !several || draft.day != nil {
            SettingsDivider()
            SettingsRow(title: L("时区")) {
                SettingsMenu(value: CaptureZone.title(draft.zone), identifier: "photo.capture.zone", scrolls: false) { close in
                    ScrollViewReader { proxy in
                        AtlasScrollingList(rowHeight: AtlasPopoverStyle.rowHeight) {
                            VStack(spacing: 0) { ForEach(zones, id: \.self) { zone in choice(CaptureZone.title(zone), draft.zone == zone, close) { draft.setZone(zone) }.id(zone) } }
                        }
                        .frame(height: 300).onAppear { proxy.scrollTo(draft.zone, anchor: .center) }
                    }
                }
            }
        }
    }
    /// The list, with the photo's own offset in it should it be an odd one.
    private var zones: [Int64?] {
        guard let zone = draft.zone, !CaptureZone.choices.contains(zone) else { return CaptureZone.choices }
        return [nil] + (CaptureZone.choices.compactMap { $0 } + [zone]).sorted().map { Int64?.some($0) }
    }
    private var captureDetail: String {
        if draft.capture == .incomplete, !draft.time.isEmpty, PhotoEditDraft.clock(draft.time) == nil { return L("时间写作 16:01 或 16:01:27") }
        if draft.usesFileTime { return several ? L("保存后恢复为各自文件中的时间") : L("保存后恢复为文件中的时间") }
        if draft.isCorrected, !several {
            guard let local = draft.fileMoment?.local else { return L("文件中没有拍摄时间") }
            return L("文件中为 \(OutingText.full(String(local.prefix(10)))) \(String(local.dropFirst(11).prefix(5)))")
        }
        if !several, let original = photos.first.flatMap({ selection.originals[$0.id] }) { return L("当地时间，与原片 \((original.path as NSString).lastPathComponent) 一同修正") }
        return several ? L("填写后，\(photos.count) 张都设为同一时间") : L("当地时间，原文件不改动")
    }
    private func choice(_ title: String, _ selected: Bool, _ close: @escaping () -> Void, _ act: @escaping () -> Void) -> some View {
        AtlasMenuRow(title: title, selected: selected, action: { act(); close() }, leading: { EmptyView() }, trailing: { EmptyView() })
    }
    private func cameraName(_ id: UUID) -> String? { model.snapshot?.cameras.first { $0.id == id }?.displayName }
    private func memberName(_ id: UUID) -> String? { model.snapshot?.people.first { $0.id == id }?.displayName }

    // MARK: What it is linked to

    @ViewBuilder private var species: some View {
        let links = Dictionary(grouping: selection.details.flatMap(\.taxa), by: \.taxon.id).values.sorted { $0.count != $1.count ? $0.count > $1.count : $0[0].taxon.fields.scientificName < $1[0].taxon.fields.scientificName }
        if !links.isEmpty {
            SettingsGroup(title: L("物种")) {
                ForEach(Array(links.enumerated()), id: \.element[0].taxon.id) { index, list in
                    if index > 0 { SettingsDivider() }
                    let taxon = list[0].taxon, names = model.personalLifeDex.names(taxon, preference: preference)
                    let waiting = list.contains { $0.link.fields.status == .candidate }
                    LinkedRow(name: AtlasTypesetting.text(names.primary), aside: names.primaryIsScientific ? nil : taxon.fields.scientificName,
                              detail: [several ? L("\(list.count) 张") : nil, waiting ? L("待确认") : nil].compactMap { $0 }.joined(separator: " · "),
                              removed: draft.removedTaxa.contains(taxon.id)) { draft.removedTaxa.formSymmetricDifference([taxon.id]) }
                }
            }
        }
    }
    @ViewBuilder private var observations: some View {
        let links = Dictionary(grouping: selection.details.flatMap(\.observations), by: \.observation.id).values.sorted { $0[0].observation.fields.observedOn > $1[0].observation.fields.observedOn }
        if !links.isEmpty {
            SettingsGroup(title: L("观察记录")) {
                ForEach(Array(links.enumerated()), id: \.element[0].observation.id) { index, list in
                    if index > 0 { SettingsDivider() }
                    let observation = list[0].observation, fields = observation.fields
                    let name = model.speciesName(scientific: fields.originalScientificName, fileName: fields.originalCommonName, preference: preference)
                    LinkedRow(name: AtlasTypesetting.text(name.isEmpty ? L("未鉴定") : name), aside: nil,
                              detail: [OutingText.full(fields.observedOn), fields.sourceRecordID ?? L("手动记录"), several ? L("\(list.count) 张") : nil].compactMap { $0 }.joined(separator: " · "),
                              removed: draft.removedObservations.contains(observation.id)) { draft.removedObservations.formSymmetricDifference([observation.id]) }
                }
            }
        }
    }
}

/// A species or an observation of the photos, with 移除; taken off only when the window is saved, so until then it can be
/// put back.
private struct LinkedRow: View {
    let name: Text
    let aside: String?
    let detail: String
    let removed: Bool
    let toggle: () -> Void
    var body: some View {
        HStack(spacing: AtlasStyle.Spacing.medium) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    name.font(AtlasStyle.Scale.body).strikethrough(removed)
                    if let aside { Text(aside).font(AtlasStyle.Scale.supporting.italic()).foregroundStyle(AtlasStyle.Palette.soft) }
                }
                .lineLimit(1)
                let line = removed ? L("保存后移除") : detail
                if !line.isEmpty { Text(line).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
            }
            .opacity(removed ? 0.6 : 1).frame(maxWidth: .infinity, alignment: .leading)
            Button(removed ? L("撤销") : L("移除"), action: toggle).buttonStyle(SettingsButtonStyle(destructive: !removed))
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 9).frame(minHeight: SettingsMetrics.rowMinHeight)
        .accessibilityElement(children: .contain)
    }
}
