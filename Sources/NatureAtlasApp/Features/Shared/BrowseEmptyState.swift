import SwiftUI

/// The app's one empty state, in two sizes on the type scale (the system's empty state set its own, larger type).
/// `page` fills a page or a whole pane: 36-point icon, 17 semibold title, 13 message, actions below. `panel` sits in a
/// narrow column such as the inspector: 28-point icon, 15 semibold title, 13 message.
struct AtlasEmptyState<Actions: View>: View {
    enum Size { case page, panel }
    let size: Size
    let icon: String
    let title: String
    var message: String? = nil
    @ViewBuilder var actions: Actions
    var body: some View {
        let page = size == .page
        VStack(spacing: 0) {
            AtlasIcon(symbol: icon, size: page ? 36 : 28).foregroundStyle(AtlasStyle.Palette.faint).padding(.bottom, page ? 14 : 10)
            Text(title).font((page ? AtlasStyle.Scale.section : AtlasStyle.Scale.cardTitle).weight(.semibold))
                .foregroundStyle(page ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
            if let message, !message.isEmpty {
                Text(message).font(AtlasStyle.Scale.body).foregroundStyle(page ? AtlasStyle.Palette.soft : AtlasStyle.Palette.faint)
                    .lineSpacing(2).padding(.top, 6)
            }
            HStack(spacing: 10) { actions }.padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: page ? 380 : 230).padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension AtlasEmptyState where Actions == EmptyView {
    init(size: Size, icon: String, title: String, message: String? = nil) {
        self.init(size: size, icon: icon, title: title, message: message) { EmptyView() }
    }
}

/// A page's empty state with actions.
struct BrowseEmptyState<Actions: View>: View {
    let title: String
    let symbol: String
    let message: String
    @ViewBuilder let actions: Actions
    var body: some View { AtlasEmptyState(size: .page, icon: symbol, title: title, message: message) { actions } }
}

/// In place of "nothing here yet" while the first import's names are being fetched and matched.
struct NamesArrivingView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("正在取得物种名称与分类…").font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityElement(children: .combine).accessibilityIdentifier("names.arriving")
    }
}

/// A page's empty state without actions.
struct AtlasUnavailable: View {
    let title: String
    let icon: String
    var description: String? = nil
    var body: some View { AtlasEmptyState(size: .page, icon: icon, title: title, message: description) }
}

/// The inspector's empty note.
struct AtlasInspectorEmpty: View {
    let icon: String
    let title: String
    let message: String
    var body: some View { AtlasEmptyState(size: .panel, icon: icon, title: title, message: message) }
}

/// A small filled round badge with a Lucide glyph (a decision made, picked or rejected), in place of SF Symbols' filled
/// circles.
struct AtlasBadgeIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 14
    var body: some View {
        Circle().fill(tint).frame(width: size, height: size)
            .overlay { AtlasIcon(symbol: symbol, size: size * 0.62).foregroundStyle(.white) }
            .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1) }
    }
}

struct WorkspaceErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AtlasIcon(symbol: "exclamationmark.triangle").foregroundStyle(AtlasStyle.Palette.amberText)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text("experience.operationFailed")).font(.callout.weight(.semibold))
                Text(message).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: dismiss) { AtlasIcon(symbol: "xmark", size: 14) }
                .buttonStyle(AtlasButtonStyle(kind: .toolbar)).accessibilityLabel(L10n.text("experience.dismissMessage"))
        }
        .padding(14)
        .background(.quaternary)
    }
}

/// What a browsing page is narrowed to, the same on every page (出行's list, 图鉴, 照片): the search (搜索“…”的结果), the
/// filters chosen in the toolbar (set darker), then 清除, which takes both away. Each page keeps its own, so coming back to
/// one this says it is not showing everything; the toolbar's filter button turns blue as well, this says which choice.
/// The order is not written here: nothing is left out by it, and its toolbar button turning blue says enough. The search words are not set in a chip: the search
/// field holds them. Where the page has no numbers of its own (出行's list), how many were found follows.
struct AtlasRefineNote: View {
    var words: [String] = []
    /// A species page's link: only that species, written 只看白鹭 instead of 搜索“白鹭”的结果 (no bird merely containing
    /// the name is among the results).
    var only: String? = nil
    var filters: [String] = []
    var found: String? = nil
    let clear: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                AtlasIcon(symbol: words.isEmpty && only == nil ? "line.3.horizontal.decrease.circle" : "magnifyingglass", size: 12).foregroundStyle(AtlasStyle.Palette.soft)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                line.font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit().lineLimit(1)
            }
            Button("清除", action: clear)
                .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.blue, symbol: "xmark")).fixedSize()
                .accessibilityLabel(words.isEmpty ? "清除筛选" : "清除搜索和筛选")
        }
    }
    private var line: Text {
        var parts: [Text] = []
        if let only {
            parts.append(Text.run([Text("只看"), AtlasTypesetting.text(only).foregroundStyle(AtlasStyle.Palette.ink).fontWeight(.semibold)]))
        } else if !words.isEmpty {
            let query = words.map { AtlasTypesetting.text($0).foregroundStyle(AtlasStyle.Palette.ink).fontWeight(.semibold) }
            parts.append(Text.run([Text("搜索“"), Text.run(query, separator: " · "), Text("”的结果")]))
        }
        parts += filters.map { Text($0).foregroundColor(AtlasStyle.Palette.ink).fontWeight(.semibold) }
        if let found { parts.append(Text(found)) }
        return Text.run(parts, separator: " · ")
    }
}
