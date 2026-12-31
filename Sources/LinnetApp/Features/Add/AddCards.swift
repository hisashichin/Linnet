import Foundation
import LinnetCore
import SwiftUI

/// The memory cards in the Mac. One put in is spoken of at once, beside 添加 in the rail, on whatever page the person is; until
/// they have added from a card once, only that it is there, as macOS asks before an app may look into it.
@MainActor final class CardWatch: ObservableObject {
    static let shared = CardWatch()
    struct Card: Identifiable, Equatable {
        let card: MemoryCard
        /// Nil until it may be read.
        var count: MemoryCard.Count?
        var id: String { card.id }
        /// "1172 张新照片", with those added before; nil while not known.
        var told: String? {
            guard let count else { return nil }
            if count.new == 0 { return count.already == 0 ? L("没有照片") : L("\(count.already) 张照片均已添加过") }
            return L("\(count.new) 张新照片") + (count.already > 0 ? " · " + L("另有 \(count.already) 张已添加过") : "")
        }
    }
    @Published private(set) var cards: [Card] = []
    /// Answered, either way, for as long as the card stays in.
    @Published private(set) var answered: Set<String> = []
    static let readableKey = "cards.readable"
    private let defaults: UserDefaults
    private let find: () async -> [MemoryCard]
    private var looks = 0, recounts = false
    /// Not on the main thread: a network disk that does not answer would hold the window up.
    init(defaults: UserDefaults = .standard, find: @escaping () async -> [MemoryCard] = { await Task.detached(priority: .utility) { MemoryCard.connected() }.value }) {
        self.defaults = defaults; self.find = find
    }
    /// macOS was asked and said no: what can be done stands on 添加 until that page is left.
    @Published var wasRefused = false
    /// The person let the app read a card before.
    private(set) var isReadable: Bool { get { defaults.bool(forKey: Self.readableKey) } set { defaults.set(newValue, forKey: Self.readableKey) } }

    /// The one to speak of: not answered yet, and with something new on it as far as is known.
    var asked: Card? { cards.first { !answered.contains($0.id) && $0.count?.new != 0 } }

    /// Looks which cards are in. `counts`: also counts again what is new on those known, as after photos were added or for another member.
    func look(in app: AppModel, counts: Bool = false) async {
        looks += 1; recounts = recounts || counts
        let turn = looks, now = await find(), ids = Set(now.map(\.id))
        guard turn == looks else { return }
        if !answered.isSubset(of: ids) { answered.formIntersection(ids) }
        if cards.contains(where: { !ids.contains($0.id) }) { cards.removeAll { !ids.contains($0.id) } }
        guard !now.isEmpty else { return }
        let recounts = recounts, root = app.addingPersonID.flatMap(app.originalsFolder), works = app.addingPersonID.flatMap(app.worksFolder)
        var known: [OriginalPhoto]?
        for card in now where recounts || !cards.contains(where: { $0.id == card.id }) {
            var count: MemoryCard.Count?
            if isReadable {
                if known == nil, let root { known = await OriginalsCache.shared(root: root).photos() }
                let photos = known ?? []
                do { count = try await Task.detached(priority: .utility) { MemoryCard.count(try card.shots(), in: root, works: works, known: photos) }.value } catch { isReadable = false }
            }
            guard turn == looks else { return }
            if let index = cards.firstIndex(where: { $0.id == card.id }) { cards[index].count = count } else { cards.append(Card(card: card, count: count)) }
        }
        self.recounts = false
    }
    func answer(_ card: Card) { answered.insert(card.id) }

    /// Whether the card can be read: the first time, macOS asks the person now, after their own click.
    func opens(_ card: Card) async -> Bool {
        let card = card.card
        isReadable = await Task.detached(priority: .userInitiated) { (try? FileManager.default.contentsOfDirectory(atPath: card.root.appendingPathComponent("DCIM").path)) != nil }.value
        return isReadable
    }
}

extension AppModel {
    /// 添加照片 on a card: the check page, with everything on it.
    func addPhotos(from card: CardWatch.Card, watch: CardWatch = .shared) async {
        let status = PhotoCopyStatus.shared
        guard !isBusy, status.isFree else { return }
        watch.answer(card); watch.wasRefused = false
        // While macOS asks, the page says that the card is being read.
        let stop = status.beginReading(.dropped, followsBatch: showsPhotosFlow); openOrganize(.photos(.dropped))
        // The page is left as soon as nothing is being read, so there is no moment of that between asking and reading.
        defer { status.endReading(stop) }
        let opens = await watch.opens(card)
        guard !stop.isSet else { return }
        guard opens else {
            status.endReading(stop)
            showAddPage()
            // Said on the page: it is two things one can do, too long to read off a strip that lies over it.
            watch.wasRefused = true; return
        }
        await offerPhotoCopy([card.card.root], kind: .dropped, goesOn: stop)
    }
}

/// Beside 添加 in the rail when a card is put in, until it is answered or taken out.
struct CardPrompt: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var watch = CardWatch.shared
    @ObservedObject private var copy = PhotoCopyStatus.shared
    @ObservedObject private var anchors = RailAnchors.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: CGFloat = 104
    private static let width: CGFloat = 272

    /// Not over the introduction, the year in review or a photo filling the screen, nor while another batch is being added; the
    /// page 添加 opens on has a line for it.
    private var shown: CardWatch.Card? {
        guard model.snapshot != nil, model.tourStep == nil, model.review == nil, !model.isPhotoImmersive, copy.isFree,
              !(model.selection == .inbox && model.organizeSection == nil) else { return nil }
        return watch.asked
    }
    var body: some View {
        GeometryReader { space in
            let origin = space.frame(in: .global).origin
            if let card = shown, let icon = anchors.frames[.inbox] {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("存储卡已连接")).font(AtlasStyle.Scale.cardTitle).accessibilityAddTraits(.isHeader)
                    let line = [card.card.name.isEmpty ? nil : card.card.name, card.count.map { L("\($0.new) 张新照片") }].compactMap { $0 }.joined(separator: " · ")
                    if !line.isEmpty { Text(line).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.middle).padding(.top, 4) }
                    HStack(spacing: 8) {
                        Button(L("添加照片")) { Task { await model.addPhotos(from: card) } }.buttonStyle(SettingsButtonStyle(prominent: true)).disabled(model.isBusy).accessibilityIdentifier("card.add")
                        Button(L("不添加")) { watch.answer(card) }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("card.decline")
                    }
                    .padding(.top, 12)
                }
                .foregroundStyle(AtlasStyle.Palette.ink)
                .padding(16).frame(width: Self.width, alignment: .leading)
                .modifier(AtlasFloatingSurface(radius: AtlasPopoverStyle.menuRadius))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                // Its middle level with the icon's.
                .offset(x: icon.maxX - origin.x + 9, y: max(8, min(icon.midY - origin.y - height / 2, space.size.height - height - 12)))
                .transition(.opacity)
                .accessibilityElement(children: .contain).accessibilityIdentifier("card.prompt")
            }
        }
        // Gone at once where the page itself changes to 添加: fading, its words lay over the page's for a moment.
        .animation(model.selection == .inbox ? nil : AtlasStyle.Motion.curve(AtlasStyle.Motion.turn, reduceMotion: reduceMotion), value: shown?.id)
    }
}

/// A card on the page 添加 opens on, before everything else: what one most likely came for.
struct AddCardStrip: View {
    @EnvironmentObject private var model: AppModel
    let card: CardWatch.Card
    var body: some View {
        let waits = card.count?.new != 0
        AddStrip(title: card.card.name.isEmpty ? L("存储卡") : L("存储卡 \(card.card.name)"), detail: card.told ?? "") {
            AtlasIcon(symbol: "camera", size: 18).foregroundStyle(AtlasStyle.Palette.blue).frame(width: 40, height: 40)
                .background(AtlasStyle.Palette.blue.opacity(0.14), in: .rect(cornerRadius: AtlasStyle.Radius.control)).padding(.trailing, -6).accessibilityHidden(true)
        } actions: {
            if waits { Button(L("添加照片")) { Task { await model.addPhotos(from: card) } }.buttonStyle(.addPill(.main)).disabled(model.isBusy).accessibilityIdentifier("add.card") }
        }
        .overlay { if waits { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card, style: .continuous).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 1.5) } }
    }
}
