import NatureAtlasCore
import SwiftUI

/// The pieces every page of 设置 is made of, written as the rest of the app is: a title row, then titled cards of rows
/// split by hairlines, a note under a card when one is needed. Controls are the app's own — a blue switch, a pill that
/// opens the app's floating menu, quiet pill buttons — never the system's grey pop-up buttons.
enum SettingsMetrics {
    static let rowInset: CGFloat = 14
    static let rowMinHeight: CGFloat = 48
    static let groupGap: CGFloat = 22
}

/// A page: its title (17), then the groups, whose own titles say what is in it.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(AtlasStyle.Scale.section).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) { content }.padding(.top, SettingsMetrics.groupGap)
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A titled card of rows, with an optional note under it. Rows are separated with `SettingsDivider`.
struct SettingsGroup<Content: View>: View {
    var title: String? = nil
    var note: String? = nil
    var identifier = ""
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(AtlasStyle.Scale.body.weight(.semibold)) }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            if let note {
                Text(note).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
    }
}

/// The hairline between two rows of a card, from the rows' text to their right edge.
struct SettingsDivider: View {
    var body: some View {
        Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1).padding(.horizontal, SettingsMetrics.rowInset)
    }
}

/// One setting: its name and, under it, what it is now or what it does; its controls on the right.
struct SettingsRow<Leading: View, Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var detailColor: Color = AtlasStyle.Palette.soft
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: AtlasStyle.Spacing.medium) {
            leading
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(AtlasStyle.Scale.body)
                if let detail {
                    Text(detail).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(detailColor)
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: AtlasStyle.Spacing.xs) { trailing }.fixedSize()
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 9)
        .frame(minHeight: SettingsMetrics.rowMinHeight)
        .accessibilityElement(children: .contain)
    }
}
extension SettingsRow where Leading == EmptyView {
    init(title: String, detail: String? = nil, detailColor: Color = AtlasStyle.Palette.soft, @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, detail: detail, detailColor: detailColor, leading: { EmptyView() }, trailing: trailing)
    }
}
extension SettingsRow where Leading == EmptyView, Trailing == EmptyView {
    init(title: String, detail: String? = nil, detailColor: Color = AtlasStyle.Palette.soft) {
        self.init(title: title, detail: detail, detailColor: detailColor, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// The words of a button that opens a web page: an arrow out after them.
struct SettingsLinkLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { HStack(spacing: 5) { Text(title); AtlasIcon(symbol: "arrow.up.right", size: 10) } }
}

/// A quiet pill: raised fill, 26 high; blue-tinted when it is the step to take.
struct SettingsButtonStyle: ButtonStyle {
    var prominent = false
    /// Removes something (a key, a token): red text on a faint red, asked once more before it acts.
    var destructive = false
    /// 22 high instead of 26, for rows set close together (a member's two folders).
    var compact = false
    func makeBody(configuration: Configuration) -> some View { PillLabel(configuration: configuration, prominent: prominent, destructive: destructive, compact: compact) }
    private struct PillLabel: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let destructive: Bool
        let compact: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .font(AtlasStyle.Scale.supporting.weight(.medium)).lineLimit(1)
                .foregroundStyle(destructive ? AtlasStyle.Palette.red : prominent ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink)
                .padding(.horizontal, compact ? 9 : 11).frame(height: compact ? 22 : 26)
                .background(background, in: .rect(cornerRadius: compact ? AtlasStyle.Radius.thumbnail : AtlasStyle.Radius.control))
                .contentShape(.rect)
                .opacity(enabled ? 1 : 0.45)
                .atlasToolbarHover { hovered = $0 }
                .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        }
        private var background: Color {
            if destructive { return AtlasStyle.Palette.red.opacity(configuration.isPressed ? 0.22 : hovered ? 0.16 : 0.1) }
            if prominent { return AtlasStyle.Palette.blue.opacity(configuration.isPressed ? 0.28 : hovered ? 0.22 : 0.14) }
            return AtlasStyle.Palette.ink.opacity(configuration.isPressed ? AtlasStyle.Fill.press : hovered ? AtlasStyle.Fill.hover : AtlasStyle.Fill.rest)
        }
    }
}

/// A button with a leading icon, in the settings pill.
struct SettingsIconLabel: View {
    let title: String
    let symbol: String
    var body: some View { HStack(spacing: 5) { AtlasIcon(symbol: symbol, size: 12); Text(title) } }
}

/// The app's switch: blue when on, a white knob that slides.
struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Knob(configuration: configuration) }
    private struct Knob: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            Button { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { configuration.isOn.toggle() } } label: {
                Capsule().fill(configuration.isOn ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink.opacity(0.16))
                    .frame(width: 36, height: 21)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 17, height: 17).shadow(color: .black.opacity(0.25), radius: 1, y: 1).padding(2)
                    }
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain).opacity(enabled ? 1 : 0.45)
            // Spoken as a system switch under the toggle's own name ("打开出行时自动识别和评星，开").
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
        }
    }
}

/// A choice: the current value in a pill with a down chevron; it opens the app's floating menu. A single choice closes it.
struct SettingsMenu<Menu: View>: View {
    let value: String
    var width: CGFloat = 220
    var identifier = ""
    /// Off for a menu that scrolls by itself.
    var scrolls = true
    @ViewBuilder var menu: (_ close: @escaping () -> Void) -> Menu
    @State private var presented = false
    var body: some View {
        Button { presented.toggle() } label: {
            HStack(spacing: 6) {
                Text(value).lineLimit(1)
                AtlasIcon(symbol: "chevron.down", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
            }
        }
        .buttonStyle(SettingsButtonStyle())
        .atlasFloatingMenu(isPresented: $presented, width: width) {
            Group { if scrolls { AtlasMenuList(rowHeight: AtlasPopoverStyle.rowHeight) { menu { presented = false } } } else { menu { presented = false } } }.padding(AtlasPopoverStyle.inset)
        }
        .accessibilityLabel(value).accessibilityIdentifier(identifier)
    }
}

/// Something that is in order: the blue circled check and a word or two.
struct SettingsStatus: View {
    let text: String
    var tint: Color = AtlasStyle.Palette.blue
    var symbol = "checkmark.circle"
    var body: some View {
        HStack(spacing: 5) { AtlasIcon(symbol: symbol, size: 12); Text(text).lineLimit(1) }
            .font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(tint)
    }
}

/// A row that opens more of itself in place: a chevron, its name, and what it holds once open.
struct SettingsDisclosure<Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var content: Content
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint).rotationEffect(.degrees(open ? 90 : 0))
                    Text(title).font(AtlasStyle.Scale.body)
                    Spacer(minLength: 8)
                    if let detail { Text(detail).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
                }
                .padding(.horizontal, SettingsMetrics.rowInset).frame(minHeight: SettingsMetrics.rowMinHeight).atlasHover().contentShape(.rect)
            }
            .buttonStyle(.plain)
            AtlasDrawer(open: open) {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsDivider()
                    content.padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 12)
                }
            }
        }
    }
}

/// A field written into a settings row: the raised fill, no system focus ring.
struct SettingsTextField: View {
    let placeholder: String
    @Binding var text: String
    var width: CGFloat = 220
    var monospaced = false
    /// Grows to this many lines as the text does.
    var lines = 1
    var onSubmit: () -> Void = {}
    var body: some View {
        TextField(placeholder, text: $text, axis: lines > 1 ? .vertical : .horizontal).lineLimit(1...lines).textFieldStyle(.plain)
            .font(monospaced ? AtlasStyle.Scale.body.monospacedDigit() : AtlasStyle.Scale.body)
            .padding(.horizontal, 10).padding(.vertical, lines > 1 ? 5 : 0).frame(width: width).frame(minHeight: 28, maxHeight: lines > 1 ? nil : 28)
            .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
            .onSubmit(onSubmit)
    }
}

/// The windows 设置 opens: the title and a line saying what the window is for, the content in the page's cards, and a
/// bar fixed at the foot with the window's buttons.
struct SettingsSheet<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String? = nil
    var width: CGFloat = 460
    /// Set for a window whose content is long (a list, a log); short forms size to their content and do not scroll.
    var height: CGFloat? = nil
    /// Set for a form that may be long: as high as its content, up to this, and then it scrolls.
    var maxHeight: CGFloat? = nil
    /// What the window is about, beside its title (the photo being edited).
    var picture: AnyView? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @Environment(\.colorScheme) private var scheme
    var body: some View { sheetBody.atlasLetsAppQuit() }
    private var sheetBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                picture
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(AtlasStyle.Scale.section).accessibilityAddTraits(.isHeader)
                    if let subtitle { Text(subtitle).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 4)
            if height != nil {
                ScrollView { content.padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: .infinity)
            } else if let maxHeight {
                FittingHeight(limit: maxHeight) {
                    ScrollView { content.padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 22).frame(maxWidth: .infinity, alignment: .leading) }
                        .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                content.padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 22).frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1)
            HStack(spacing: 10) { footer }.padding(.horizontal, 24).frame(height: 60)
        }
        .frame(width: width, height: height)
        .background(Color(nsColor: AtlasShellStyle.contentColor(scheme)))
        .foregroundStyle(AtlasStyle.Palette.ink)
        .tint(AtlasStyle.accent)
    }
}

/// 取消 on the left, 保存 on the right: the one blue button of an editing window. ⌘↩ saves, as in the system's own
/// windows, without the keys written beside the button.
struct SettingsSaveFooter: View {
    var saving = false
    var canSave = true
    let cancel: () -> Void
    let save: () -> Void
    var body: some View {
        Button(L("取消"), action: cancel).buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction).disabled(saving)
        Spacer()
        Button(saving ? L("正在保存…") : L("保存"), action: save).buttonStyle(SettingsButtonStyle(prominent: true))
            .keyboardShortcut(.return, modifiers: .command).disabled(saving || !canSave)
            .accessibilityIdentifier("settings.sheet.save")
    }
}

/// 完成 on the right: a window that only shows and acts in place.
struct SettingsDoneFooter: View {
    var disabled = false
    let done: () -> Void
    var body: some View {
        Spacer()
        Button(L("完成"), action: done).buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction).disabled(disabled)
            .accessibilityIdentifier("settings.sheet.done")
    }
}
