import NatureAtlasCore
import SwiftUI

struct PersonAvatarView: View {
    let person: Person?
    var image: Image?
    var size: CGFloat = 28
    private var color: Color {
        guard let id = person?.id else { return .secondary }
        return Self.color(id)
    }
    /// A member's colour, from their ID.
    static func color(_ id: UUID) -> Color {
        Color(hue: Double(hue(id)) / 360, saturation: 0.37, brightness: 0.69)
    }
    static func hue(_ id: UUID) -> Int { id.uuidString.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 } }
    var body: some View {
        ZStack {
            Circle().fill(person == nil ? Color.primary.opacity(0.07) : color)
            if let image, person != nil { image.resizable().scaledToFill() }
            else if let person {
                AvatarLetters(text: person.avatarInitials, size: size)
            } else { AtlasIcon(symbol: "person.2", size: size * 0.62).foregroundStyle(AtlasStyle.Palette.soft) }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
    }
}

/// A member's code on their avatar: up to three letters at one size, more of them smaller, so six still fit.
struct AvatarLetters: View {
    let text: String
    let size: CGFloat
    var body: some View {
        // From four letters they are a little bolder; four keep some room at the sides, more reach almost to the edge on a
        // small avatar, or they could not be read at 26 points.
        let count = text.count
        Text(text).font(.system(size: size * (count > 4 ? 0.28 : count > 3 ? 0.255 : 0.37), weight: count > 3 ? .semibold : .medium))
            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.45)
            .padding(.horizontal, size * (count > 4 && size < 40 ? 0.03 : count == 4 ? 0.11 : 0.08))
    }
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
            PersonAvatarView(person: model.currentPerspectivePerson,
                             image: model.currentPerspectivePerson.flatMap { model.memberAvatars[$0.id] }.map(Image.init(nsImage:)),
                             size: AtlasControlMetrics.avatarSize)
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
            PersonAvatarView(person: person, image: model.memberAvatars[person.id].map(Image.init(nsImage:)), size: AtlasChoiceMenuMetrics.avatarSize)
        }
        .focusable().focused($focusedID, equals: id).focusEffectDisabled()
        .accessibilityIdentifier("perspective.option." + id).id(id)
    }
    private func choose(_ id: UUID) { model.choosePerspective(id); close() }
}
