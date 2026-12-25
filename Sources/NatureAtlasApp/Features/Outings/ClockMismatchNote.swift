import NatureAtlasCore
import SwiftUI

/// Under the steps, where an outing's photos and its checklist are hours apart (2026-12-25, chosen by the person from pictures):
/// how far, and both ways to put it right. It does not say which of the two is wrong, only what a phone's photos point to.
struct ClockMismatchNote: View {
    let found: ClockMismatch
    let model: AppModel
    let correct: (Int) -> Void
    let ignore: () -> Void
    @State private var correcting = false
    /// Its checklist was opened on eBird: what brings the change here is the next import.
    @State private var onEBird = false

    var body: some View {
        // On a narrow page the buttons stand under the words.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AtlasStyle.Spacing.small) { icon; words.fixedSize(); Spacer(minLength: 8); buttons.fixedSize() }
            HStack(alignment: .top, spacing: AtlasStyle.Spacing.small) {
                icon.padding(.top, 1)
                VStack(alignment: .leading, spacing: 10) { words.fixedSize(horizontal: false, vertical: true); buttons }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(AtlasStyle.Palette.amber.opacity(0.10), in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.clock")
    }
    private var icon: some View { AtlasIcon(symbol: "exclamationmark.triangle", size: 15).foregroundStyle(AtlasStyle.Palette.amberText) }
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.title(found)).font(AtlasStyle.Scale.body.weight(.semibold))
            Text(onEBird ? L("在 eBird 中修改并重新导入清单后，本次出行将随之更新") : Self.detail(found, name: model.cameraName)).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
        }
    }
    private var buttons: some View {
        HStack(spacing: 8) {
            if onEBird {
                Button(L("导入 eBird 清单")) { Task { await model.chooseObservationCSV() } }.buttonStyle(AtlasTintedButtonStyle(role: .pending)).disabled(model.isBusy).accessibilityIdentifier("outings.clock.import")
            } else {
                Button(L("修正照片时间…")) { correcting.toggle() }.buttonStyle(AtlasTintedButtonStyle(role: .pending)).accessibilityIdentifier("outings.clock.correct")
                    .atlasFloatingMenu(isPresented: $correcting, width: CameraClockEditor.width) {
                        if let camera = CameraTimes.together(found.cameras) {
                            CameraClockEditor(camera: camera, suggested: (camera.shift ?? 0) + found.shift, close: { correcting = false }) { shift in correcting = false; correct(shift) }.environmentObject(model)
                        }
                    }
                Button(L("修改清单")) { if let url = URL(string: "https://ebird.org/checklist/" + found.checklist) { NSWorkspace.shared.open(url); onEBird = true } }
                    .buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.up.right")).accessibilityIdentifier("outings.clock.checklist")
            }
            Button(L("忽略"), action: ignore).buttonStyle(AtlasTintedButtonStyle()).accessibilityIdentifier("outings.clock.ignore")
        }
    }

    static func title(_ found: ClockMismatch) -> String {
        let title = L("照片与清单时间相差 \(CaptureClocks.amount(found.shift))")
        return switch found.suspect { case .camera: title + " · " + L("疑似相机时间有误"); case .checklist: title + " · " + L("疑似清单时间有误"); case nil: title }
    }
    static func detail(_ found: ClockMismatch, name: (CameraTimes) -> String) -> String {
        guard let camera = CameraTimes.together(found.cameras) else { return "" }
        let text = L("\(found.cameras.map(name).joined(separator: L("、"))) 拍摄 \(CaptureClocks.hours(camera)) · 清单 \(found.start)–\(found.end)")
        guard let phone = found.phone else { return text }
        return text + " · " + (found.suspect == .camera ? L("\(name(phone)) 与清单一致") : L("\(name(phone)) 与相机一致"))
    }
}
