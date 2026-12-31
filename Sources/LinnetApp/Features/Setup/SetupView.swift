import AppKit
import LinnetCore
import SwiftUI

enum SetupMetrics {
    /// The window while the assistant shows: the toolbar's 52 points and the page.
    static let window = CGSize(width: 860, height: 608)
    static let column: CGFloat = 640
    static let top: CGFloat = 40
}

/// 初次设置: four pages in a small window, shown while a library has nobody in it. Each page's title stands at the same
/// height, the column keeps one width, and the bar at the foot holds the way on.
struct SetupView: View {
    @ObservedObject var setup: SetupModel
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var scheme
    /// The middle of the welcome page's icon, where the first opening's drawing comes to rest.
    @State private var iconCenter: CGPoint?

    var body: some View {
        AtlasContentSurface {
            VStack(spacing: 0) {
                ZStack { page.id(setup.step).transition(SetupTurn(setup: setup)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                    .animation(.easeOut(duration: AtlasStyle.Motion.turn), value: setup.step)
                Group {
                    Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1)
                    SetupFooter(setup: setup).frame(height: 59).padding(.horizontal, 24)
                }
                .openingPart(after: 0.34, rise: 0, lasting: 0.34)
            }
            .overlay { OpeningOverWelcome(opening: model.opening, rest: iconCenter) }
            .coordinateSpace(.named(Self.space))
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .padding([.horizontal, .bottom], AtlasShellStyle.panelInset)
        .background(Color(nsColor: AtlasShellStyle.frameColor(scheme)))
        .disabled(setup.working)
        .accessibilityElement(children: .contain).accessibilityIdentifier("setup." + String(describing: setup.step))
    }

    private nonisolated static let space = "setup.surface"

    @ViewBuilder private var page: some View {
        switch setup.step {
        case .welcome:
            SetupWelcomePage(opening: model.opening) { icon in
                icon.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { iconCenter = CGPoint(x: $0.midX, y: $0.midY) }
            }
        case .members: SetupPage(title: L("名字和照片文件夹"), subtitle: L("资料仅保存在此 Mac 上，无需注册账号")) { SetupMembersPage(setup: setup) }
        case .display: SetupPage(title: L("外观和物种名称"), subtitle: L("以后可在设置中更改")) { SetupDisplayPage() }
        case .ebird: SetupPage(title: L("导入 eBird 清单"), subtitle: L("每份清单是一次出行；不用 eBird 时可跳过，以后用照片创建出行")) { SetupEBirdPage(setup: setup) }
        }
    }
}

/// One page giving way to the next: both slide a little the way the person goes; the old one is all but gone before the new
/// one shows, so their words never lie over each other. The direction is asked of the assistant as it turns: a page leaving
/// would otherwise go the way it once came.
private struct SetupTurn: Transition {
    let setup: SetupModel
    func body(content: Content, phase: TransitionPhase) -> some View { Turning(setup: setup, value: phase.value) { content } }
    private struct Turning<Page: View>: View {
        @ObservedObject var setup: SetupModel
        let value: Double
        @ViewBuilder var page: Page
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            page.modifier(SetupTurnPlace(value: value, distance: reduceMotion ? 0 : setup.forward ? -28 : 28)).allowsHitTesting(value == 0)
        }
    }
}
/// Where a page is between coming (-1), being there (0) and gone (1).
private struct SetupTurnPlace: ViewModifier, Animatable {
    var value: Double
    let distance: CGFloat
    nonisolated var animatableData: Double { get { value } set { value = newValue } }
    func body(content: Content) -> some View {
        content.offset(x: value * distance).opacity(value > 0 ? max(0, 1 - value / 0.5) : max(0, (value + 0.6) / 0.6))
    }
}

/// A page's title and what it is for, then its cards; it scrolls only when there are more members than fit.
private struct SetupPage<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(title).font(AtlasStyle.Scale.pageTitle).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
                content.frame(width: SetupMetrics.column).padding(.top, 24)
            }
            .padding(.top, SetupMetrics.top).padding(.bottom, 20).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct SetupCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
    }
}

// MARK: - The foot

private struct SetupFooter: View {
    @ObservedObject var setup: SetupModel
    @EnvironmentObject private var model: AppModel
    var body: some View {
        ZStack {
            if setup.step != .welcome, setup.failure != nil { failure.frame(maxWidth: 420) } else if setup.step != .welcome {
                HStack(spacing: 6) {
                    ForEach(1..<SetupModel.Step.allCases.count, id: \.self) { index in
                        Circle().fill(index == setup.step.rawValue ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink.opacity(0.18)).frame(width: 6, height: 6)
                    }
                }
                .accessibilityElement().accessibilityLabel(L("第 \(setup.step.rawValue) 步，共 \(SetupModel.Step.allCases.count - 1) 步"))
            }
            HStack(spacing: 8) {
                // Once the members are written the earlier pages have nothing more to change.
                if setup.step == .welcome { SetupLanguageMenu() }
                else if !setup.membersSaved { button(L("上一步"), primary: false) { setup.back() }.accessibilityIdentifier("setup.back") }
                // The first page's two buttons leave no room for it in the middle of the window.
                if setup.step == .welcome, setup.failure != nil { failure.frame(maxWidth: .infinity) } else { Spacer(minLength: 0) }
                trailing
            }
        }
    }
    private var failure: some View {
        Text(setup.failure ?? "").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red)
            .lineLimit(2).truncationMode(.middle).textSelection(.enabled).accessibilityIdentifier("setup.failure")
    }
    @ViewBuilder private var trailing: some View {
        switch setup.step {
        case .welcome:
            Button { Task { await openLibrary() } } label: {
                Text(L("打开已有资料库…")).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft).frame(height: 20)
            }
            .buttonStyle(AtlasButtonStyle(kind: .row, horizontalInset: 10)).disabled(!model.canChooseLibrary).accessibilityIdentifier("setup.open")
            button(L("开始设置")) { setup.advance() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("setup.start")
        case .members, .display:
            button(L("继续")) { setup.advance() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("setup.next")
        case .ebird:
            if setup.hasDownload {
                // After an import that failed, leaving it for later is the other way on.
                if setup.failure != nil { button(L("稍后导入"), primary: false) { Task { await setup.finish(model, importing: false) } } }
                button(setup.working ? importing : setup.failure != nil ? L("重试") : L("导入并完成")) { Task { await setup.finish(model, importing: true) } }
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("setup.import")
            } else {
                button(setup.working ? L("正在完成…") : L("稍后导入"), primary: false) { Task { await setup.finish(model, importing: false) } }.accessibilityIdentifier("setup.later")
            }
        }
    }
    /// The library in use says beside its pages why another could not be opened; here it is said in the footer.
    private func openLibrary() async {
        setup.failure = nil; await model.chooseExistingLibrary()
        setup.failure = model.errorMessage; model.dismissWorkspaceError()
    }
    private var importing: String { setup.progress.map { L("正在导入 \($0.completed.grouped) / \($0.total.grouped)") } ?? L("正在导入…") }
    private func button(_ title: String, primary: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit().frame(minWidth: 64) }
            .buttonStyle(AtlasButtonStyle(kind: primary ? .primary : .secondary, horizontalInset: 12))
    }
}

/// The interface's language, opening in the Mac's own.
private struct SetupLanguageMenu: View {
    @EnvironmentObject private var model: AppModel
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                AtlasIcon(symbol: "globe", size: 15)
                Text(model.language.title).font(AtlasStyle.Scale.body.weight(.medium))
                AtlasIcon(symbol: "chevron.down", size: 10).opacity(0.5)
            }
        }
        .buttonStyle(AtlasButtonStyle(kind: .secondary, horizontalInset: 12))
        .atlasFloatingMenu(isPresented: $open, width: 200) {
            VStack(spacing: 0) {
                ForEach(InterfaceLanguage.allCases, id: \.self) { language in
                    AtlasMenuRow(title: language.title, selected: language == model.language, action: { open = false; model.language = language }, leading: { EmptyView() }, trailing: { EmptyView() })
                        .accessibilityIdentifier("setup.language." + language.rawValue)
                }
            }
            .padding(AtlasPopoverStyle.inset)
        }
        .accessibilityLabel(L("界面语言，\(model.language.title)")).accessibilityIdentifier("setup.language")
    }
}

// MARK: - 欢迎

private struct SetupWelcomePage<Icon: View>: View {
    let opening: OpeningModel
    /// Tells the assistant where the icon stands.
    @ViewBuilder var placed: (OpeningIcon) -> Icon
    var body: some View {
        let sample = SampleChecklist.current
        VStack(spacing: 0) {
            placed(OpeningIcon(opening: opening))
            VStack(spacing: 0) {
                Text("Linnet").font(AtlasStyle.Scale.pageTitle).padding(.top, 16).accessibilityAddTraits(.isHeader)
                Text(L("按每次出行，整理观鸟记录和照片")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
            }
            .openingPart(after: 0)
            HStack(alignment: .top, spacing: 14) {
                part(L("eBird 清单"), L("每份清单是一次出行"), after: 0.08) {
                    ChecklistPicture(place: Text(sample.place), day: sample.day, birds: zip(sample.birds, SampleChecklist.counts).map { (Text($0), String($1)) })
                }
                arrow.openingPart(after: 0.16, rise: 0)
                part(L("原片"), L("归入当次出行，识别鸟种、挑选照片"), after: 0.18) { LinnetPicture(kind: .original, marked: true) }
                arrow.openingPart(after: 0.26, rise: 0)
                part(L("成片"), L("后期导出的照片，归入照片页和图鉴"), after: 0.28) { LinnetPicture(kind: .work) }
            }
            .frame(width: 700).padding(.top, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var pictureHeight: CGFloat { 128 }
    private var arrow: some View {
        AtlasIcon(symbol: "arrow.right", size: 15).foregroundStyle(AtlasStyle.Palette.faint).frame(height: pictureHeight)
    }
    private func part(_ title: String, _ line: String, after delay: Double, @ViewBuilder picture: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            picture().frame(height: pictureHeight)
            Text(title).font(AtlasStyle.Scale.cardTitle).padding(.top, 12)
            Text(line).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine).openingPart(after: delay)
    }
}

// MARK: - 名字和照片文件夹

private struct SetupMembersPage: View {
    @ObservedObject var setup: SetupModel
    private enum Field: Hashable { case name(UUID), code(UUID) }
    @FocusState private var focus: Field?
    @State private var picking: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 12) {
                ForEach(setup.members) { card($0) }
            }
            HStack(spacing: 10) {
                Button { setup.add(); focus = setup.members.last.map { .name($0.id) } } label: { SettingsIconLabel(title: L("添加成员"), symbol: "plus") }
                    .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("setup.member.add")
                Text(L("家人共用时，记录和照片各自分开")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .padding(.top, 12)
        }
        // Ready to type over the name. A moment after the page is in the window: set as it appears, the focus was lost.
        .task { try? await Task.sleep(for: .milliseconds(80)); if focus == nil { focus = setup.members.first.map { .name($0.id) } } }
        .onChange(of: setup.problem) { _, problem in if let problem { focus = problem.isCode ? .code(problem.member) : .name(problem.member) } }
        .sheet(item: Binding(get: { setup.members.first { $0.id == picking }.map { Picking(id: $0.id, name: $0.trimmed, feather: $0.feather, picture: $0.picture) } }, set: { picking = $0?.id })) { item in
            PersonAvatarEditor(name: item.name, feather: item.feather, picture: item.picture) { choice, picture in
                setup.update(item.id) { $0.picture = picture; if case .feather(let index) = choice { $0.feather = index; $0.avatar = nil } else { $0.avatar = choice } }
            }
        }
    }
    private struct Picking: Identifiable { let id: UUID; let name: String; let feather: Int; let picture: NSImage? }

    /// Every member's card is the same: who they are, then the two folders, each with its picture and what goes into it.
    private func problem(_ member: SetupModel.Member) -> String? { setup.problem?.member == member.id ? setup.problem?.text : nil }
    private func card(_ member: SetupModel.Member) -> some View {
        SetupCard {
            HStack(spacing: 12) {
                Button { picking = member.id } label: { SetupAvatar(member: member, size: 34) }.buttonStyle(.plain).atlasHover(radius: 17)
                    .accessibilityLabel(member.trimmed.isEmpty ? L("头像") : L("设置 \(member.trimmed) 的头像"))
                TextField(L("名字"), text: Binding(get: { member.name }, set: { value in if value != member.name { setup.update(member.id) { $0.name = value }; setup.problem = nil } }))
                    .textFieldStyle(.plain).font(AtlasStyle.Scale.body).focused($focus, equals: .name(member.id)).onSubmit { setup.advance() }
                    .padding(.horizontal, 10).frame(width: 200, height: 28)
                    .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
                    .accessibilityIdentifier("setup.name")
                HStack(spacing: 8) {
                    Text(L("代码")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    TextField(setup.codes[member.id] ?? "", text: Binding(get: { member.code ?? setup.codes[member.id] ?? "" }, set: { value in
                        let code = PersonCode.typed(value)
                        // The field writes its text back when it takes the cursor: neither a code of one's own nor a correction.
                        if code == member.code ?? setup.codes[member.id] ?? "" { return }
                        setup.update(member.id) { $0.code = code }; setup.problem = nil
                    }))
                    .textFieldStyle(.plain).font(AtlasStyle.Scale.body).monospacedDigit().focused($focus, equals: .code(member.id)).onSubmit { setup.advance() }
                    .padding(.horizontal, 10).frame(width: 76, height: 28)
                    .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
                    .atlasTooltip(L("最多 6 位英文字母或数字"))
                    .accessibilityLabel(L("代码")).accessibilityIdentifier("setup.code")
                }
                .fixedSize()
                Spacer(minLength: 0)
                Button { picking = member.id } label: { SettingsIconLabel(title: L("更换头像…"), symbol: "person.crop.circle") }
                    .buttonStyle(SettingsButtonStyle()).fixedSize().accessibilityIdentifier("setup.avatar")
                // On every card or on none, so the avatar buttons stand in one line.
                if setup.members.count > 1 {
                    AtlasCloseButton(title: L("移除成员 \(member.trimmed)")) { setup.remove(member.id) }.atlasTooltip(L("移除此成员"))
                }
            }
            .padding(.horizontal, SettingsMetrics.rowInset).padding(.top, 8).padding(.bottom, problem(member) == nil ? 8 : 0)
            // On a line of its own under the name: beside it, with a second member's button in the row, there was room for a word.
            if let problem = problem(member) {
                Text(problem).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, SettingsMetrics.rowInset + 46).padding(.trailing, SettingsMetrics.rowInset).padding(.top, 5).padding(.bottom, 8)
                    .accessibilityIdentifier("setup.problem")
            }
            folder(.originals, member, what: L("相机拍摄的 RAW 或 JPEG")) { LinnetPicture(kind: .original, crop: LinnetPicture.small, radius: AtlasStyle.Radius.thumbnail) }
            folder(.works, member, what: L("后期处理并导出的照片")) { LinnetPicture(kind: .work, radius: AtlasStyle.Radius.thumbnail) }
        }
    }
    private func folder(_ kind: MemberFolders.Kind, _ member: SetupModel.Member, what: String, @ViewBuilder picture: () -> some View) -> some View {
        let chosen = (kind == .originals ? member.originals : member.works) != nil
        // Until there is a name the standard place says where it will stand.
        let named = chosen || !member.trimmed.isEmpty
        let place = named ? member.folder(kind) : MemberFolders.standard(kind, name: L("名字"))
        return VStack(alignment: .leading, spacing: 0) {
            SettingsDivider()
            HStack(spacing: 12) {
                picture().frame(width: 60, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(kind.title).font(AtlasStyle.Scale.body)
                        Text(what).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(MemberFolders.display(place)).lineLimit(1).truncationMode(.middle).help(place.path)
                        if named { Text(" · " + MemberFolders.state(place)).fixedSize() }
                    }
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if chosen {
                    Button(L("恢复默认")) { setup.update(member.id) { $0.setFolder(kind, nil) }; setup.problem = nil }.buttonStyle(SettingsButtonStyle())
                }
                Button(L("更改…")) { Task { await choose(kind, member) } }.buttonStyle(SettingsButtonStyle())
                    .accessibilityLabel(L("更改 \(member.trimmed) 的\(kind.title)文件夹")).accessibilityIdentifier("setup.folder." + (kind == .originals ? "originals" : "works"))
            }
            .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 7)
        }
    }
    private func choose(_ kind: MemberFolders.Kind, _ member: SetupModel.Member) async {
        let panel = NSOpenPanel()
        panel.title = L("选择\(kind.title)文件夹")
        panel.message = kind == .originals ? L("原片按拍摄时间和 GPS 归入出行。") : L("其中的照片按拍摄时间和 GPS 归入出行。")
        panel.prompt = L("使用此文件夹")
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        guard await panel.begin() == .OK, let url = panel.url else { return }
        setup.update(member.id) { $0.setFolder(kind, url) }; setup.problem = nil
    }
}

/// A member not written yet: the chosen picture, else the feather they have from the start.
struct SetupAvatar: View {
    let member: SetupModel.Member
    let size: CGFloat
    var body: some View { if let picture = member.picture { AvatarPicture(image: picture, size: size) } else { FeatherAvatar(index: member.feather, size: size) } }
}

// MARK: - 外观和物种名称

private struct SetupDisplayPage: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var first = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var second = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 12) {
                SetupCard {
                    HStack(spacing: 0) {
                        ForEach(AtlasAppearance.allCases) { look in
                            if look != AtlasAppearance.allCases.first { Spacer(minLength: 0) }
                            appearance(look)
                        }
                    }
                    .padding(.horizontal, 28).padding(.top, 16).frame(height: 119, alignment: .top)
                }
                SetupCard {
                    SettingsRow(title: L("首选语言")) {
                        SettingsMenu(value: first.title, width: 200, identifier: "setup.name.first") { close in
                            ForEach(SpeciesNamePreference.allCases) { option in
                                AtlasMenuRow(title: option.title, selected: option == first, action: { first = option; close() }, leading: { EmptyView() }, trailing: { EmptyView() })
                            }
                        }
                    }
                    SettingsDivider()
                    SettingsRow(title: L("第二语言")) {
                        SettingsMenu(value: second.title, width: 200, identifier: "setup.name.second") { close in
                            ForEach(SpeciesSecondNamePreference.allCases) { option in
                                AtlasMenuRow(title: option.title, selected: option == second, action: { second = option; close() }, leading: { EmptyView() }, trailing: { EmptyView() })
                            }
                        }
                    }
                    SettingsDivider()
                    SettingsRow(title: L("显示学名")) { Toggle(L("显示学名"), isOn: $showScientific).toggleStyle(SettingsSwitchStyle()).labelsHidden() }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                LinnetPicture(kind: .work, crop: LinnetPicture.square).frame(width: 224, height: 224)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.name(first.language())).font(AtlasStyle.Scale.cardTitle).lineLimit(1).minimumScaleFactor(0.8)
                    if let language = second.language, language != first.language() {
                        Text(Self.name(language)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                    }
                }
                .padding(.top, 12)
                if showScientific { Text("Linaria cannabina").font(AtlasStyle.Scale.supporting).italic().foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 4) }
            }
            .frame(width: 224, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
    private static func name(_ language: NameLanguage) -> String {
        switch language { case .japanese: "ムネアカヒワ"; case .english: "Eurasian Linnet"; default: L("赤胸朱顶雀") }
    }
    private func appearance(_ look: AtlasAppearance) -> some View {
        let chosen = model.appearance == look
        return Button { model.appearance = look } label: {
            VStack(spacing: 10) {
                ZStack {
                    SetupWindowPicture(dark: look == .dark)
                    if look == .system { SetupWindowPicture(dark: true).mask(alignment: .trailing) { Rectangle().frame(width: 48) } }
                }
                .frame(width: 96, height: 62).clipShape(.rect(cornerRadius: 8)).atlasHover(enabled: !chosen)
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AtlasStyle.Palette.ink.opacity(0.1), lineWidth: 1) }
                .background { RoundedRectangle(cornerRadius: 13).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2).padding(-5).opacity(chosen ? 1 : 0) }
                Text(look.title).font(AtlasStyle.Scale.supporting.weight(chosen ? .semibold : .regular)).foregroundStyle(chosen ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(look.title).accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("setup.appearance." + look.rawValue)
    }
}

/// The app's window, small: the frame, the panel with a cover and three cards, and the chosen page's mark.
private struct SetupWindowPicture: View {
    let dark: Bool
    var body: some View {
        let frame = Color(white: dark ? 0.155 : 0.915), panel = Color(white: dark ? 0.105 : 0.995), block = Color(white: dark ? 0.23 : 0.86)
        frame.overlay {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(block).frame(height: 16)
                HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).fill(block) } }.frame(height: 12)
                Spacer(minLength: 0)
            }
            .padding(6).background(panel, in: .rect(cornerRadius: 4)).padding(EdgeInsets(top: 9, leading: 13, bottom: 5, trailing: 5))
        }
        .overlay(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 2).fill(Color(red: dark ? 0.298 : 0.122, green: dark ? 0.553 : 0.435, blue: dark ? 0.965 : 0.922)).frame(width: 5, height: 5).offset(x: 4, y: 12)
        }
    }
}

// MARK: - eBird

private struct SetupEBirdPage: View {
    @ObservedObject var setup: SetupModel
    @State private var showsKey = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var alone: Bool { setup.members.count == 1 }
    var body: some View {
        VStack(spacing: 12) {
            if alone, let member = setup.members.first, let summary = member.summary { chosen(member, summary) } else { steps }
            SetupCard {
                Button { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) { showsKey.toggle() } } label: {
                    HStack(spacing: 12) {
                        AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(AtlasStyle.Palette.soft).rotationEffect(.degrees(showsKey ? 90 : 0))
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(L("识别时按省级名录筛选物种")).font(AtlasStyle.Scale.body)
                            Text(L("可选")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, SettingsMetrics.rowInset).frame(minHeight: SettingsMetrics.rowMinHeight).atlasHover(radius: AtlasStyle.Radius.card).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityIdentifier("setup.key")
                AtlasDrawer(open: showsKey) { VStack(spacing: 0) { SettingsDivider(); EBirdKeySettings(title: L("eBird API 密钥")) } }
            }
        }
    }
    /// Read: what the file holds, in place of the three steps that led to it.
    private func chosen(_ member: SetupModel.Member, _ summary: DownloadSummary) -> some View {
        SetupCard {
            HStack(spacing: 12) {
                AtlasIcon(symbol: "checkmark.circle", size: 22).foregroundStyle(AtlasStyle.Palette.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.title).font(AtlasStyle.Scale.cardTitle).monospacedDigit()
                    if let problem = member.fileProblem { Text(problem).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red) }
                    else { Text(summary.span).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(member.file?.filename ?? "").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180, alignment: .trailing)
                Button(L("更换…")) { Task { await choose(member) } }.buttonStyle(SettingsButtonStyle()).disabled(member.reading)
            }
            .padding(.horizontal, SettingsMetrics.rowInset).frame(minHeight: 64)
            .accessibilityElement(children: .contain).accessibilityIdentifier("setup.download")
        }
    }
    private var steps: some View {
        SetupCard {
            step(1, L("在 eBird 申请下载自己的记录"), L("需要登录 eBird 账号"), current: !setup.hasDownload) {
                Button { NSWorkspace.shared.open(AppModel.ebirdDownloadPage) } label: { HStack(spacing: 5) { Text(L("打开 eBird")); AtlasIcon(symbol: "arrow.up.right", size: 12) } }
                    .buttonStyle(SettingsButtonStyle(prominent: true)).accessibilityIdentifier("setup.ebird.open")
            }
            SettingsDivider()
            step(2, L("等待 eBird 的邮件"), L("收到后按链接下载，之后可在首页继续")) { EmptyView() }
            SettingsDivider()
            step(3, L("选择下载的文件"), alone ? setup.members.first?.fileProblem ?? L("ZIP 或 CSV") : L("ZIP 或 CSV"), current: setup.hasDownload, problem: alone && setup.members.first?.fileProblem != nil) {
                if alone, let member = setup.members.first { chooser(member) }
            }
            if !alone { ForEach(setup.members) { member in row(member) } }
        }
    }
    private func step(_ number: Int, _ title: String, _ detail: String, current: Bool = false, problem: Bool = false, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 12) {
            StepNumber(number: number, current: current)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(AtlasStyle.Scale.body)
                Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(problem ? AtlasStyle.Palette.red : AtlasStyle.Palette.soft).lineLimit(problem ? 2 : 1).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, SettingsMetrics.rowInset).frame(minHeight: 60)
    }
    /// Each member's own download, under the third step.
    private func row(_ member: SetupModel.Member) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1).padding(.leading, 48).padding(.trailing, SettingsMetrics.rowInset)
            HStack(spacing: 12) {
                SetupAvatar(member: member, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(member.trimmed).font(AtlasStyle.Scale.body).lineLimit(1)
                    if let problem = member.fileProblem { Text(problem).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).lineLimit(2) }
                    else if let summary = member.summary { Text(summary.title).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if member.summary != nil { AtlasIcon(symbol: "checkmark.circle", size: 15).foregroundStyle(AtlasStyle.Palette.blue) }
                chooser(member)
            }
            .padding(.leading, 48).padding(.trailing, SettingsMetrics.rowInset).padding(.vertical, 9).frame(minHeight: SettingsMetrics.rowMinHeight)
        }
    }
    private func chooser(_ member: SetupModel.Member) -> some View {
        Button(member.reading ? L("正在读取…") : member.file == nil ? L("选择文件…") : L("更换…")) { Task { await choose(member) } }
            .buttonStyle(SettingsButtonStyle(prominent: !alone && member.file == nil)).disabled(member.reading).accessibilityIdentifier("setup.file")
    }
    private func choose(_ member: SetupModel.Member) async {
        let panel = AppModel.ebirdDownloadPanel(for: alone ? nil : member.trimmed)
        guard await panel.begin() == .OK, let url = panel.url else { return }
        await setup.read(url, for: member.id)
    }
}

/// A step's number: blue while it is the one to do.
struct StepNumber: View {
    let number: Int
    var current = false
    var body: some View {
        Text("\(number)").font(AtlasStyle.Scale.supporting.weight(.semibold)).monospacedDigit().foregroundStyle(current ? Color.white : AtlasStyle.Palette.ink)
            .frame(width: 22, height: 22).background(current ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink.opacity(0.1), in: .circle)
            .accessibilityLabel(L("第 \(number) 步"))
    }
}

// MARK: - The window

/// The assistant's window: its own size, not resizable; the app's usual size comes back when it ends.
struct SetupWindowSize: NSViewRepresentable {
    static let usual = CGSize(width: 1280, height: 820)
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.restore() }
    final class Anchor: NSView {
        private weak var sized: NSWindow?
        private var before: NSSize?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, sized !== window else { return }
            sized = window
            // After the toolbar is in place, which is part of the window's height.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, window.styleMask.contains(.resizable), !window.styleMask.contains(.fullScreen) else { return }
                before = window.frame.size
                window.styleMask.remove(.resizable)
                Self.resize(window, to: NSSize(width: SetupMetrics.window.width, height: SetupMetrics.window.height + window.frame.height - window.contentLayoutRect.height), animate: false)
            }
        }
        func restore() {
            guard let window = sized, let before else { return }
            window.styleMask.insert(.resizable)
            let size = NSSize(width: max(before.width, SetupWindowSize.usual.width), height: max(before.height, SetupWindowSize.usual.height))
            DispatchQueue.main.async { [weak window] in if let window { Self.resize(window, to: size, animate: true) } }
        }
        /// About the window's own middle, kept on its screen.
        private static func resize(_ window: NSWindow, to size: NSSize, animate: Bool) {
            let area = window.screen?.visibleFrame ?? window.frame
            let fitted = NSSize(width: min(size.width, area.width), height: min(size.height, area.height))
            var frame = NSRect(x: window.frame.midX - fitted.width / 2, y: window.frame.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
            frame.origin.x = min(max(frame.minX, area.minX), area.maxX - frame.width); frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height)
            window.setFrame(frame, display: true, animate: animate)
        }
    }
}
