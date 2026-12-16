import NatureAtlasCore
import SwiftUI

/// 编辑成员: the avatar at the top with the way to change it, then the name and the file-name code, then whether the person
/// is offered when importing. Written as 设置's pages are.
struct PersonEditorView: View {
    let person: Person?
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var input: PersonInput
    @State private var saving = false
    @State private var error: String?
    @State private var photos: Int?
    @State private var editingAvatar = false

    init(person: Person?) {
        self.person = person
        _input = State(initialValue: person.map(PersonInput.init) ?? PersonInput())
    }

    var body: some View {
        SettingsSheet(title: person == nil ? "添加成员" : "编辑成员",
                      subtitle: person.map { $0.displayName + (photos.map { " · 拍摄 \($0) 张成片" } ?? "") } ?? "拍摄者的名字和代码") {
            VStack(alignment: .leading, spacing: 16) {
                if let person {
                    HStack(spacing: 14) {
                        PersonAvatarView(person: person, image: model.memberAvatars[person.id].map(Image.init(nsImage:)), size: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("头像").font(AtlasStyle.Scale.body)
                            Text("显示在窗口右上角和成员列表中").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                        }
                        Spacer(minLength: 8)
                        Button { editingAvatar = true } label: { SettingsIconLabel(title: "更换头像…", symbol: "photo") }
                            .buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("person.avatar.open")
                    }
                }
                SettingsGroup {
                    SettingsRow(title: "名字") { SettingsTextField(placeholder: "名字", text: $input.displayName, onSubmit: save) }
                    SettingsDivider()
                    SettingsRow(title: "代码", detail: "显示在头像上，最多 6 位英文字母或数字") {
                        SettingsTextField(placeholder: codeHint, text: Binding(get: { input.photographerCode }, set: { if $0 != input.photographerCode { input.photographerCode = PersonCode.typed($0) } }), width: 110, monospaced: true, onSubmit: save)
                    }
                }
                SettingsGroup {
                    SettingsRow(title: "启用", detail: "停用后导入时不再可选，已有资料保留") {
                        Toggle("启用", isOn: $input.isActive).labelsHidden().toggleStyle(SettingsSwitchStyle())
                    }
                }
                if let error { SettingsError(text: error) }
            }
            .disabled(saving)
        } footer: {
            SettingsSaveFooter(saving: saving, canSave: !input.displayName.trimmingCharacters(in: .whitespaces).isEmpty, cancel: { dismiss() }, save: save)
        }
        .interactiveDismissDisabled(saving)
        .task { if let person { photos = (try? await model.workspace.library().photographerPhotoCounts())?[person.id] ?? 0 } }
        .sheet(isPresented: $editingAvatar) { if let person { PersonAvatarEditor(person: person) } }
    }

    /// Left empty, the code is the one the name gives.
    private var codeHint: String { PersonCode.suggested(for: input.displayName, taken: (model.snapshot?.people ?? []).filter { $0.id != person?.id }.map(\.photographerCode)) }

    private func save() {
        guard !saving else { return }
        saving = true; error = nil
        if input.photographerCode.trimmingCharacters(in: .whitespaces).isEmpty { input.photographerCode = codeHint }
        Task {
            do { try await model.savePerson(input, existing: person); dismiss() } catch { self.error = model.describe(error) }
            saving = false
        }
    }
}

/// 编辑设备: the name and code can change; the EXIF make and model it is recognised by are shown, not typed, since they
/// come from the photos.
struct CameraEditorView: View {
    let camera: CameraDevice?
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var input: CameraDeviceInput
    @State private var saving = false
    @State private var error: String?
    @State private var photos: Int?

    init(camera: CameraDevice?) {
        self.camera = camera
        _input = State(initialValue: camera.map(CameraDeviceInput.init) ?? CameraDeviceInput())
    }

    var body: some View {
        let identities = model.snapshot?.aliases.filter { $0.cameraDeviceID == camera?.id } ?? []
        SettingsSheet(title: "编辑设备", subtitle: (camera?.displayName ?? "") + (photos.map { " · 拍摄 \($0) 张成片" } ?? "")) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsGroup {
                    SettingsRow(title: "名称") { SettingsTextField(placeholder: "例如 Nikon Zf", text: $input.displayName, onSubmit: save) }
                    SettingsDivider()
                    SettingsRow(title: "代码", detail: "1–12 位英文字母或数字") {
                        SettingsTextField(placeholder: "ZF", text: $input.code, width: 110, monospaced: true, onSubmit: save)
                    }
                }
                SettingsGroup(title: "识别依据") {
                    if identities.isEmpty {
                        SettingsRow(title: [input.manufacturer, input.model].filter { !$0.isEmpty }.joined(separator: " · ").isEmpty ? "未记录" : [input.manufacturer, input.model].filter { !$0.isEmpty }.joined(separator: " · "),
                                    detail: "按照片中相机信息的厂商与型号识别为这台设备")
                    }
                    ForEach(Array(identities.enumerated()), id: \.element.id) { index, alias in
                        if index > 0 { SettingsDivider() }
                        SettingsRow(title: alias.rawMake + " · " + alias.rawModel, detail: index == 0 ? "按照片中相机信息的厂商与型号识别为这台设备" : nil)
                    }
                }
                SettingsGroup {
                    SettingsRow(title: "启用", detail: "停用后导入时不再自动对应到这台设备") {
                        Toggle("启用", isOn: $input.isActive).labelsHidden().toggleStyle(SettingsSwitchStyle())
                    }
                }
                if let error { SettingsError(text: error) }
            }
            .disabled(saving)
        } footer: {
            SettingsSaveFooter(saving: saving, canSave: !input.displayName.trimmingCharacters(in: .whitespaces).isEmpty, cancel: { dismiss() }, save: save)
        }
        .interactiveDismissDisabled(saving)
        .task { if let camera { photos = (try? await model.workspace.library().cameraPhotoCounts())?[camera.id] ?? 0 } }
    }

    private func save() {
        guard !saving else { return }
        saving = true; error = nil
        Task {
            do { try await model.saveCamera(input, existing: camera); dismiss() } catch { self.error = model.describe(error) }
            saving = false
        }
    }
}

/// A failure under a window's cards: the amber triangle and the sentence.
struct SettingsError: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            AtlasIcon(symbol: "exclamationmark.triangle", size: 12)
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText)
    }
}
