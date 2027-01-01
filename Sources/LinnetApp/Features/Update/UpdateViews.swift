import LinnetCore
import SwiftUI

/// The rail's icon above the gear while there is a newer version: blue when there is something to do, its ring amber while
/// it downloads, as the background tasks' is.
struct UpdateButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var updates: AppUpdates
    var body: some View {
        if let update = updates.update {
            Button { updates.showsCard.toggle() } label: {
                UpdateIcon(phase: updates.phase).frame(width: 20, height: 20)
                    .frame(width: AtlasShellStyle.navigationTargetSize, height: AtlasShellStyle.navigationTargetSize).contentShape(.rect)
            }
            .buttonStyle(AtlasButtonStyle(selected: updates.showsCard, rail: true))
            .atlasTooltip(Self.title(updates.phase), edge: .right)
            .accessibilityLabel(Self.title(updates.phase) + " " + update.version).accessibilityIdentifier("nav.update")
            .atlasFloatingMenu(isPresented: $updates.showsCard, width: 320, edge: .trailing, takesKeyboardFocus: false) {
                UpdateCard(updates: updates, holds: Self.holds(model))
            }
            .transition(.opacity)
        }
    }
    static func title(_ phase: AppUpdates.Phase) -> String {
        switch phase {
        case .downloading: L("正在下载新版本")
        case .preparing: L("正在准备新版本")
        case .ready: L("新版本已下载")
        case .failed(_, let problem): problem.title
        default: L("有新版本")
        }
    }
    /// What must end before the app is closed for an update.
    @MainActor static func holds(_ model: AppModel) -> String? {
        if model.isImportingPhotos || model.isImportingCSV || PhotoCopyStatus.shared.run.map({ !$0.finished }) == true { return L("正在导入，完成后可重新打开") }
        return model.isBusy ? L("正在处理资料，完成后可重新打开") : nil
    }
}

/// Lucide's circle-arrow-down, its circle a little smaller (9.5 of 24) to sit with the gear; downloading, the circle fills.
private struct UpdateIcon: View {
    let phase: AppUpdates.Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One drawing in every phase. With another view for 重新打开 the card beside it, which hangs on this button, was taken down just as it was to
    /// offer that, and the icon stayed lit as though it were there.
    var body: some View {
        let isReady = if case .ready = phase { true } else { false }
        ZStack {
            // As the rail's own icons are drawn: through AtlasIcon it came out a shade darker than the ring.
            Image("IconRotateCw").renderingMode(.template).resizable().scaledToFit().foregroundStyle(AtlasStyle.Palette.blue).opacity(isReady ? 1 : 0)
            let unit: CGFloat = 20 / 24, style = StrokeStyle(lineWidth: 2 * unit, lineCap: .round, lineJoin: .round), part = fraction
            ZStack {
                Circle().stroke(part == nil ? AtlasStyle.Palette.blue : Color.primary.opacity(0.32), style: style).frame(width: 19 * unit, height: 19 * unit)
                if let part {
                    Circle().trim(from: 0, to: max(0.03, part)).stroke(AtlasStyle.Palette.amber, style: style).rotationEffect(.degrees(-90))
                        .frame(width: 19 * unit, height: 19 * unit)
                        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: part)
                }
                Arrow().stroke(part == nil ? AtlasStyle.Palette.blue : Color.primary.opacity(0.72), style: style)
            }
            .opacity(isReady ? 0 : 1)
        }
    }
    private var fraction: Double? {
        switch phase {
        case .downloading(let update, let done): update.bytes > 0 ? min(1, Double(done) / Double(update.bytes)) : 0
        case .preparing: 1
        default: nil
        }
    }
    private struct Arrow: Shape {
        func path(in rect: CGRect) -> Path {
            let s = rect.width / 24
            var path = Path()
            path.move(to: CGPoint(x: 12 * s, y: 8.2 * s)); path.addLine(to: CGPoint(x: 12 * s, y: 15.8 * s))
            path.move(to: CGPoint(x: 8.6 * s, y: 12.4 * s)); path.addLine(to: CGPoint(x: 12 * s, y: 15.8 * s)); path.addLine(to: CGPoint(x: 15.4 * s, y: 12.4 * s))
            return path
        }
    }
}

/// What is new and the one thing to do about it. A short list makes a small card; a long one scrolls between two lines, the
/// title and the buttons staying in place.
struct UpdateCard: View {
    @ObservedObject var updates: AppUpdates
    /// Why the app cannot be closed just now.
    let holds: String?
    @State private var notesHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let tallest: CGFloat = 216

    var body: some View {
        if let update = updates.update {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(UpdateButton.title(updates.phase)).font(AtlasStyle.Scale.cardTitle).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(right(update)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                }
                if let line = line(update) {
                    Text(line).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
                if case .found = updates.phase, !update.notes.isEmpty { notes(update.notes) }
                if let part = part(update) {
                    Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 4)
                        .overlay(alignment: .leading) { GeometryReader { proxy in Capsule().fill(AtlasStyle.Palette.amber).frame(width: proxy.size.width * part) } }
                        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.progress, reduceMotion: reduceMotion), value: part).padding(.top, 12)
                }
                buttons
            }
            .padding(16).foregroundStyle(AtlasStyle.Palette.ink)
            .accessibilityElement(children: .contain).accessibilityIdentifier("update.card")
        }
    }

    private func right(_ update: AppUpdate) -> String {
        switch updates.phase {
        case .found: [update.version, update.size].compactMap { $0 }.joined(separator: " · ")
        case .downloading(_, let done) where update.bytes > 0: AppUpdate.megabytes(min(done, update.bytes)) + " / " + AppUpdate.megabytes(update.bytes) + " MB"
        default: update.version
        }
    }
    private func line(_ update: AppUpdate) -> String? {
        switch updates.phase {
        case .found: update.date.map { OutingText.full($0) }
        case .ready: holds ?? L("重新打开或退出后完成更新")
        case .failed(_, let problem): problem.reason
        default: nil
        }
    }
    private func part(_ update: AppUpdate) -> Double? {
        switch updates.phase {
        case .downloading(_, let done): update.bytes > 0 ? min(1, Double(done) / Double(update.bytes)) : 0
        case .preparing: 1
        default: nil
        }
    }

    @ViewBuilder private func notes(_ groups: [AppUpdate.Group]) -> some View {
        let scrolls = notesHeight > Self.tallest
        let list = VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 6) {
                    if let title = group.title { Text(title).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft) }
                    ForEach(Array(group.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(AtlasStyle.Scale.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, scrolls ? 12 : 0)
        ScrollView { list.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notesHeight = $0 } }
            .scrollBounceBehavior(.basedOnSize).scrollDisabled(!scrolls)
            .frame(height: min(notesHeight, Self.tallest))
            .overlay(alignment: .top) { if scrolls { line } }.overlay(alignment: .bottom) { if scrolls { line } }
            .padding(.horizontal, -16).padding(.top, 12)
    }

    private var line: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.09)).frame(height: 1) }
    @ViewBuilder private var buttons: some View {
        HStack(spacing: 8) {
            switch updates.phase {
            case .found:
                Button(L("下载")) { updates.download() }.buttonStyle(SettingsButtonStyle(prominent: true)).accessibilityIdentifier("update.download")
                Button(L("跳过此版本")) { updates.skip() }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("update.skip")
            case .downloading:
                Button(L("停止")) { updates.stopDownload() }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("update.stop")
            case .ready:
                Button(L("重新打开")) { updates.relaunch() }.buttonStyle(SettingsButtonStyle(prominent: true)).disabled(holds != nil).accessibilityIdentifier("update.relaunch")
            case .failed:
                Button(L("重试")) { updates.download() }.buttonStyle(SettingsButtonStyle(prominent: true)).accessibilityIdentifier("update.retry")
            default: EmptyView()
            }
        }
        .padding(.top, updates.phase.hasButtons ? 14 : 0)
    }
}
private extension AppUpdates.Phase {
    var hasButtons: Bool { if case .preparing = self { false } else { true } }
}

/// 更新 on 设置's 关于 page: how things stand, and whether to look by itself.
struct UpdateSettings: View {
    @ObservedObject var updates: AppUpdates
    /// Closes 设置 and opens the card beside the rail.
    let showCard: () -> Void
    var body: some View {
        SettingsGroup(title: L("更新", as: "title"), identifier: "settings.about.updates") {
            if updates.isAvailable {
                SettingsRow(title: title, detail: detail) {
                    if updates.update != nil {
                        Button(L("查看…")) { showCard() }.buttonStyle(SettingsButtonStyle(prominent: true)).accessibilityIdentifier("settings.update.show")
                    } else {
                        if updates.phase == .checking { ProgressView().controlSize(.small) }
                        Button(L("检查更新")) { updates.check() }.buttonStyle(SettingsButtonStyle()).disabled(updates.phase == .checking).accessibilityIdentifier("settings.update.check")
                    }
                }
                SettingsDivider()
                SettingsRow(title: L("自动检查更新"), detail: L("打开时及每天一次，不发送资料库内容")) {
                    Toggle(L("自动检查更新"), isOn: Binding(get: { updates.checksAutomatically }, set: { updates.checksAutomatically = $0 }))
                        .toggleStyle(SettingsSwitchStyle()).labelsHidden().accessibilityIdentifier("settings.update.automatic")
                }
            } else {
                SettingsRow(title: L("\(FormalLibrary.buildName)不检查更新"))
            }
        }
    }
    private var title: String {
        switch updates.phase {
        case .checking: L("正在检查…")
        case .latest: L("已是最新版本")
        case .unreachable: L("无法检查更新")
        case .idle: updates.lastCheck == nil ? L("尚未检查") : L("已是最新版本")
        default: UpdateButton.title(updates.phase)
        }
    }
    private var detail: String? {
        if let update = updates.update { return [update.version, update.date.map { OutingText.full($0) }, update.size].compactMap { $0 }.joined(separator: " · ") }
        if case .unreachable(let reason) = updates.phase { return reason }
        return updates.lastCheck.map { L("上次检查 ") + OutingText.fullTime($0) }
    }
}
