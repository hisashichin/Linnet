import NatureAtlasCore
import SwiftUI

/// 待核对: what the app cannot settle by itself about a species, in one sentence with one button that leads to where it is
/// settled. On the species page it is a line under the title card; on the atlas, the list behind "N 种待核对", which also
/// holds species that have no number yet and so no page.
extension LifeDexQuestion {
    var reason: String {
        switch kind {
        case .captureTimeMissing: L("照片缺少拍摄时间，无法确定首见日期")
        case .captureDateConflict: L("照片记录的拍摄日期前后不一致")
        case .photoMissing: L("找不到照片文件，暂不计入")
        case .taxonomyChanged: L("eBird 的分类有变更，请在 eBird 中确认这些记录的物种")
        case .nameMismatch: L("记录的名称与物种不一致")
        }
    }
    /// For the list, where a row has less room.
    var shortReason: String { kind == .taxonomyChanged ? L("eBird 的分类有变更，需确认物种") : reason }
    var answer: String {
        switch kind {
        case .captureTimeMissing: L("补充拍摄时间")
        case .captureDateConflict: L("修正拍摄时间")
        case .photoMissing: L("查看缺失的成片")
        case .taxonomyChanged: L("查看清单")
        case .nameMismatch: L("前往对照")
        }
    }
}

extension AppModel {
    /// Where a question is settled.
    func answer(_ kind: LifeDexQuestion.Kind, photoID: UUID?, openSettings: (AtlasSettingsCategory) -> Void) {
        switch kind {
        case .captureTimeMissing, .captureDateConflict:
            if let photoID { Task { await editSelectedPhotos(ids: [photoID], correctsCapture: true) } }
        case .photoMissing: openOrganize(.missingWorks)
        case .nameMismatch: openOrganize(.mappings)
        case .taxonomyChanged:
            // 设置 › 物种资料 lists the reviews with the checklists to change on eBird.
            openSettings(.taxonomy)
        }
    }
}

/// The line under a species page's title card.
struct LifeDexQuestionNotice: View {
    let question: LifeDexQuestion
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasOpenSettings) private var openSettings
    var body: some View {
        let tint = AtlasStyle.Palette.amber
        HStack(alignment: .center, spacing: 14) {
            AtlasIcon(symbol: "exclamationmark.triangle", size: 15).foregroundStyle(AtlasStyle.Palette.text(on: tint))
            VStack(alignment: .leading, spacing: 3) {
                Text(question.reason).font(AtlasStyle.Scale.body.weight(.medium))
                Text(L("确认前，记录保持不变")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            Spacer(minLength: 8)
            Button(question.answer) { model.answer(question.kind, photoID: question.photoID) { openSettings($0) } }.buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right"))
                .disabled(model.isBusy).accessibilityIdentifier("lifedex.question.answer")
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(tint.opacity(0.10), in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("lifedex.question")
    }
}

/// "2 种待核对" on the atlas and the list it opens: a row a species, pressed anywhere to go and settle it.
struct LifeDexQuestionsButton: View {
    @ObservedObject var browser: LifeDexBrowserModel
    let preference: SpeciesNamePreference
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasOpenSettings) private var openSettings
    @State private var open = false
    private static let rowHeight: CGFloat = 56, shown: CGFloat = 6.5
    var body: some View {
        let questions = browser.openQuestions
        Button(L("\(questions.count) 种待核对")) { open.toggle() }
            .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "chevron.down")).monospacedDigit()
            .disabled(model.isBusy).accessibilityIdentifier("lifedex.questions")
            .atlasFloatingMenu(isPresented: $open, width: 420) {
                AtlasScrollingList(rowHeight: Self.rowHeight, unit: L("种")) { ForEach(questions) { row($0) } }
                .frame(height: min(CGFloat(questions.count), Self.shown) * Self.rowHeight)
                .padding(AtlasPopoverStyle.inset)
                // The menu is drawn in its own window, which has nothing of the page's.
                .environmentObject(model)
            }
    }
    private func row(_ question: LifeDexQuestion) -> some View {
        let name = browser.names(question.taxon, preference: preference)
        return Button { open = false; model.answer(question.kind, photoID: question.photoID) { openSettings($0) } } label: {
            HStack(spacing: 11) {
                picture(question).frame(width: 40, height: 40).clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        AtlasTypesetting.text(name.primary).font(AtlasStyle.Scale.body.weight(.medium)).italic(name.primaryIsScientific)
                        Text(question.number.map { String(format: "No. %04d", $0) } ?? L("未编号")).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.faint)
                    }
                    Text(question.shortReason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 4) { Text(question.answer); AtlasIcon(symbol: "arrow.right", size: 10) }
                    .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.amberText).fixedSize()
            }
            .padding(.horizontal, 9).frame(height: Self.rowHeight).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(kind: .row, radius: AtlasPopoverStyle.rowRadius))
        .accessibilityLabel(name.primary + L("，") + question.shortReason).accessibilityHint(question.answer).accessibilityIdentifier("lifedex.questions.row")
    }
    @ViewBuilder private func picture(_ question: LifeDexQuestion) -> some View {
        if question.kind != .photoMissing, let photo = question.photoID ?? browser.cards.first(where: { $0.id == question.taxon.id })?.representativePhoto?.id {
            Color.clear.overlay { StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: 160, focus: .card) }.clipped()
        } else {
            ZStack { AtlasStyle.Palette.ink.opacity(0.06); AtlasIcon(symbol: "bird", size: 18).foregroundStyle(AtlasStyle.Palette.faint) }
        }
    }
}
