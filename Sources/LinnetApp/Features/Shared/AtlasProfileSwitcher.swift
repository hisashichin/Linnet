import LinnetCore
import SwiftUI

/// A member as they show everywhere: their picture, else their feather.
struct PersonAvatarView: View {
    @EnvironmentObject private var model: AppModel
    let person: Person?
    var size: CGFloat = 28
    var body: some View {
        if let person, let picture = model.memberAvatars[person.id] { AvatarPicture(image: picture, size: size) }
        else if let person { FeatherAvatar(index: model.memberFeathers[person.id] ?? MemberFeather.pick(for: person.id, beside: []), size: size) }
        else {
            AtlasIcon(symbol: "person.2", size: size * 0.62).foregroundStyle(AtlasStyle.Palette.soft)
                .frame(width: size, height: size).background(Color.primary.opacity(0.07), in: .circle).accessibilityHidden(true)
        }
    }
}
struct AvatarPicture: View {
    let image: NSImage
    let size: CGFloat
    var body: some View { Image(nsImage: image).resizable().scaledToFill().frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true) }
}

struct AtlasProfileSwitcher: View {
    @EnvironmentObject private var model: AppModel
    private var available: Bool { model.snapshot != nil && !model.isActivatingLibrary && !model.isBusy }
    private var panelWidth: CGFloat { AtlasChoiceMenuMetrics.profileWidth(names: model.perspectivePeople.map(\.displayName)) }
    var body: some View {
        AtlasHoverMenuTrigger(title: L("切换成员，当前为 \(model.perspectiveName)"),
                              hint: L("展开当前资料库的成员，切换要查看的成员。"),
                              identifier: "perspective.menu", panelWidth: panelWidth,
                              buttonWidth: AtlasControlMetrics.profileButtonWidth, horizontalInset: 4,
                              available: available, resetID: model.snapshot?.root.path ?? "",
                              // Opens on a click: passing the pointer by on the way to the inspector toggle used to open it.
                              opensOnHover: false) {
            PersonAvatarView(person: model.currentPerspectivePerson, size: AtlasControlMetrics.avatarSize)
        } menuContent: { close in
            ProfileSelectionMenu(width: panelWidth, close: close).environmentObject(model)
        }
    }
}

private struct ProfileSelectionMenu: View {
    @EnvironmentObject private var model: AppModel
    let width: CGFloat
    let close: () -> Void
    @Environment(\.atlasFloatingMaximumHeight) private var maximumHeight
    @FocusState private var focusedID: String?
    @State private var keyboardFocus = false
    private var ids: [String] { model.perspectivePeople.map { $0.id.uuidString } }
    var body: some View {
        ScrollViewReader { scroll in
            AtlasScrollingList(rowHeight: AtlasChoiceMenuMetrics.rowHeight + AtlasChoiceMenuMetrics.rowSpacing) {
                VStack(spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                    ForEach(model.perspectivePeople) { row(person: $0) }
                }.padding(AtlasChoiceMenuMetrics.contentInset)
            }
            .frame(height: min(AtlasChoiceMenuMetrics.profileHeight(memberCount: model.perspectivePeople.count), maximumHeight))
            .onAppear { focusedID = model.selectedPersonID?.uuidString ?? ids.first }
            .onMoveCommand { direction in
                guard direction == .up || direction == .down, !ids.isEmpty else { return }
                keyboardFocus = true
                let current = focusedID.flatMap(ids.firstIndex(of:)) ?? 0
                focusedID = ids[(current + (direction == .down ? 1 : ids.count - 1)) % ids.count]
                scroll.scrollTo(focusedID)
            }
            .onKeyPress(.return) {
                guard let id = focusedID.flatMap(UUID.init(uuidString:)) else { return .ignored }
                choose(id); return .handled
            }
            .onKeyPress(.tab) { keyboardFocus = true; return .ignored }
        }.accessibilityElement(children: .contain).accessibilityLabel(L("切换成员"))
    }
    private func row(person: Person) -> some View {
        let id = person.id.uuidString, selected = model.selectedPersonID == person.id
        let title = person.displayName
        return AtlasChoiceMenuRow(title: title, selected: selected, keyboardFocused: keyboardFocus && focusedID == id,
                                  fullNameHint: AtlasChoiceMenuMetrics.nameIsTruncated(title, panelWidth: width), action: { choose(person.id) }) {
            PersonAvatarView(person: person, size: AtlasChoiceMenuMetrics.avatarSize)
        }
        .focusable().focused($focusedID, equals: id).focusEffectDisabled()
        .accessibilityIdentifier("perspective.option." + id).id(id)
    }
    private func choose(_ id: UUID) { model.choosePerspective(id); close() }
}
