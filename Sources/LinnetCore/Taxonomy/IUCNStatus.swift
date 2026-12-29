import Foundation

/// A species' global IUCN Red List status: the category (LC, NT, VU, EN, CR, EW, EX, DD; NE when the Red List has the
/// species under none of the names tried), the population trend when the assessment gives one, the year it was
/// published and its page. `listedName` is the Red List's own name when it differs from eBird's; `checkedNames` are the
/// other names tried when none was found, so a longer list of names asks again.
public struct IUCNStatus: Codable, Equatable, Sendable {
    public enum Trend: String, Codable, Sendable { case increasing, stable, decreasing, unknown }
    public let category: String
    public let trend: Trend?
    public let yearPublished: String?
    public let url: URL?
    public let fetchedAt: Date
    public var listedName: String?
    public var checkedNames: [String]?
    /// Where the category was read: AviList's table that comes with the app, or the Red List itself with the person's
    /// token (statuses kept before AviList came in have none and are the Red List's).
    public enum Source: String, Codable, Sendable { case aviList, redList }
    public var source: Source?
    public init(category: String, trend: Trend?, yearPublished: String?, url: URL?, fetchedAt: Date, listedName: String? = nil, checkedNames: [String]? = nil, source: Source? = nil) {
        self.category = category; self.trend = trend; self.yearPublished = yearPublished; self.url = url; self.fetchedAt = fetchedAt
        self.listedName = listedName; self.checkedNames = checkedNames; self.source = source
    }
    public var isAssessed: Bool { category != "NE" }
    /// How grave a category is, LC 1 up to EX 7; DD, NE and anything else have none, so they sort after every graded one.
    public static func severity(_ category: String) -> Int? {
        ["LC": 1, "NT": 2, "VU": 3, "EN": 4, "CR": 5, "EW": 6, "EX": 7][category]
    }
}

public enum IUCNError: Error, LocalizedError, Equatable, Sendable {
    case noKey, rejectedKey, unavailable(Int), invalidResponse
    public var errorDescription: String? {
        switch self {
        case .noKey: L("尚未填写 IUCN API 密钥。")
        case .rejectedKey: L("IUCN 未接受此密钥，请在设置中核对。")
        case .unavailable(let status): L("IUCN 暂时无法访问（\(status)）。")
        case .invalidResponse: L("IUCN 返回的资料无法识别。")
        }
    }
}

public protocol IUCNTransport: Sendable {
    /// Returns the status and body. The token is only ever sent to api.iucnredlist.org.
    func get(_ url: URL, authorization: String) async throws -> (status: Int, data: Data)
}

public struct URLSessionIUCNTransport: IUCNTransport {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    public init() {}
    public func get(_ url: URL, authorization: String) async throws -> (status: Int, data: Data) {
        guard url.scheme == "https", url.host == "api.iucnredlist.org" else { throw IUCNError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirect())
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// The statuses of the species looked at, kept on this Mac and asked for again after half a year. A failed refresh keeps
/// the older status. Only the scientific name and the person's token are sent, to the IUCN only.
public actor IUCNStatusStore {
    static let lifetime: TimeInterval = 182 * 86_400
    private let directory: URL
    private let transport: any IUCNTransport
    private let now: @Sendable () -> Date
    private var memory: [String: IUCNStatus] = [:]

    public init(directory: URL? = nil, transport: any IUCNTransport = URLSessionIUCNTransport(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory ?? AtlasCaches.root.appendingPathComponent("NatureAtlasStudio/IUCN", isDirectory: true)
        self.transport = transport; self.now = now
    }

    /// "Ardeola bacchus" → ("Ardeola", "bacchus"); anything but a plain binomial is not sent.
    static func binomial(_ scientific: String) -> (genus: String, species: String)? {
        let words = scientific.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count == 2, words.allSatisfy({ $0.range(of: "^[A-Za-z-]{2,40}$", options: .regularExpression) != nil }) else { return nil }
        return (words[0].prefix(1).uppercased() + words[0].dropFirst().lowercased(), words[1].lowercased())
    }
    /// Whether a name is one the IUCN can be asked about (a plain binomial).
    public static func canLookUp(_ scientific: String) -> Bool { binomial(scientific) != nil }
    private func file(_ key: String) -> URL { directory.appendingPathComponent(key.replacingOccurrences(of: " ", with: "_") + ".json") }

    /// The status as far as it is known without the network, however old.
    public func cached(_ scientific: String) -> IUCNStatus? {
        guard let name = Self.binomial(scientific) else { return nil }
        let key = name.genus + " " + name.species
        if let status = memory[key] { return status }
        guard let data = try? Data(contentsOf: file(key)), let status = try? JSONDecoder().decode(IUCNStatus.self, from: data) else { return nil }
        memory[key] = status; return status
    }

    /// The kept status when fresh, else asked for again; nil when the name cannot be looked up.
    public func status(_ scientific: String, token: String?) async throws -> IUCNStatus? {
        try await status(scientific, token: { token })
    }
    /// The same, reading the token only when the network is needed (reading the keychain may ask the person). `force`
    /// asks again even when the kept status is fresh.
    public func status(_ scientific: String, force: Bool = false, token: @Sendable () -> String?) async throws -> IUCNStatus? {
        guard let name = Self.binomial(scientific) else { return nil }
        let key = name.genus + " " + name.species, old = cached(scientific)
        if !force, let old, isCurrent(old, key: key) { return old }
        do {
            let fresh = try await fetch(name, token: token())
            memory[key] = fresh
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(fresh).write(to: file(key), options: .atomic)
            return fresh
        } catch {
            if let old { return old }
            throw error
        }
    }

    /// Of these names, the ones that can be looked up and have no status kept, or one older than half a year: what a
    /// batch still has to ask for. Reads only this Mac's files.
    public func due(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { scientific in
            guard let name = Self.binomial(scientific), seen.insert(name.genus + " " + name.species).inserted else { return false }
            guard let kept = cached(scientific) else { return true }
            return !isCurrent(kept, key: name.genus + " " + name.species)
        }
    }
    /// A kept status that need not be asked for again: younger than half a year, and, when it was not found, tried
    /// under every name the list now holds for it. Both the batch and a single lookup decide by this.
    private func isCurrent(_ kept: IUCNStatus, key: String) -> Bool {
        if kept.category == "NE", let others = Self.listedNames[key], (kept.checkedNames ?? []) != others { return false }
        return now().timeIntervalSince(kept.fetchedAt) < Self.lifetime
    }
    /// The kept category of each of these names that has one, keyed by the name as given.
    public func categories(_ names: [String]) -> [String: String] {
        var result: [String: String] = [:]
        for scientific in names { if let status = cached(scientific) { result[scientific] = status.category } }
        return result
    }
    /// How many of these names have a status kept, and when the newest was asked for.
    public func summary(_ names: [String]) -> (kept: Int, latest: Date?) {
        var seen = Set<String>(), kept = 0, latest: Date?
        for scientific in names {
            guard let name = Self.binomial(scientific), seen.insert(name.genus + " " + name.species).inserted, let status = cached(scientific) else { continue }
            kept += 1; latest = max(latest ?? status.fetchedAt, status.fetchedAt)
        }
        return (kept, latest)
    }

    /// Where eBird (Clements) and the Red List (BirdLife) name a species differently: the Red List's names to try, in
    /// order, when eBird's is not found. A genus moved, a split one side does not make, or an ending that follows the
    /// genus. Checked against the Red List with a real token; extend as species turn up.
    static let listedNames: [String: [String]] = [
        "Alcippe davidi": ["Alcippe morrisonia"],
        "Alcippe hueti": ["Alcippe morrisonia"],
        "Anser serrirostris": ["Anser fabalis"],
        "Anthus japonicus": ["Anthus rubescens"],
        "Chroicocephalus ridibundus": ["Larus ridibundus"],
        "Corvus torquatus": ["Corvus pectoralis"],
        "Larus vegae": ["Larus smithsonianus", "Larus argentatus"],
        "Parus cinereus": ["Parus major"],
        "Periparus venustulus": ["Pardaliparus venustulus"],
        "Pica serica": ["Pica pica"],
        "Psittacula krameri": ["Alexandrinus krameri", "Palaeornis krameri"],
        "Saxicola maurus": ["Saxicola torquatus"],
        "Saxicola stejnegeri": ["Saxicola torquatus"],
        "Schoeniclus personatus": ["Emberiza personata", "Emberiza spodocephala"],
        "Yungipicus canicapillus": ["Picoides canicapillus", "Dendrocopos canicapillus"],
    ]

    private func fetch(_ name: (genus: String, species: String), token: String?) async throws -> IUCNStatus {
        guard let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else { throw IUCNError.noKey }
        let others = Self.listedNames[name.genus + " " + name.species] ?? []
        if let found = try await fetchListed(name, token: token) { return found }
        for other in others {
            guard let alias = Self.binomial(other), var found = try await fetchListed(alias, token: token) else { continue }
            found.listedName = alias.genus + " " + alias.species
            return found
        }
        return IUCNStatus(category: "NE", trend: nil, yearPublished: nil, url: nil, fetchedAt: now(), checkedNames: others, source: .redList)
    }

    /// The status under exactly this name, or nil when the Red List does not know the name.
    private func fetchListed(_ name: (genus: String, species: String), token: String) async throws -> IUCNStatus? {
        var parts = URLComponents(string: "https://api.iucnredlist.org/api/v4/taxa/scientific_name")!
        parts.queryItems = [URLQueryItem(name: "genus_name", value: name.genus), URLQueryItem(name: "species_name", value: name.species)]
        let (status, data) = try await get(parts.url!, token: token)
        if status == 404 { return nil }
        try Self.check(status)
        // The first answer is kept beside the statuses, so the fields it carries can be checked; the token is not in it.
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent("last-taxon-response.json"), options: .atomic)
        guard let summary = try Self.latestGlobal(data) else { return nil }
        var trend: IUCNStatus.Trend?
        var category = summary.category
        if let id = summary.assessmentID, let url = URL(string: "https://api.iucnredlist.org/api/v4/assessment/\(id)") {
            let (detailStatus, detail) = try await get(url, token: token)
            if detailStatus == 200 {
                try? detail.write(to: directory.appendingPathComponent("last-assessment-response.json"), options: .atomic)
                trend = Self.trend(detail)
                if category == nil { category = Self.category(detail) }
            }
        }
        guard let category else { throw IUCNError.invalidResponse }
        return IUCNStatus(category: category, trend: trend, yearPublished: summary.year, url: summary.url, fetchedAt: now(), source: .redList)
    }

    /// The token as IUCN documents it ("Bearer …"), and once more bare when that is refused.
    private func get(_ url: URL, token: String) async throws -> (Int, Data) {
        let first = try await transport.get(url, authorization: "Bearer " + token)
        guard first.status == 401 else { return first }
        return try await transport.get(url, authorization: token)
    }
    static func check(_ status: Int) throws {
        switch status {
        case 200: return
        case 401, 403: throw IUCNError.rejectedKey
        default: throw IUCNError.unavailable(status)
        }
    }

    struct Summary: Equatable { var category: String?; var year: String?; var url: URL?; var assessmentID: String? }

    /// The latest global assessment in a taxon answer: the one marked latest whose scope is global, else the newest.
    static func latestGlobal(_ data: Data) throws -> Summary? {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw IUCNError.invalidResponse }
        let list = (root["assessments"] as? [[String: Any]]) ?? []
        guard !list.isEmpty else { return nil }
        func isGlobal(_ a: [String: Any]) -> Bool {
            guard let scopes = a["scopes"] as? [[String: Any]], !scopes.isEmpty else { return true }
            return scopes.contains { scope in
                "\(scope["code"] ?? "")" == "1" || text(scope["description"])?.lowercased() == "global"
            }
        }
        func year(_ a: [String: Any]) -> String? { a["year_published"].map { "\($0)" } }
        let global = list.filter(isGlobal)
        let pool = global.isEmpty ? list : global
        let chosen = pool.first { ($0["latest"] as? Bool) == true } ?? pool.max { (year($0) ?? "") < (year($1) ?? "") }!
        let code = (chosen["red_list_category_code"] as? String) ?? (chosen["red_list_category"] as? [String: Any])?["code"] as? String
        return Summary(category: code?.uppercased(), year: year(chosen), url: (chosen["url"] as? String).flatMap(URL.init(string:)),
                       assessmentID: chosen["assessment_id"].map { "\($0)" })
    }
    static func trend(_ data: Data) -> IUCNStatus.Trend? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let value = text(root["population_trend"]) ?? text((root["population_trend"] as? [String: Any])?["description"])
        guard let word = value?.lowercased() else { return nil }
        if word.contains("increas") { return .increasing }
        if word.contains("decreas") { return .decreasing }
        if word.contains("stable") { return .stable }
        return .unknown
    }
    static func category(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return ((root["red_list_category"] as? [String: Any])?["code"] as? String)?.uppercased()
    }
    /// A plain string, or the English of a {"en": …} description.
    private static func text(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let map = value as? [String: Any] { return (map["en"] as? String) ?? (map["description"] as? [String: Any]).flatMap { text($0) } }
        return nil
    }
}
