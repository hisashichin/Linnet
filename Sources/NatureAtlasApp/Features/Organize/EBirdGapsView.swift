import NatureAtlasCore
import SwiftUI

/// 整理's page of what could still be entered on eBird: outings made from photos, with what to fill in, and checklists that
/// lack birds the photos show. The person enters them there; importing MyEBirdData again takes them off the list.
struct EBirdGapsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var status = EBirdGapsStatus.shared
    @Environment(\.undoManager) private var undoManager
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    /// The outing whose card of what to enter is open.
    @State private var noting: String?
    private var names: OutingNames { OutingNames(preference: preference, common: model.outingsModel.commonNames) }

    var body: some View {
        let found = status.found
        ImportPage(step: nil) {
            ImportTitleRow(title: L("待补记到 eBird"), subtitle: Self.summary(found)) { EmptyView() }
        } content: {
            if found.count == 0 {
                VStack(spacing: AtlasStyle.Spacing.xs) {
                    AtlasIcon(symbol: "checkmark.circle", size: 22).foregroundStyle(AtlasStyle.Palette.faint)
                    Text(L("没有需要补记的内容")).font(AtlasStyle.Scale.cardTitle.weight(.semibold))
                }
                .frame(maxWidth: .infinity).padding(.vertical, AtlasStyle.Spacing.large)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card)).padding(.bottom, AtlasStyle.Spacing.medium)
            }
            if !found.unlisted.isEmpty {
                heading(L("没有清单"))
                ForEach(found.unlisted) { item in unlisted(item) }
            }
            if !found.incomplete.isEmpty {
                heading(L("清单缺少物种")).padding(.top, found.unlisted.isEmpty ? 0 : AtlasStyle.Spacing.small)
                ForEach(found.incomplete) { item in incomplete(item) }
            }
            if found.dismissed > 0 {
                HStack(spacing: AtlasStyle.Spacing.small) {
                    Text(L("\(found.dismissed) 项已设为不补记")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    Button(L("恢复")) { Task { await model.outingsModel.dismissGaps(nil, undoManager: undoManager) } }
                        .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.uturn.backward")).accessibilityIdentifier("gaps.restore")
                }
                .padding(.top, found.count == 0 ? 0 : AtlasStyle.Spacing.small)
            }
        }
        .task(id: model.selectedPersonID) { await model.outingsModel.readUnplaced(model) }
        .task(id: preference) { await model.outingsModel.loadNames(preference.language()) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.eBirdGaps")
    }

    /// "3 次出行没有清单 · 1 份清单缺少物种 · 导入补记后的清单会自动移除"
    static func summary(_ found: EBirdGaps) -> String {
        guard found.count > 0 else { return "" }
        return [found.unlisted.isEmpty ? nil : L("\(found.unlisted.count) 次出行没有清单"), found.incomplete.isEmpty ? nil : L("\(found.incomplete.count) 份清单缺少物种"), L("导入补记后的清单会自动移除")]
            .compactMap { $0 }.joined(separator: " · ")
    }
    static func title(_ outing: Outing) -> String {
        PhotoTimeline.fullDayTitle(outing.date) + (OutingText.time(outing).map { " · " + $0 } ?? "")
    }
    /// "月見湿地公園 · 5 种 · 7 张 · 还有 3 张未鉴定"
    static func detail(_ item: EBirdGaps.Item) -> String {
        let species = item.outing.species.filter { $0.uncountedAs == nil }.count
        let photos = [item.originals > 0 ? L("\(item.originals) 张") : nil, item.works > 0 ? L("成片 \(item.works) 张") : nil].compactMap { $0 }
        let what = item.missing.isEmpty ? [L("\(species) 种")] + photos + (item.unnamed > 0 ? [L("尚有 \(item.unnamed) 张未鉴定")] : []) : [L("照片中有、清单中没有的 \(item.missing.count) 种")]
        return ([shortPlaceName(item.outing.placeName)] + what).joined(separator: " · ")
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.soft).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
    }
    private func header(_ item: EBirdGaps.Item, @ViewBuilder _ action: () -> some View) -> some View {
        OrganizeGroupHeader(title: Self.title(item.outing), detail: Self.detail(item)) {
            Button(L("查看出行")) { model.openOuting(item.outing.id) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).fixedSize()
            action()
            GapMenu(dismiss: { Task { await model.outingsModel.dismissGaps(item.keys, undoManager: undoManager) } })
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(height: 1) }
    }

    private func unlisted(_ item: EBirdGaps.Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(item) {
                Button(L("补记到 eBird")) {
                    noting = item.id
                    // With photos still to name the list would be short: the card says so first, and eBird is one more click.
                    if item.unnamed == 0 { NSWorkspace.shared.open(EBirdNote.page) }
                }
                .buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.up.right")).fixedSize().accessibilityIdentifier("gaps.note")
            }
            AtlasDrawer(open: noting == item.id, gap: 10) {
                if let note = EBirdNote(item.outing, names: names) { EBirdNoteCard(note: note, unnamed: item.unnamed) { noting = nil } }
            }
        }
        .padding(.bottom, AtlasStyle.Spacing.small)
        .accessibilityElement(children: .contain).accessibilityIdentifier("gaps.unlisted")
    }
    private func incomplete(_ item: EBirdGaps.Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(item) {
                if let list = item.outing.checklists.first, let url = URL(string: "https://ebird.org/checklist/" + list.submissionID) {
                    Button(L("打开清单")) { NSWorkspace.shared.open(url) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.up.right")).fixedSize()
                        .accessibilityIdentifier("gaps.open")
                }
            }
            AtlasWrap {
                ForEach(item.missing) { species in
                    AtlasTypesetting.text(names.taxon(species.taxon, code: species.ebirdCode)).font(AtlasStyle.Scale.supporting).padding(.horizontal, 8).frame(height: 24)
                        .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.thumbnail))
                        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.thumbnail).strokeBorder(AtlasStyle.Palette.ink.opacity(0.1), lineWidth: 0.5) }
                }
            }
        }
        .padding(.bottom, AtlasStyle.Spacing.small)
        .accessibilityElement(children: .contain).accessibilityIdentifier("gaps.incomplete")
    }
}

/// The rare thing to do with one: to leave it alone.
private struct GapMenu: View {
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
