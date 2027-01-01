import AppKit
import LinnetCore

/// 反馈问题: the form for it at the public repository on GitHub, in the language of the interface, opened in the browser with the version and the Mac
/// filled in. Nothing else goes with it, and nothing is sent before the person sends it there.
enum FeedbackForm {
    static let site = "github.com"
    static func url(_ language: InterfaceLanguage, version: String, system: String) -> URL? {
        // The names of the files in the public repository's `.github/ISSUE_TEMPLATE`, and of their fields.
        let form = switch language { case .chinese: "bug_report_zh.yml"; case .japanese: "bug_report_ja.yml"; case .english: "bug_report.yml" }
        guard var address = URLComponents(string: "https://github.com/hisashichin/Linnet/issues/new") else { return nil }
        address.queryItems = [URLQueryItem(name: "template", value: form), URLQueryItem(name: "version", value: version), URLQueryItem(name: "system", value: system)]
        // A plus sign would be read as a space there.
        let query = address.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        address.percentEncodedQuery = query
        return address.url
    }
    @MainActor static func open() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        if let url = url(.current, version: version, system: system) { NSWorkspace.shared.open(url) }
    }
    /// "macOS 27.3.1, Apple M3 Pro"
    static var system: String {
        let number = ProcessInfo.processInfo.operatingSystemVersion
        let macOS = "macOS \(number.majorVersion).\(number.minorVersion)" + (number.patchVersion > 0 ? ".\(number.patchVersion)" : "")
        return [macOS, chip].compactMap { $0 }.joined(separator: ", ")
    }
    private static var chip: String? {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var name = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return nil }
        let text = String(decoding: name.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
