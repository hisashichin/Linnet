import LinnetCore
import SwiftUI

/// The two ways an outing begins, on a page that has nothing else to show: always the photos first, as on 添加.
struct BeginButtons: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Button(L("添加照片")) { Task { await model.choosePhotosToAdd() } }.buttonStyle(AtlasTintedButtonStyle(role: .main)).disabled(model.isBusy).accessibilityIdentifier("begin.photos")
        Button(L("导入 eBird 清单")) { Task { await model.chooseObservationCSV() } }.buttonStyle(AtlasTintedButtonStyle(role: .main)).disabled(model.isBusy).accessibilityIdentifier("begin.checklist")
    }
}

/// What is left to do before a page has something to show. One thing only, the next: photos that are there are put in outings, then
/// identified; asking for more of them would be asking for what was done.
enum NothingYetStep: Equatable {
    case begin
    /// Photos are on their way in: asking for some would read as though they were not.
    case adding(photos: Int)
    case place(photos: Int)
    case identify(photos: Int, next: OutingKey)
    static func of(held: OutingsModel.Held, unplaced: Int, adding: Int? = nil) -> Self {
        if let adding { return .adding(photos: adding) }
        if let next = held.next, held.waiting > 0 { return .identify(photos: held.waiting, next: next) }
        return unplaced > 0 ? .place(photos: unplaced) : .begin
    }
}

/// 图鉴, 统计 and the home page while they hold nothing.
struct NothingYet: View {
    let title: String
    let symbol: String
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var unplaced = UnplacedStatus.shared
    @ObservedObject private var copy = PhotoCopyStatus.shared
    @State private var step: NothingYetStep?
    var body: some View {
        Group {
            switch step {
            case nil: Color.clear
            case .adding(let photos): BrowseEmptyState(title: title, symbol: symbol, message: L("正在添加 \(photos) 张照片")) {}
            case .begin: BrowseEmptyState(title: title, symbol: symbol, message: L("添加照片并鉴定，或导入 eBird 清单")) { BeginButtons() }
            case .place(let photos):
                BrowseEmptyState(title: title, symbol: symbol, message: L("\(photos) 张照片尚未归入出行，归入后即可鉴定")) {
                    Button(L("创建出行")) { model.openUnplacedPhotos() }.buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).disabled(model.holdsPageActions).accessibilityIdentifier("begin.place")
                }
            case .identify(let photos, let next):
                BrowseEmptyState(title: title, symbol: symbol, message: L("\(photos) 张照片待鉴定，确认的鸟种计入图鉴")) {
                    Button(L("继续鉴定")) { model.outingRequest = .desk(next); model.navigate(to: .outings) }.buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "arrow.right")).disabled(model.holdsPageActions).accessibilityIdentifier("begin.identify")
                }
            }
        }
        .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)|\(model.originalsRevision)|\(copy.isAdding)") {
            guard let person = model.selectedPersonID else { return }
            await model.outingsModel.load(model, detail: false); await model.outingsModel.readUnplaced(model, writes: false)
            let held = await model.outingsModel.held(by: person)
            if !Task.isCancelled { step = .of(held: held, unplaced: unplaced.found.waitingCount, adding: copy.isAdding ? copy.days?.count ?? copy.pending?.photoCount : nil) }
        }
    }
}

extension AppModel {
    /// Where photos of no outing become one: the outings page is that list while there is none yet.
    func openUnplacedPhotos() { if outingsModel.outings.isEmpty { navigate(to: .outings) } else { openOrganize(.unplacedPhotos) } }
}
