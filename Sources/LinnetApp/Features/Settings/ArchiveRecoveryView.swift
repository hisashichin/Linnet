import AppKit
import LinnetCore
import SwiftUI

/// 已作废与已移除: everything taken out of the archive stays listed here and can come back. Observations and photos each
/// have their side of a switch, which says how many there are of each; with neither, the window says that there is nothing.
struct ArchiveRecoveryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    /// All of them, by month (`months`).
    @State private var observations: [(month: String, items: [WithdrawnObservation])] = []
    @State private var photos: [(month: String, items: [RemovedPhoto])] = []
    @State private var error: String?
    @State private var loading = true
    @State private var showsPhotos = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsSheet(title: L("已作废与已移除"), subtitle: L("可随时恢复"), width: 680, height: 520) {
            VStack(alignment: .leading, spacing: 14) {
                if loading {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 60)
                } else if observations.isEmpty && photos.isEmpty {
                    VStack(spacing: AtlasStyle.Spacing.xs) {
                        AtlasIcon(symbol: "checkmark.circle", size: 22).foregroundStyle(AtlasStyle.Palette.blue)
                        Text(L("没有作废或移除的内容")).font(AtlasStyle.Scale.cardTitle.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity).padding(.top, 70)
                } else {
                    // Both kinds always have their side, with how many, so it is clear which one the list is.
                    AtlasSegmentedControl(items: [(false, L("观察记录 \(Self.count(observations))")), (true, L("照片 \(Self.count(photos))"))], selection: $showsPhotos) { $0 ? "recovery.photos" : "recovery.observations" }
                        .fixedSize()
                    if showsPhotos ? photos.isEmpty : observations.isEmpty {
                        Text(showsPhotos ? L("没有移除的照片。") : L("没有作废的观察记录。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                            .frame(maxWidth: .infinity).padding(.top, 50)
                    } else {
                        // By the month they were taken out, newest first, the month staying up while its rows scroll by.
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            if showsPhotos {
                                ForEach(photos, id: \.month) { group in
                                    Section {
                                        rows(group.items) { item in
                                            SettingsRow(title: MissingWorksView.name(item.photo), detail: photoDetail(item)) {
                                                RecoveryThumbnail(photoID: item.photo.id)
                                            } trailing: {
                                                RecoveryCause(text: L("已移除"), attention: false)
                                                restoreButton { try await model.restoreArchive(photos: [item.id]) }
                                            }
                                        }
                                    } header: { monthHeader(group.month, count: L("\(group.items.count) 张")) }
                                }
                            } else {
                                ForEach(observations, id: \.month) { group in
                                    Section {
                                        rows(group.items) { item in
                                            SettingsRow(title: observationTitle(item), detail: observationDetail(item)) {
                                                RecoveryCause(text: item.bySource ? L("随文件作废") : L("手动作废"), attention: item.bySource)
                                                restoreButton { try await model.restoreArchive(observations: [item.id]) }
                                            }
                                        }
                                    } header: { monthHeader(group.month, count: L("\(group.items.count) 条")) }
                                }
                            }
                        }
                        // Each kind its own list: both have a section per month with the same month as its id, and the
                        // other kind's pinned header ("74 条") stayed in place of this one's ("1 张") after switching.
                        .id(showsPhotos)
                    }
                }
                if let error { SettingsError(text: error) }
            }
        } footer: {
            SettingsDoneFooter { dismiss() }
        }
        .task { await model.prepareSpeciesNames(preference); await reload() }
    }

    /// A month's card, each row carrying its own part of it: the rows are made as they are scrolled to, however many a month holds.
    private func rows<Item: Identifiable>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            let top = index == 0 ? AtlasStyle.Radius.card : 0, foot = index == items.count - 1 ? AtlasStyle.Radius.card : 0
            VStack(alignment: .leading, spacing: 0) {
                if index > 0 { SettingsDivider() }
                row(item)
            }
            .background(AtlasStyle.Palette.card, in: .rect(topLeadingRadius: top, bottomLeadingRadius: foot, bottomTrailingRadius: foot, topTrailingRadius: top))
            .padding(.bottom, index == items.count - 1 ? 14 : 0)
        }
    }
    private static func count<Item>(_ months: [(month: String, items: [Item])]) -> Int { months.reduce(0) { $0 + $1.items.count } }

    private func observationTitle(_ item: WithdrawnObservation) -> String {
        let f = item.observation.fields
        let name = model.speciesName(scientific: f.originalScientificName, fileName: f.originalCommonName, preference: preference)
        guard let scientific = f.originalScientificName, !scientific.isEmpty, scientific != name else { return name }
        return name + "  " + scientific
    }
    /// "12月6日 · 由更新的导入文件替代": when it was seen, and why it was taken out (the kind is the tag on the right).
    private func observationDetail(_ item: WithdrawnObservation) -> String {
        [Self.day(item.observation.fields.observedOn), item.reason].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private func photoDetail(_ item: RemovedPhoto) -> String {
        let captured = item.photo.fields.correctedCaptureLocal ?? item.photo.fields.captureLocal
        return [captured.map { Self.day(String($0.prefix(10))) } ?? L("拍摄时间未记录"), item.reason].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// "2026年12月" and how many, with a line under it; it stays at the top while its month scrolls by.
    private func monthHeader(_ month: String, count: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(month.isEmpty ? L("时间不明") : OutingText.month(month)).font(AtlasStyle.Scale.body.weight(.semibold))
            Spacer()
            Text(count).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
        }
        .padding(.horizontal, 2).padding(.top, 4).padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.12)).frame(height: 1) }
        .padding(.bottom, 8).background(Color(nsColor: AtlasShellStyle.contentColor(scheme)))
    }
    /// The items by the month ("yyyy-MM") of when they were taken out, newest first.
    static func months<Item>(_ items: [Item], at stamp: KeyPath<Item, String>) -> [(month: String, items: [Item])] {
        let sorted = items.sorted { $0[keyPath: stamp] > $1[keyPath: stamp] }
        var result: [(month: String, items: [Item])] = []
        for item in sorted {
            let month = String(item[keyPath: stamp].prefix(7))
            if result.last?.month == month { result[result.count - 1].items.append(item) } else { result.append((month, [item])) }
        }
        return result
    }
    /// "2026-11-18" → "2026年11月18日".
    static func day(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count >= 3 else { return date }
        return L("\(parts[0])年\(parts[1])月\(parts[2])日")
    }
    private func restoreButton(_ restore: @escaping () async throws -> Void) -> some View {
        Button {
            Task { do { try await restore(); error = nil } catch { self.error = model.describe(error) }; await reload() }
        } label: { SettingsIconLabel(title: L("恢复"), symbol: "arrow.uturn.backward") }
            .buttonStyle(SettingsButtonStyle()).disabled(model.isBusy)
    }
    private func reload() async {
        do {
            let store = try await model.workspace.library()
            observations = Self.months(try await store.withdrawnObservations(), at: \.withdrawnAt); photos = Self.months(try await store.removedPhotos(), at: \.removedAt)
            if loading, observations.isEmpty, !photos.isEmpty { showsPhotos = true }
        } catch { self.error = model.describe(error) }
        loading = false
    }
}

/// Why an item is here: taken out with its file by a newer import (amber), by hand, or a removed photo.
private struct RecoveryCause: View {
    let text: String
    let attention: Bool
    var body: some View {
        Text(text).font(AtlasStyle.Scale.label.weight(.medium))
            .foregroundStyle(attention ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background((attention ? AtlasStyle.Palette.amber : AtlasStyle.Palette.ink).opacity(attention ? 0.14 : 0.08), in: .rect(cornerRadius: AtlasStyle.Radius.tag))
    }
}

/// A removed photo's thumbnail, or a quiet photo mark when its file cannot be read.
private struct RecoveryThumbnail: View {
    @EnvironmentObject private var model: AppModel
    let photoID: UUID
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            AtlasStyle.Palette.raised
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { AtlasIcon(symbol: "photo", size: 15).foregroundStyle(AtlasStyle.Palette.faint) }
        }
        .frame(width: 40, height: 40).clipShape(.rect(cornerRadius: AtlasStyle.Radius.thumbnail))
        .task(id: photoID) { image = (try? await model.workspace.library().removedPhotoThumbnail(id: photoID)).flatMap(NSImage.init(data:)) }
    }
}

struct ArchiveReasonSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let title: String
    let message: String
    let action: String
    let perform: (String) async throws -> Void
    @State private var reason = ""
    @State private var error: String?
    @State private var working = false
    var body: some View {
        SettingsSheet(title: title, subtitle: message) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsGroup {
                    SettingsRow(title: L("原因")) { SettingsTextField(placeholder: L("必填"), text: $reason, width: 300, onSubmit: run).accessibilityLabel(L("原因")).accessibilityIdentifier("archive.reason") }
                }
                if let error { SettingsError(text: error) }
            }
            .disabled(working)
        } footer: {
            Button(L("取消")) { dismiss() }.buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction).disabled(working)
            Spacer()
            Button(action, action: run).buttonStyle(SettingsButtonStyle(destructive: true)).keyboardShortcut(.return, modifiers: .command).disabled(working || !named)
                .accessibilityIdentifier("archive.reason.confirm")
        }
        .interactiveDismissDisabled(working)
    }
    private var named: Bool { !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func run() {
        guard !working, named else { return }
        working = true; error = nil
        Task { do { try await perform(reason); dismiss() } catch { self.error = model.describe(error) }; working = false }
    }
}
