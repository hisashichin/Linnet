import AppKit
import NatureAtlasCore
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

    var body: some View {
        AtlasContentSurface {
            VStack(spacing: 0) {
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1)
                SetupFooter(setup: setup).frame(height: 59).padding(.horizontal, 24)
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .padding([.horizontal, .bottom], AtlasShellStyle.panelInset)
        .background(Color(nsColor: AtlasShellStyle.frameColor(scheme)))
        .disabled(setup.working)
        .accessibilityElement(children: .contain).accessibilityIdentifier("setup." + String(describing: setup.step))
    }

    @ViewBuilder private var page: some View {
        switch setup.step {
        case .welcome: SetupWelcomePage()
        case .members: SetupPage(title: "名字和照片文件夹", subtitle: "资料只保存在这台 Mac 上，无需注册账号") { SetupMembersPage(setup: setup) }
        case .display: SetupPage(title: "外观和物种名称", subtitle: "以后可在设置中更改") { SetupDisplayPage() }
        case .ebird: SetupPage(title: "导入 eBird 清单", subtitle: "出行和图鉴以 eBird 观鸟记录为基础") { SetupEBirdPage(setup: setup) }
        }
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
            if setup.failure != nil {
                Text(setup.failure ?? "").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled).frame(maxWidth: 420).accessibilityIdentifier("setup.failure")
            } else if setup.step != .welcome {
                HStack(spacing: 6) {
                    ForEach(1..<SetupModel.Step.allCases.count, id: \.self) { index in
                        Circle().fill(index == setup.step.rawValue ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink.opacity(0.18)).frame(width: 6, height: 6)
                    }
                }
                .accessibilityElement().accessibilityLabel("第 \(setup.step.rawValue) 步，共 \(SetupModel.Step.allCases.count - 1) 步")
            }
            HStack(spacing: 8) {
                // Once the members are written the earlier pages have nothing more to change.
                if setup.step == .welcome { SetupLanguageMenu() }
                else if !setup.membersSaved { button("上一步", primary: false) { setup.back() }.accessibilityIdentifier("setup.back") }
                Spacer(minLength: 0)
                trailing
            }
        }
    }
    @ViewBuilder private var trailing: some View {
        switch setup.step {
        case .welcome:
            Button { Task { await model.chooseExistingLibrary() } } label: {
                Text("打开已有资料库…").font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft).frame(height: 20)
            }
            .buttonStyle(AtlasButtonStyle(kind: .row, horizontalInset: 10)).disabled(!model.canChooseLibrary).accessibilityIdentifier("setup.open")
            button("开始设置") { setup.advance() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("setup.start")
        case .members, .display:
            button("继续") { setup.advance() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("setup.next")
        case .ebird:
            if setup.hasDownload {
                // After an import that failed, leaving it for later is the other way on.
                if setup.failure != nil { button("稍后导入", primary: false) { Task { await setup.finish(model, importing: false) } } }
                button(setup.working ? importing : setup.failure != nil ? "重试" : "导入并完成") { Task { await setup.finish(model, importing: true) } }
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("setup.import")
            } else {
                button(setup.working ? "正在完成…" : "稍后导入", primary: false) { Task { await setup.finish(model, importing: false) } }.accessibilityIdentifier("setup.later")
            }
        }
    }
    private var importing: String { setup.progress.map { "正在导入 \($0.completed.formatted(.number.grouping(.never))) / \($0.total.formatted(.number.grouping(.never)))" } ?? "正在导入…" }
    private func button(_ title: String, primary: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit().frame(minWidth: 64) }
            .buttonStyle(AtlasButtonStyle(kind: primary ? .primary : .secondary, horizontalInset: 12))
    }
}

/// The interface's language: 简体中文 for now, the other two listed as coming, as 设置 lists them.
private struct SetupLanguageMenu: View {
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                AtlasIcon(symbol: "globe", size: 14)
                Text("简体中文").font(AtlasStyle.Scale.body.weight(.medium))
                AtlasIcon(symbol: "chevron.down", size: 10).opacity(0.5)
            }
        }
        .buttonStyle(AtlasButtonStyle(kind: .secondary, horizontalInset: 12))
        .atlasFloatingMenu(isPresented: $open, width: 200) {
            VStack(spacing: 0) {
                AtlasMenuRow(title: "简体中文", selected: true, action: { open = false }, leading: { EmptyView() }, trailing: { EmptyView() })
                ForEach(["日本語", "English"], id: \.self) { language in
                    AtlasMenuRow(title: language, secondary: true, action: {}, leading: { EmptyView() }, trailing: {
                        Text("尚在准备").font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.faint)
                    })
                    .disabled(true)
                }
            }
            .padding(AtlasPopoverStyle.inset)
        }
        .accessibilityLabel("界面语言，简体中文").accessibilityIdentifier("setup.language")
    }
}

// MARK: - 欢迎

private struct SetupWelcomePage: View {
    var body: some View {
        let sample = SampleChecklist.current
        VStack(spacing: 0) {
            // Its own picture rather than NSApp's icon, which follows the Mac's icon style: a black plate on a white page.
            Image("AppPlate").resizable().interpolation(.high).frame(width: 84, height: 84).shadow(color: .black.opacity(0.12), radius: 3, y: 1).accessibilityHidden(true)
            Text("Nature Atlas Studio").font(AtlasStyle.Scale.pageTitle).padding(.top, 16).accessibilityAddTraits(.isHeader)
            Text("把观鸟清单和照片整理成自己的鸟类图鉴").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
            HStack(alignment: .top, spacing: 14) {
                part("eBird 清单", "每次外出见到的鸟") {
                    ChecklistPicture(place: Text(sample.place), day: sample.day, birds: zip(sample.birds, SampleChecklist.counts).map { (Text($0), String($1)) })
                }
                arrow
                part("原片", "识别照片中的鸟，选出好照片") { HeronPicture(kind: .original, marked: true) }
                arrow
                part("成片", "修好的照片收入图鉴") { HeronPicture(kind: .work) }
            }
            .frame(width: 700).padding(.top, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private static let pictureHeight: CGFloat = 128
    private var arrow: some View {
        AtlasIcon(symbol: "arrow.right", size: 16).foregroundStyle(AtlasStyle.Palette.faint).frame(height: Self.pictureHeight)
    }
    private func part(_ title: String, _ line: String, @ViewBuilder picture: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            picture().frame(height: Self.pictureHeight)
            Text(title).font(AtlasStyle.Scale.cardTitle).padding(.top, 12)
            Text(line).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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
                ForEach(Array(setup.members.enumerated()), id: \.element.id) { index, member in card(member, first: index == 0) }
            }
            Text("已有照片文件夹时，点“更改…”选用，照片留在原处。").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                .padding(.top, 8).padding(.horizontal, 2)
            HStack(spacing: 10) {
                Button { setup.add(); focus = setup.members.last.map { .name($0.id) } } label: { SettingsIconLabel(title: "添加成员", symbol: "plus") }
                    .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("setup.member.add")
                Text("家人共用时，记录和照片各自分开").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .padding(.top, 12)
        }
        // Ready to type over the name. A moment after the page is in the window: set as it appears, the focus was lost.
        .task { try? await Task.sleep(for: .milliseconds(80)); if focus == nil { focus = setup.members.first.map { .name($0.id) } } }
        .onChange(of: setup.problem) { _, problem in if let problem { focus = problem.isCode ? .code(problem.member) : .name(problem.member) } }
        .sheet(item: Binding(get: { setup.members.first { $0.id == picking }.map { Picking(id: $0.id, name: $0.trimmed, code: setup.codes[$0.id] ?? "") } }, set: { picking = $0?.id })) { item in
            PersonAvatarEditor(id: item.id, name: item.name, code: item.code) { data, crop, picture in
                setup.update(item.id) { $0.avatar = data.map { ($0, crop) }; $0.picture = picture }
            }
        }
    }
    private struct Picking: Identifiable { let id: UUID; let name: String; let code: String }

    /// The first member's folders say what goes into them, each with its picture; the others' are the same two, shorter.
    private func card(_ member: SetupModel.Member, first: Bool) -> some View {
        SetupCard {
            HStack(spacing: 12) {
                SetupAvatar(id: member.id, code: setup.codes[member.id] ?? "", picture: member.picture, size: 34)
                TextField("名字", text: Binding(get: { member.name }, set: { value in if value != member.name { setup.update(member.id) { $0.name = value }; setup.problem = nil } }))
                    .textFieldStyle(.plain).font(AtlasStyle.Scale.body).focused($focus, equals: .name(member.id)).onSubmit { setup.advance() }
                    .padding(.horizontal, 10).frame(width: 200, height: 28)
                    .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
                    .accessibilityIdentifier("setup.name")
                HStack(spacing: 8) {
                    Text("代码").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    TextField(setup.codes[member.id] ?? "", text: Binding(get: { member.code ?? setup.codes[member.id] ?? "" }, set: { value in
                        let code = PersonCode.typed(value)
                        // The field writes its text back when it takes the cursor: neither a code of one's own nor a correction.
                        if code == member.code ?? setup.codes[member.id] ?? "" { return }
                        setup.update(member.id) { $0.code = code }; setup.problem = nil
                    }))
                    .textFieldStyle(.plain).font(AtlasStyle.Scale.body).monospacedDigit().focused($focus, equals: .code(member.id)).onSubmit { setup.advance() }
                    .padding(.horizontal, 10).frame(width: 76, height: 28)
                    .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
                    .atlasTooltip("显示在头像上，最多 6 位英文字母或数字")
                    .accessibilityLabel("代码").accessibilityIdentifier("setup.code")
                }
                .fixedSize()
                Text(setup.problem?.member == member.id ? setup.problem?.text ?? "" : "").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("setup.problem")
                Button { picking = member.id } label: { SettingsIconLabel(title: member.picture == nil ? "选择头像…" : "更换头像…", symbol: "photo") }
                    .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("setup.avatar")
                if !first {
                    Button { setup.remove(member.id) } label: { AtlasIcon(symbol: "xmark", size: 14).foregroundStyle(AtlasStyle.Palette.soft).frame(width: 20, height: 26).contentShape(.rect) }
                        .buttonStyle(.plain).atlasTooltip("移除此成员").accessibilityLabel("移除成员" + member.trimmed)
                }
            }
            .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 9)
            folder(.originals, member, first: first, what: "相机拍下的 RAW 或 JPEG") { HeronPicture(kind: .original, crop: HeronPicture.small, radius: AtlasStyle.Radius.thumbnail) }
            folder(.works, member, first: first, what: "后期修好、导出的照片") { HeronPicture(kind: .work, radius: AtlasStyle.Radius.thumbnail) }
        }
    }
    private func folder(_ kind: MemberFolders.Kind, _ member: SetupModel.Member, first: Bool, what: String, @ViewBuilder picture: () -> some View) -> some View {
        let chosen = (kind == .originals ? member.originals : member.works) != nil
        // Until there is a name the standard place says where it will stand.
        let place = chosen || !member.trimmed.isEmpty ? member.folder(kind) : MemberFolders.standard(kind, name: "名字")
        return VStack(alignment: .leading, spacing: 0) {
            SettingsDivider()
            HStack(spacing: 12) {
                if first { picture().frame(width: 66, height: 44) } else { Text(kind.rawValue).font(AtlasStyle.Scale.body).frame(width: 34) }
                VStack(alignment: .leading, spacing: 4) {
                    if first {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(kind.rawValue).font(AtlasStyle.Scale.body)
                            Text(what).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                        }
                    }
                    Text(MemberFolders.display(place)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                        .lineLimit(1).truncationMode(.middle).help(place.path)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if chosen {
                    Button("恢复默认") { setup.update(member.id) { $0.setFolder(kind, nil) }; setup.problem = nil }.buttonStyle(SettingsButtonStyle())
                }
                Button("更改…") { Task { await choose(kind, member) } }.buttonStyle(SettingsButtonStyle())
                    .accessibilityLabel("更改" + member.trimmed + "的" + kind.rawValue + "文件夹").accessibilityIdentifier("setup.folder." + (kind == .originals ? "originals" : "works"))
            }
            .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, first ? 9 : 7)
        }
    }
    private func choose(_ kind: MemberFolders.Kind, _ member: SetupModel.Member) async {
        let panel = NSOpenPanel()
        panel.title = "选择\(kind.rawValue)文件夹"
        panel.message = kind == .originals ? "原片按拍摄时间和 GPS 归入出行。" : "其中的照片会出现在“待鉴定成片”。"
        panel.prompt = "使用此文件夹"
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        guard await panel.begin() == .OK, let url = panel.url else { return }
        setup.update(member.id) { $0.setFolder(kind, url) }; setup.problem = nil
    }
}

/// A member not written yet: the chosen picture, else their code, else a person's outline.
struct SetupAvatar: View {
    let id: UUID
    let code: String
    let picture: NSImage?
    let size: CGFloat
    var body: some View {
        ZStack {
            if let picture { Image(nsImage: picture).resizable().scaledToFill() }
            else if code.isEmpty {
                Circle().fill(AtlasStyle.Palette.ink.opacity(0.07))
                AtlasIcon(symbol: "person.crop.circle", size: size * 0.47).foregroundStyle(AtlasStyle.Palette.soft)
            } else {
                Circle().fill(PersonAvatarView.color(id))
                AvatarLetters(text: code, size: size)
            }
        }
        .frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
    }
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
                    SettingsRow(title: "第一物种名称") {
                        SettingsMenu(value: first.title, width: 200, identifier: "setup.name.first") { close in
                            ForEach(SpeciesNamePreference.allCases) { option in
                                AtlasMenuRow(title: option.title, selected: option == first, action: { first = option; close() }, leading: { EmptyView() }, trailing: { EmptyView() })
                            }
                        }
                    }
                    SettingsDivider()
                    SettingsRow(title: "第二物种名称") {
                        SettingsMenu(value: second.title, width: 200, identifier: "setup.name.second") { close in
                            ForEach(SpeciesSecondNamePreference.allCases) { option in
                                AtlasMenuRow(title: option.title, selected: option == second, action: { second = option; close() }, leading: { EmptyView() }, trailing: { EmptyView() })
                            }
                        }
                    }
                    SettingsDivider()
                    SettingsRow(title: "显示学名") { Toggle("显示学名", isOn: $showScientific).toggleStyle(SettingsSwitchStyle()).labelsHidden() }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HeronPicture(kind: .work, crop: HeronPicture.square).frame(width: 224, height: 224)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.name(first.language())).font(AtlasStyle.Scale.cardTitle).lineLimit(1)
                    if let language = second.language, language != first.language() {
                        Text(Self.name(language)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                    }
                }
                .padding(.top, 12)
                if showScientific { Text("Nycticorax nycticorax").font(AtlasStyle.Scale.supporting).italic().foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 4) }
            }
            .frame(width: 224, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
    private static func name(_ language: NameLanguage) -> String {
        switch language { case .japanese: "ゴイサギ"; case .english: "Black-crowned Night Heron"; default: "夜鹭" }
    }
    private func appearance(_ look: AtlasAppearance) -> some View {
        let chosen = model.appearance == look
        return Button { model.appearance = look } label: {
            VStack(spacing: 10) {
                ZStack {
                    SetupWindowPicture(dark: look == .dark)
                    if look == .system { SetupWindowPicture(dark: true).mask(alignment: .trailing) { Rectangle().frame(width: 48) } }
                }
                .frame(width: 96, height: 62).clipShape(.rect(cornerRadius: 8))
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
                Button { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { showsKey.toggle() } } label: {
                    HStack(spacing: 12) {
                        AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(AtlasStyle.Palette.soft).rotationEffect(.degrees(showsKey ? 90 : 0))
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("识别时优先列出当地物种").font(AtlasStyle.Scale.body)
                            Text("可选").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, SettingsMetrics.rowInset).frame(minHeight: SettingsMetrics.rowMinHeight).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityIdentifier("setup.key")
                if showsKey { SettingsDivider(); EBirdKeySettings(title: "eBird API 密钥") }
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
                Button("更换…") { Task { await choose(member) } }.buttonStyle(SettingsButtonStyle()).disabled(member.reading)
            }
            .padding(.horizontal, SettingsMetrics.rowInset).frame(minHeight: 64)
            .accessibilityElement(children: .contain).accessibilityIdentifier("setup.download")
        }
    }
    private var steps: some View {
        SetupCard {
            step(1, "在 eBird 申请下载自己的记录", "需要登录 eBird 账号", current: !setup.hasDownload) {
                Button { NSWorkspace.shared.open(AppModel.ebirdDownloadPage) } label: { HStack(spacing: 5) { Text("打开 eBird"); AtlasIcon(symbol: "arrow.up.right", size: 11) } }
                    .buttonStyle(SettingsButtonStyle(prominent: true)).accessibilityIdentifier("setup.ebird.open")
            }
            SettingsDivider()
            step(2, "等待 eBird 的邮件", "收到后按链接下载，之后可在首页继续") { EmptyView() }
            SettingsDivider()
            step(3, "选择下载的文件", alone ? setup.members.first?.fileProblem ?? "ZIP 或 CSV" : "ZIP 或 CSV", current: setup.hasDownload, problem: alone && setup.members.first?.fileProblem != nil) {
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
                Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(problem ? AtlasStyle.Palette.red : AtlasStyle.Palette.soft).lineLimit(1)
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
                SetupAvatar(id: member.id, code: setup.codes[member.id] ?? "", picture: member.picture, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(member.trimmed).font(AtlasStyle.Scale.body).lineLimit(1)
                    if let problem = member.fileProblem { Text(problem).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).lineLimit(1) }
                    else if let summary = member.summary { Text(summary.title).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if member.summary != nil { AtlasIcon(symbol: "checkmark.circle", size: 16).foregroundStyle(AtlasStyle.Palette.blue) }
                chooser(member)
            }
            .padding(.leading, 48).padding(.trailing, SettingsMetrics.rowInset).padding(.vertical, 9).frame(minHeight: SettingsMetrics.rowMinHeight)
        }
    }
    private func chooser(_ member: SetupModel.Member) -> some View {
        Button(member.reading ? "正在读取…" : member.file == nil ? "选择文件…" : "更换…") { Task { await choose(member) } }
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
            .accessibilityLabel("第 \(number) 步")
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
