import LinnetCore
import SwiftUI

/// What to enter on eBird for an outing made from photos, filled in the way eBird asks for a list built from old photographs:
/// the Historical protocol, not a complete checklist, and X where the number of birds is not known.
struct EBirdNote: Equatable {
    /// eBird's own page for a new checklist. No address that fills in the day or the birds is documented, so they are listed here.
    static let page = URL(string: "https://ebird.org/submit")!
    static let protocolName = "Historical"
    /// The place's name, or where the photos were taken when it has none.
    let place: String
    /// Neither a name nor coordinates: nothing worth copying to eBird.
    let unplaced: Bool
    let date: String
    let start: String
    let species: [String]

    init?(_ outing: Outing, names: OutingNames) {
        guard let made = outing.fromPhotos else { return nil }
        if made.name.isEmpty, let latitude = made.latitude, let longitude = made.longitude { place = String(format: "%.5f, %.5f", latitude, longitude) } else { place = outing.placeName }
        unplaced = made.name.isEmpty && (made.latitude == nil || made.longitude == nil)
        date = OutingText.full(outing.date); start = made.start
        species = outing.species.filter { $0.uncountedAs == nil }.map(names.species)
    }
}

/// Opened by 补记到 eBird on the outing's banner: the browser shows eBird's page, and this stays here to copy from.
/// Nothing is sent: the person enters and submits it there.
struct EBirdNoteCard: View {
    let note: EBirdNote
    /// Photos of the outing nobody has named yet.
    let unnamed: Int
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(L("eBird 填写内容")).font(AtlasStyle.Scale.body.weight(.semibold))
                if unnamed > 0 { Text(L("尚有 \(unnamed) 张未鉴定，建议完成鉴定后再补记")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).lineLimit(1) }
                Spacer(minLength: 8)
                Button(L("打开 eBird")) { NSWorkspace.shared.open(EBirdNote.page) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.up.right")).accessibilityIdentifier("outings.ebird.open")
                AtlasCloseButton(title: L("收起"), action: close).accessibilityIdentifier("outings.ebird.close")
            }
            .padding(.bottom, 6)
            row(L("地点"), note.place, copies: note.unplaced ? nil : note.place, first: true)
            row(L("日期"), note.date)
            row(L("观察类型"), EBirdNote.protocolName)
            row(L("开始时间"), note.start, hint: L("第一张照片的时间，不确定时可留空"))
            if note.species.isEmpty { row(L("物种"), L("尚未鉴定")) }
            else { row(L("物种"), note.species.joined(separator: L("、")), hint: L("数量不确定时填写 X"), copies: note.species.joined(separator: "\n")) }
            row(L("完整清单", as: "field"), L("否"))
            row(L("备注"), L("根据照片补记"), copies: L("根据照片补记"))
            Text(L("补记后重新导入 MyEBirdData，清单将取代本次出行，照片和鉴定保留。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.ebird")
    }

    private func row(_ title: String, _ value: String, hint: String? = nil, copies text: String? = nil, first: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(AtlasStyle.Palette.soft).frame(width: InterfaceLanguage.current == .chinese ? 84 : 136, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(value).monospacedDigit().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let hint { Text(hint).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            if let text { CopyButton(text: text, title: title) }
        }
        .font(AtlasStyle.Scale.body).padding(.vertical, 7)
        .overlay(alignment: .top) { if !first { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1) } }
    }
}

/// Says 已拷贝 for a moment in its own place.
private struct CopyButton: View {
    let text: String
    let title: String
    @State private var copied = false
    var body: some View {
        Button(copied ? L("已拷贝") : L("拷贝")) {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true
        }
        .buttonStyle(SettingsButtonStyle(compact: true)).fixedSize().accessibilityLabel(L("拷贝") + title)
        .task(id: copied) { guard copied else { return }; try? await Task.sleep(for: .seconds(1.6)); copied = false }
    }
}

/// The rare thing to do with what eBird lacks of an outing: to leave it alone.
struct GapMenu: View {
    let dismiss: () -> Void
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            AtlasIcon(symbol: "ellipsis.circle", size: 15).foregroundStyle(AtlasStyle.Palette.soft).frame(width: 28, height: 28).contentShape(.circle)
        }
        .buttonStyle(.plain).atlasHover(radius: 14).atlasTooltip(L("更多")).accessibilityLabel(L("更多")).accessibilityIdentifier("gaps.more")
        .atlasFloatingMenu(isPresented: $open, width: 180) {
            AtlasMenuRow(title: L("不补记此项")) { open = false; dismiss() }.padding(AtlasPopoverStyle.inset)
        }
    }
}
