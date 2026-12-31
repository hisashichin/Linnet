import AppKit
import LinnetCore
import SwiftUI

private enum SettingsEditorKind { case person(Person?), camera(CameraDevice?) }
private struct SettingsEditor: Identifiable { let id = UUID(); let kind: SettingsEditorKind }

/// 设置, over the window as a sheet (as macOS and other apps keep their settings): a column of categories written as
/// 整理's left column, and on the right a page of titled cards in the app's own controls.
struct AtlasSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Binding var page: AtlasSettingsCategory
    @State private var editor: SettingsEditor?
    @State private var showsRecovery = false
    @State private var avatarPerson: Person?
    @State private var cameraCounts: [UUID: Int] = [:]

    private var selectedCategory: AtlasSettingsCategory { page }
    @ObservedObject private var taxonomy = TaxonomySettingsModel.shared
    /// A taxonomy check only reads (its preview waits in 物种资料), so it does not hold 设置 open; anything that writes does.
    private var canDismiss: Bool {
        let checkingOnly = taxonomy.checking && model.isSyncingTaxonomy
        return editor == nil && avatarPerson == nil && (!model.isBusy || checkingOnly) && !model.isChoosingLibrary
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.id(model.language)
            ScrollView {
                categoryContent
                    .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(selectedCategory.rawValue + model.language.rawValue).frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("settings.content." + selectedCategory.rawValue)
            .disabled(model.holdsSettings(selectedCategory))
        }
        .overlay(alignment: .topTrailing) {
            // In the margin beside the cards, which pass it by as they scroll.
            AtlasCloseButton(title: L("关闭设置"), size: 28) { dismiss() }
                .disabled(!canDismiss).padding(14).accessibilityIdentifier("settings.close")
        }
        .background(Color(nsColor: AtlasShellStyle.contentColor(scheme)))
        .foregroundStyle(AtlasStyle.Palette.ink)
        .accessibilityElement(children: .contain).accessibilityLabel(L("设置")).accessibilityIdentifier("window.settings")
        .tint(AtlasStyle.accent)
        .interactiveDismissDisabled(!canDismiss)
        .onExitCommand { if canDismiss { dismiss() } }
        .sheet(isPresented: $showsRecovery) { ArchiveRecoveryView() }
        .sheet(item: $avatarPerson) { PersonAvatarEditor(person: $0) }
        .sheet(item: $editor) { selection in
            switch selection.kind {
            case .person(let person): PersonEditorView(person: person)
            case .camera(let camera): CameraEditorView(camera: camera)
            }
        }
    }

    // MARK: The categories

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("设置")).font(AtlasStyle.Scale.section).padding(.horizontal, 10).padding(.bottom, 14).accessibilityAddTraits(.isHeader)
            ForEach(AtlasSettingsCategory.allCases) { category in
                let selected = selectedCategory == category
                Button { page = category } label: {
                    HStack(spacing: AtlasStyle.Spacing.xs) {
                        AtlasIcon(symbol: category.icon, size: 15).foregroundStyle(selected ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft).frame(width: 18)
                        Text(category.title).font(AtlasStyle.Scale.body).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 34).contentShape(.rect)
                }
                .buttonStyle(AtlasButtonStyle(selected: selected, kind: .row))
                .accessibilityLabel(category.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settings.section." + category.rawValue)
            }
            Spacer(minLength: 0)
            Text(model.snapshot == nil ? model.libraryDisplayName : L("资料库：") + model.libraryDisplayName).lineLimit(1).truncationMode(.middle)
            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.faint).padding(.horizontal, 10)
        }
        .padding(.horizontal, 12).padding(.top, 22).padding(.bottom, 18)
        .frame(width: AtlasSettingsMetrics.navigationWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: AtlasShellStyle.frameColor(scheme)))
        .accessibilityElement(children: .contain).accessibilityLabel(L("设置类别"))
    }

    @ViewBuilder private var categoryContent: some View {
        switch selectedCategory {
        case .general: SettingsGeneralPage()
        case .outings: SettingsOutingsPage()
        case .people: peoplePage
        case .taxonomy: TaxonomyDataSettingsView()
        case .library: SettingsLibraryPage(showsRecovery: $showsRecovery)
        case .about: SettingsAboutPage()
        }
    }

    // MARK: 成员与相机

    private var peoplePage: some View {
        SettingsPage(title: L("成员与相机")) {
            SettingsGroup(title: L("成员", as: "title"), identifier: "settings.people") {
                ForEach(Array((model.snapshot?.people ?? []).enumerated()), id: \.element.id) { index, person in
                    if index > 0 { SettingsDivider() }
                    SettingsRow(title: person.displayName, detail: L("代码 ") + person.photographerCode + (person.isActive ? "" : L(" · 已停用"))) {
                        Button { avatarPerson = person } label: {
                            PersonAvatarView(person: person, size: 30)
                        }
                        .buttonStyle(.plain).atlasHover(radius: 15)
                        .accessibilityLabel(L("设置 \(person.displayName) 的头像"))
                        .accessibilityIdentifier("person.avatar." + person.id.uuidString)
                    } trailing: {
                        Button(L("编辑…")) { editor = SettingsEditor(kind: .person(person)) }.buttonStyle(SettingsButtonStyle())
                            .accessibilityLabel(L("编辑 \(person.displayName)"))
                    }
                }
                addRow(L("添加成员…")) { editor = SettingsEditor(kind: .person(nil)) }
            }
            SettingsPhotoFoldersGroup()
            SettingsGroup(title: L("相机", as: "title"), note: L("按照片中的相机信息自动添加。"), identifier: "settings.cameras") {
                let cameras = model.snapshot?.cameras ?? []
                if cameras.isEmpty { SettingsRow(title: L("尚无相机")) }
                ForEach(Array(cameras.enumerated()), id: \.element.id) { index, camera in
                    if index > 0 { SettingsDivider() }
                    SettingsRow(title: camera.displayName, detail: cameraDetail(camera)) {
                        Text(L("\(cameraCounts[camera.id] ?? 0) 张")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                        Button(L("编辑…")) { editor = SettingsEditor(kind: .camera(camera)) }.buttonStyle(SettingsButtonStyle())
                            .accessibilityLabel(L("编辑 \(camera.displayName)"))
                    }
                }
            }
        }
        .task(id: model.snapshot?.cameras.count) { cameraCounts = (try? await model.workspace.library().cameraPhotoCounts()) ?? [:] }
    }

    /// "代码 ZF · NIKON CORPORATION · NIKON Z f": the code, then the EXIF make and model the camera is recognised by.
    private func cameraDetail(_ camera: CameraDevice) -> String {
        let alias = model.snapshot?.aliases.first { $0.cameraDeviceID == camera.id }
        let identity = alias.map { [$0.rawMake, $0.rawModel] } ?? [camera.manufacturer, camera.model]
        return ([L("代码 ") + camera.code] + identity.filter { !$0.isEmpty }).joined(separator: " · ") + (camera.isActive ? "" : L(" · 已停用"))
    }

    /// The last row of a list card: a blue "+ 添加…".
    private func addRow(_ title: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            SettingsDivider()
            Button(action: action) {
                HStack(spacing: 6) { AtlasIcon(symbol: "plus", size: 12); Text(title) }
                    .font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.blue)
                    .padding(.horizontal, SettingsMetrics.rowInset).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).atlasHover(radius: AtlasStyle.Radius.card)
        }
    }
}

// MARK: - 通用

private struct SettingsGeneralPage: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var speciesNamePreference = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var secondName = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    var body: some View {
        SettingsPage(title: L("通用")) {
            SettingsGroup(title: L("界面")) {
                // A menu, as every other choice in 设置 is.
                SettingsRow(title: L("外观")) {
                    SettingsMenu(value: model.appearance.title, width: 200, identifier: "settings.appearance") { close in
                        ForEach(AtlasAppearance.allCases, id: \.self) { option in
                            AtlasMenuRow(title: option.title, selected: option == model.appearance, action: { model.appearance = option; close() }, leading: { EmptyView() }, trailing: { EmptyView() })
                                .accessibilityIdentifier("settings.appearance." + option.rawValue)
                        }
                    }
                }
                SettingsDivider()
                // The system's own menus and panels change only when the app next opens, and the row says so until then.
                SettingsRow(title: L("语言"), detail: InterfaceLanguage.awaitsReopening ? L("系统菜单和对话框在重新打开 Linnet 后更换") : nil) {
                    SettingsMenu(value: model.language.title, width: 200, identifier: "settings.language") { close in
                        ForEach(InterfaceLanguage.allCases, id: \.self) { language in
                            AtlasMenuRow(title: language.title, selected: language == model.language, action: { close(); model.language = language }, leading: { EmptyView() }, trailing: { EmptyView() })
                                .accessibilityIdentifier("settings.language." + language.rawValue)
                        }
                    }
                }
            }
            SettingsGroup(title: L("物种名称")) {
                SettingsRow(title: L("首选语言"), detail: L("缺少此语言的名称时，使用 eBird 当地名称")) {
                    SettingsMenu(value: speciesNamePreference.title, width: 200, identifier: "settings.speciesNameLanguage") { close in
                        ForEach(SpeciesNamePreference.allCases) { option in
                            AtlasMenuRow(title: option.title, selected: option == speciesNamePreference, action: { speciesNamePreference = option; close() }, leading: { EmptyView() }, trailing: { EmptyView() })
                        }
                    }
                }
                SettingsDivider()
                SettingsRow(title: L("第二语言"), detail: L("显示在首选语言的名称旁")) {
                    SettingsMenu(value: secondName.title, width: 200, identifier: "settings.speciesSecondNameLanguage") { close in
                        ForEach(SpeciesSecondNamePreference.allCases) { option in
                            AtlasMenuRow(title: option.title, selected: option == secondName, action: { secondName = option; close() }, leading: { EmptyView() }, trailing: { EmptyView() })
                        }
                    }
                }
                SettingsDivider()
                SettingsRow(title: L("显示学名")) {
                    Toggle(L("显示学名"), isOn: $showScientific).toggleStyle(SettingsSwitchStyle()).labelsHidden().accessibilityIdentifier("settings.showScientific")
                }
            }
        }
    }
}

// MARK: - 出行与识别

private struct SettingsOutingsPage: View {
    @EnvironmentObject private var model: AppModel
    /// Off: an outing waits for "开始处理" before its photos are read and given suggested stars.
    @AppStorage(OutingsModel.autoProcessKey) private var autoProcessOutings = true
    @State private var manifest: BirdModelManifest?
    @State private var modelChecked = false
    @State private var modelEdits = 0
    @State private var regions: [EBirdSavedRegion] = []



    var body: some View {
        SettingsPage(title: L("出行与识别")) {
            SettingsGroup(title: L("识别与评星")) {
                SettingsRow(title: L("打开出行时自动识别和评星"), detail: L("关闭后，在出行页手动开始")) {
                    Toggle(L("打开出行时自动识别和评星"), isOn: $autoProcessOutings).labelsHidden().toggleStyle(SettingsSwitchStyle())
                        .accessibilityIdentifier("settings.outings.autoProcess")
                }
                SettingsDivider()
                modelRow
            }
            SettingsGroup(title: L("eBird 地区名录"), note: L("已内置各国名录。填写密钥后改用省级名录，本省无记录的标为“本地罕见”。名录每 30 天自动更新，只向 eBird 发送地区代码和密钥。")) {
                EBirdKeySettings(regions: regionsDetail)
            }
        }
        .task(id: modelEdits) { manifest = model.outingsModel.installedModel(); modelChecked = true }
        .task { regions = await EBirdRegionStore().saved() }
    }

    @ViewBuilder private var modelRow: some View {
        let chosen = model.outingsModel.usesChosenModel
        SettingsRow(title: L("识鸟模型"),
                    detail: manifest.map { L("\($0.name) · \($0.classCount.grouped) 种 · \($0.taxonomyVersion) 分类") } ?? (modelChecked ? L("未找到可用的模型") : " "),
                    detailColor: manifest == nil && modelChecked ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft) {
            if manifest != nil { SettingsStatus(text: L("已就绪")) }
            SettingsMenu(value: chosen ? L("自选模型") : L("内置模型"), width: 220, identifier: "settings.outings.model") { close in
                AtlasMenuRow(title: L("内置模型"), selected: !chosen, action: {
                    close(); Task { await model.outingsModel.useBundledModel(); modelEdits += 1 }
                }, leading: { EmptyView() }, trailing: { EmptyView() })
                AtlasMenuRow(title: L("选择模型文件夹…"), selected: chosen, action: {
                    close(); Task { await model.outingsModel.chooseModel(); modelEdits += 1 }
                }, leading: { EmptyView() }, trailing: { EmptyView() })
            }
        }
    }

    /// "已取得日本、京都府、东京都的名录，11月26日更新", or nothing before the first.
    private var regionsDetail: String? {
        guard !regions.isEmpty else { return nil }
        // How many, not which: the places would make the line ever longer as outings go further.
        let latest = regions.map(\.fetchedAt).max().map { " · " + L("\(OutingText.full($0))更新") } ?? ""
        return L("已取得 \(regions.count) 个地区的名录") + latest
    }
}

// MARK: - 资料库

private struct SettingsLibraryPage: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showsRecovery: Bool
    @State private var usage: [(String, Int64)]?
    @State private var recoverable: (observations: Int, photos: Int)?
    @ObservedObject private var works = WorksFolderStatus.shared
    @State private var confirmsTrash = false

    var body: some View {
        SettingsPage(title: L("资料库")) {
            SettingsGroup(title: L("当前资料库"), note: model.usesLaunchOverride && model.snapshot != nil ? L("本次打开的是指定的资料库，不影响日常使用的资料库。") : nil) {
                if let snapshot = model.snapshot {
                    SettingsRow(title: model.libraryDisplayName, detail: (snapshot.root.path as NSString).abbreviatingWithTildeInPath) {
                        Button { model.revealLibrary() } label: { SettingsIconLabel(title: L("在 Finder 中显示"), symbol: "folder") }
                            .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("settings.library.reveal")
                    }
                    .accessibilityIdentifier("settings.library.name")
                    SettingsDivider()
                }
                SettingsRow(title: L("切换资料库")) {
                    Button(L("打开…")) { Task { await model.chooseExistingLibrary() } }.buttonStyle(SettingsButtonStyle())
                        .disabled(!model.canChooseLibrary).accessibilityIdentifier("settings.library.open")
                    Button(L("新建…")) { Task { await model.chooseNewLibrary() } }.buttonStyle(SettingsButtonStyle())
                        .disabled(!model.canChooseLibrary).accessibilityIdentifier("settings.library.create")
                }
                if let error = model.errorMessage {
                    SettingsDivider()
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        AtlasIcon(symbol: "exclamationmark.triangle", size: 12).foregroundStyle(AtlasStyle.Palette.red)
                        Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled)
                    }
                    .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 12)
                }
            }
            if model.snapshot != nil {
                SettingsGroup(title: L("存储占用")) {
                    StorageUsageRow(usage: usage)
                    // Works once copied into the library that are read from a works folder now: a second copy, only taking room.
                    if !works.leftovers.isEmpty {
                        SettingsDivider()
                        SettingsRow(title: L("成片的旧副本"), detail: L("\(works.leftovers.count) 张 · \(WorksFolderText.bytes(works.leftovers.reduce(Int64(0)) { $0 + $1.byteCount })) · 与成片文件夹中的照片内容相同")) {
                            Button(L("移到废纸篓…")) { confirmsTrash = true }.buttonStyle(SettingsButtonStyle(destructive: true)).disabled(model.isBusy).accessibilityIdentifier("worksFolder.trashCopies")
                        }
                    }
                    if let notice = works.notice { SettingsDivider(); SettingsError(text: notice).padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 12) }
                }
                .alert(L("将 \(works.leftovers.count) 张旧副本移到废纸篓？"), isPresented: $confirmsTrash) {
                    Button(L("取消"), role: .cancel) {}
                    Button(L("移到废纸篓"), role: .destructive) { Task { await model.trashLeftoverCopies(); await measure() } }
                } message: { Text(L("成片仍从成片文件夹读取，不受影响。")) }
            }
            MaintenanceProgressCard()
            // Backup and restore are the two things done here; each is a row of its own, no window in between.
            LibraryBackupGroup()
            MaintenanceMessages(check: false)
            // Rarely needed: the two checks (each with its own result) and what was taken out of the archive.
            SettingsGroup(title: L("维护"), note: LibraryFullCheckRows.note) {
                SettingsRow(title: L("快速检查"), detail: healthDetail, detailColor: model.health?.isHealthy == false ? AtlasStyle.Palette.red : AtlasStyle.Palette.soft) {
                    if let health = model.health, health.isHealthy { SettingsStatus(text: L("通过")) }
                    Button(model.isCheckingHealth ? L("正在检查…") : L("开始检查")) { Task { await model.checkHealth() } }
                        .buttonStyle(SettingsButtonStyle()).disabled(model.snapshot == nil || model.isBusy)
                        .accessibilityIdentifier("settings.library.quickCheck")
                }
                if let health = model.health, !health.isHealthy {
                    Text(health.integrityMessages.joined(separator: "\n")).font(AtlasStyle.Scale.supporting.monospaced())
                        .foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled)
                        .padding(.horizontal, SettingsMetrics.rowInset).padding(.bottom, 12)
                }
                SettingsDivider()
                LibraryFullCheckRows()
                SettingsDivider()
                SettingsRow(title: L("已作废与已移除"), detail: recoveryDetail) {
                    Button(L("查看…")) { showsRecovery = true }.buttonStyle(SettingsButtonStyle()).disabled(model.snapshot == nil || model.isMaintaining)
                        .accessibilityIdentifier("settings.library.recovery")
                }
            }
            MaintenanceMessages(check: true)
        }
        .task(id: model.snapshot?.root) { await measure() }
        .task { works.notice = nil; await model.reloadWorksFolderInfo() }
        .task(id: "\(model.snapshot?.root.path ?? "")|\(showsRecovery)") { await countRecoverable() }
    }

    /// "检查记录的完整性 · 约需数秒", or the last result.
    private var healthDetail: String {
        guard let health = model.health else { return L("检查记录的完整性 · 约需数秒") }
        return (health.isHealthy ? L("上次检查 ") : L("发现异常 · ")) + OutingText.fullTime(health.checkedAt)
    }
    /// "观察记录 12 条 · 照片 3 张", or that there is nothing.
    private var recoveryDetail: String? {
        guard let recoverable else { return model.snapshot == nil ? nil : " " }
        if recoverable.observations == 0 && recoverable.photos == 0 { return L("暂无内容") }
        return L("观察记录 \(recoverable.observations) 条 · 照片 \(recoverable.photos) 张")
    }
    private func countRecoverable() async {
        guard !showsRecovery, let store = try? await model.workspace.library() else { return }
        let observations = (try? await store.withdrawnObservationCount()) ?? 0, photos = (try? await store.removedPhotoCount()) ?? 0
        recoverable = (observations, photos)
    }

    /// The library folder's parts, measured off the main thread: the works, their thumbnails, the database and the import logs.
    private func measure() async {
        guard let root = model.snapshot?.root else { return }
        usage = nil
        usage = await Task.detached(priority: .utility) {
            func size(_ url: URL) -> Int64 {
                let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
                guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else {
                    return Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
                }
                var total: Int64 = 0
                for case let file as URL in walker {
                    let values = try? file.resourceValues(forKeys: Set(keys))
                    if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
                }
                return total
            }
            // The database with its safety snapshots (the newest five copies made before automatic changes).
            let database = ["atlas.sqlite", "atlas.sqlite-wal", "atlas.sqlite-shm"].reduce(Int64(0)) { total, name in
                total + Int64((try? root.appendingPathComponent(name).resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
            } + size(root.appendingPathComponent("Snapshots"))
            // Only the parts there are: a library made since works stay in their folder holds none.
            return [(L("以前导入的成片"), size(root.appendingPathComponent("Photos"))), (L("缩略图"), size(root.appendingPathComponent("Thumbnails"))),
                    (L("数据库"), database), (L("识别结果"), size(root.appendingPathComponent("Readings"))), (L("导入记录"), size(root.appendingPathComponent("ImportLogs")))].filter { $0.1 > 0 }
        }.value
    }
}

/// The library folder's size in one line, a bar split by part, and each part under it.
private struct StorageUsageRow: View {
    let usage: [(String, Int64)]?
    private static let colors = [AtlasStyle.Palette.blue, Color(red: 0x8F / 255, green: 0xB6 / 255, blue: 0xF9 / 255), AtlasStyle.Palette.amber, AtlasStyle.Palette.ink.opacity(0.35), AtlasStyle.Palette.ink.opacity(0.18)]
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let usage {
                let total = max(1, usage.reduce(Int64(0)) { $0 + $1.1 })
                HStack(alignment: .firstTextBaseline) {
                    Text(L("共 ") + size(total)).font(AtlasStyle.Scale.cardTitle.weight(.semibold)).monospacedDigit()
                    Spacer()
                    Text(L("不含原片和成片文件夹")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                }
                // Every part keeps a sliver, so a small one is still seen next to the works.
                GeometryReader { proxy in
                    let gaps = CGFloat(max(0, usage.count - 1)) * 2, width = max(0, proxy.size.width - gaps)
                    let floor = width * 0.012, weights = usage.map { max(floor, width * CGFloat($0.1) / CGFloat(total)) }
                    let scale = width / max(1, weights.reduce(0, +))
                    HStack(spacing: 2) {
                        ForEach(Array(usage.enumerated()), id: \.offset) { index, _ in
                            Rectangle().fill(Self.colors[index % Self.colors.count]).frame(width: weights[index] * scale)
                        }
                    }
                }
                .frame(height: 8).clipShape(.capsule).padding(.top, 10)
                HStack(spacing: 16) {
                    ForEach(Array(usage.enumerated()), id: \.offset) { index, item in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: AtlasStyle.Radius.mark).fill(Self.colors[index % Self.colors.count]).frame(width: 8, height: 8)
                            Text(item.0 + " " + size(item.1)).monospacedDigit()
                        }
                    }
                }
                .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 9)
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("正在计算…")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 14)
        .accessibilityElement(children: .combine).accessibilityIdentifier("settings.library.storage")
    }
}

extension AppModel {
    /// A page of 设置 rests while something else is at work. A taxonomy check only reads, and 资料库 has the button that stops a backup,
    /// a restore or a check; what would change something there waits by itself. With no library open, nobody can be added and there are no
    /// species: these pages could only say that it failed.
    func holdsSettings(_ page: AtlasSettingsCategory) -> Bool {
        (isBusy && !isSyncingTaxonomy && !(isMaintaining && page == .library)) || isChoosingLibrary
            || snapshot == nil && (page == .people || page == .taxonomy)
    }
}

/// In the order things are set up: who, where their photos are and with what, then how outings are read.
enum AtlasSettingsCategory: String, CaseIterable, Identifiable {
    case general, people, outings, taxonomy, library, about
    var id: String { rawValue }
    var title: String {
        switch self { case .general: L("通用"); case .outings: L("出行与识别"); case .people: L("成员与相机"); case .taxonomy: L("物种资料"); case .library: L("资料库"); case .about: L("关于") }
    }
    var icon: String {
        switch self { case .general: "gearshape"; case .outings: "binoculars"; case .people: "person.2"; case .taxonomy: "bird"; case .library: "books.vertical"; case .about: "info.circle" }
    }
}

/// Modal dimensions depend on the presenting window, independently of popover sizing.
enum AtlasSettingsMetrics {
    static let cornerRadius: CGFloat = 20
    /// The band above a page's title: the close button and the page's top margin.
    static let headerHeight: CGFloat = 60
    static let navigationWidth: CGFloat = 224
    static func size(in available: CGSize) -> CGSize {
        CGSize(width: min(1000, max(0, available.width - 64)),
               height: min(720, max(0, available.height - 48)))
    }
}

/// Opens 设置, at 通用 unless the button is about one of its pages.
struct AtlasOpenSettings: Sendable {
    var open: @MainActor @Sendable (AtlasSettingsCategory) -> Void = { _ in }
    @MainActor func callAsFunction(_ page: AtlasSettingsCategory = .general) { open(page) }
}
private struct AtlasOpenSettingsKey: EnvironmentKey { static let defaultValue = AtlasOpenSettings() }
private struct AtlasSettingsPanelSizeKey: EnvironmentKey { static let defaultValue: CGSize? = nil }
extension EnvironmentValues {
    var atlasSettingsPanelSize: CGSize? {
        get { self[AtlasSettingsPanelSizeKey.self] }
        set { self[AtlasSettingsPanelSizeKey.self] = newValue }
    }
    var atlasOpenSettings: AtlasOpenSettings {
        get { self[AtlasOpenSettingsKey.self] }
        set { self[AtlasOpenSettingsKey.self] = newValue }
    }
}
