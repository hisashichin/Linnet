import SwiftUI

/// The app and its version, then what it shows of others: whose it is, under which terms, and where it comes from. eBird
/// asks to be named with a link wherever its data is shown; BirdTrace and AviList are CC licensed and must be credited.
struct SettingsAboutPage: View {
    @State private var showsLicenses = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var iucn = IUCNSync.shared

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
            HStack(spacing: 14) {
                Image("AppPlate").resizable().interpolation(.high).frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Linnet").font(AtlasStyle.Scale.section).accessibilityAddTraits(.isHeader)
                    Text("版本 " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                        .font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                }
            }
            UpdateSettings(updates: .shared) {
                dismiss()
                // Once 设置 has gone: the card belongs to the window beneath.
                Task { try? await Task.sleep(for: .milliseconds(350)); AppUpdates.shared.showsCard = true }
            }
            SettingsGroup(title: "来源与许可", identifier: "settings.about.sources") {
                ForEach(AtlasCredit.all(aviList: iucn.aviList.version)) { credit in
                    SettingsRow(title: credit.title, detail: credit.detail) {
                        Button { NSWorkspace.shared.open(credit.url) } label: {
                            HStack(spacing: 5) { Text(credit.site); AtlasIcon(symbol: "arrow.up.right", size: 10) }
                        }
                        .buttonStyle(SettingsButtonStyle()).accessibilityLabel(credit.title + "，打开 " + credit.site)
                    }
                    SettingsDivider()
                }
                SettingsRow(title: "许可全文") {
                    Button("查看…") { showsLicenses = true }.buttonStyle(SettingsButtonStyle())
                        .accessibilityLabel("查看许可全文").accessibilityIdentifier("settings.about.licenses")
                }
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showsLicenses) { LicenseTextsSheet() }
    }
}

/// One thing in the app that is someone else's.
struct AtlasCredit: Identifiable {
    let title: String
    let detail: String
    let site: String
    let url: URL
    var id: String { title }

    static func all(aviList: String) -> [AtlasCredit] {
        [("物种名称与分类", "eBird · 康奈尔鸟类学实验室", "ebird.org", "https://ebird.org"),
         ("保护等级", "IUCN 红色名录 · 经 " + (aviList.isEmpty ? "AviList" : aviList) + " · CC BY 4.0", "avilist.org", "https://www.avilist.org"),
         ("识鸟模型", "BirdTrace FastViT-MA36 · warden123 · CC BY-NC 4.0 · 已转换为 Core ML 格式", "huggingface.co",
          "https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K"),
         ("国家与省级边界", "Natural Earth · 公共领域", "naturalearthdata.com", "https://www.naturalearthdata.com"),
         ("图标", "Lucide · ISC 许可", "lucide.dev", "https://lucide.dev"),
         ("更新组件", "Sparkle · MIT 许可", "sparkle-project.org", "https://sparkle-project.org")]
            .compactMap { title, detail, site, address in URL(string: address).map { AtlasCredit(title: title, detail: detail, site: site, url: $0) } }
    }
}

/// The license texts that come with the app, each as its publisher wrote it.
enum AtlasLicense: String, CaseIterable {
    case birdTrace = "BirdTrace", aviList = "AviList", lucide = "Lucide", sparkle = "Sparkle"
    var text: String? {
        Bundle.main.url(forResource: rawValue + "-LICENSE", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

private struct LicenseTextsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var license = AtlasLicense.birdTrace
    var body: some View {
        SettingsSheet(title: "许可全文", subtitle: "随 App 提供的内容所附的许可原文", width: 680) {
            VStack(alignment: .leading, spacing: 12) {
                AtlasSegmentedControl(items: AtlasLicense.allCases.map { ($0, $0.rawValue) }, selection: $license)
                ScrollView {
                    Text(verbatim: license.text ?? "无法读取许可原文。").font(AtlasStyle.Scale.supporting).lineSpacing(3).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(SettingsMetrics.rowInset)
                }
                .id(license).frame(height: 380)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            }
        } footer: {
            SettingsDoneFooter { dismiss() }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("settings.licenses")
    }
}
