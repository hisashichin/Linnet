import Foundation

/// Species eBird has ever recorded in a province and in its country. Used to order suggestions, never to reject a record.
public struct BirdRegion: Equatable, Sendable {
    public let code: String
    public let local: Set<String>
    public let national: Set<String>
    /// A species known elsewhere in the country stays possible but needs a much clearer picture.
    public static let nationalWeight = 0.1

    /// How likely a species is that the list does not have, for a list known to leave some out; with eBird's own, not at all.
    private let elsewhere: Double?

    public init(code: String, local: Set<String>, national: Set<String>, elsewhere: Double? = nil) { self.code = code; self.local = local; self.national = national; self.elsewhere = elsewhere }

    public func weight(_ species: String) -> Double? { local.contains(species) ? 1 : national.contains(species) ? Self.nationalWeight : elsewhere }

    /// Model classes from an older release whose code no longer names a species cannot be judged by the list, so they stay in.
    public func including(labels: [BirdSpeciesLabel], currentSpecies: Set<String>) -> BirdRegion {
        // A list that leaves some out judges no species away, so none has to be let back in.
        guard !currentSpecies.isEmpty, elsewhere == nil else { return self }
        return BirdRegion(code: code, local: local.union(labels.map(\.ebirdCode).filter { !currentSpecies.contains($0) }), national: national)
    }
}

public enum EBirdRegionError: Error, LocalizedError, Equatable, Sendable {
    case noKey, rejectedKey, unknownRegion(String), unavailable(Int), invalidResponse
    public var errorDescription: String? {
        switch self {
        case .noKey: L("尚未填写 eBird API 密钥。")
        case .rejectedKey: L("eBird 未接受此密钥，请核对后重新填写。")
        case .unknownRegion(let code): L("eBird 没有地区 \(code) 的名录。")
        case .unavailable(let status): L("eBird 暂时无法访问（\(status)）。")
        case .invalidResponse: L("eBird 返回的名录无法识别。")
        }
    }
}

public protocol EBirdRegionTransport: Sendable {
    /// Returns the status and body. The key must only ever be sent to api.ebird.org; an empty key sends none.
    func get(_ url: URL, key: String) async throws -> (status: Int, data: Data)
}

public struct URLSessionEBirdTransport: EBirdRegionTransport {
    public init() {}
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    public func get(_ url: URL, key: String) async throws -> (status: Int, data: Data) {
        guard url.scheme == "https", url.host == "api.ebird.org" else { throw EBirdRegionError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "X-eBirdApiToken") }
        request.setValue("Linnet", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral); defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let response = response as? HTTPURLResponse, data.count <= 5_000_000 else { throw EBirdRegionError.invalidResponse }
        return (response.statusCode, data)
    }
}

/// Keeps one small list per region on this Mac. Only a region code ever leaves it.
public struct EBirdSavedRegion: Equatable, Sendable {
    public let code: String
    public let fetchedAt: Date
    public let speciesCount: Int
}

public actor EBirdRegionStore {
    struct Saved: Codable { let code: String; let species: [String]; let fetchedAt: Double }
    private let directory: URL
    private let transport: any EBirdRegionTransport
    private let now: @Sendable () -> Date
    /// The app's own lists by country, for a place eBird has not been asked about.
    private let builtIn: CountrySpecies?
    private var memory: [String: Saved] = [:]
    static let lifetime: TimeInterval = 30 * 86_400

    public init(directory: URL? = nil, transport: any EBirdRegionTransport = URLSessionEBirdTransport(), builtIn: CountrySpecies? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory ?? AtlasCaches.root.appendingPathComponent("NatureAtlasStudio/Regions", isDirectory: true)
        self.transport = transport; self.builtIn = builtIn; self.now = now
    }

    /// "JP-12" stays, "SG-" becomes "SG". Anything else is not sent anywhere.
    public static func normalized(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespaces).uppercased(), code = value.hasSuffix("-") ? String(value.dropLast()) : value
        return code.range(of: "^[A-Z]{2}(-[A-Z0-9]{1,3})?$", options: .regularExpression) == nil ? nil : code
    }

    private func stored(_ code: String) -> Saved? {
        if let saved = memory[code] { return saved }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(code + ".json")), let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.code == code, !saved.species.isEmpty else { return nil }
        memory[code] = saved; return saved
    }

    /// The list as far as it is known without the network: eBird's for the province once it was asked, else the app's own for
    /// the country.
    public func cached(_ text: String) -> BirdRegion? {
        guard let code = Self.normalized(text) else { return nil }
        guard let local = stored(code) else { return builtIn?.region(code) }
        let country = String(code.prefix(2)), national = country == code ? local : stored(country)
        return BirdRegion(code: code, local: Set(local.species), national: Set(national?.species ?? []))
    }

    private func isFresh(_ saved: Saved?) -> Bool { saved.map { now().timeIntervalSince1970 - $0.fetchedAt < Self.lifetime } ?? false }

    /// Nothing to ask for, so the key need not be read either.
    public func isFresh(_ text: String) -> Bool {
        guard let code = Self.normalized(text) else { return false }
        return isFresh(stored(code)) && isFresh(stored(String(code.prefix(2))))
    }

    /// Fetches what is missing or older than a month. A failed refresh keeps the older list.
    public func region(_ text: String, key: String?) async throws -> BirdRegion {
        guard let code = Self.normalized(text) else { throw EBirdRegionError.unknownRegion(text) }
        for part in Set([code, String(code.prefix(2))]) {
            let old = stored(part)
            if isFresh(old) { continue }
            do { try await fetch(part, key: key) } catch { if old == nil { throw error } }
        }
        guard let region = cached(code) else { throw EBirdRegionError.invalidResponse }
        return region
    }

    /// The lists kept on this Mac, for 设置: each code, when it was fetched and how many species it names.
    public func saved() -> [EBirdSavedRegion] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { stored($0.deletingPathExtension().lastPathComponent) }
            .map { EBirdSavedRegion(code: $0.code, fetchedAt: Date(timeIntervalSince1970: $0.fetchedAt), speciesCount: $0.species.count) }
            .sorted { $0.code < $1.code }
    }

    /// Asks for one country list to see whether the key works.
    public func verify(key: String) async throws { _ = try await request("JP", key: key) }

    private func request(_ code: String, key: String?) async throws -> [String] {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { throw EBirdRegionError.noKey }
        guard let url = URL(string: "https://api.ebird.org/v2/product/spplist/" + code) else { throw EBirdRegionError.unknownRegion(code) }
        let (status, data) = try await transport.get(url, key: key)
        switch status {
        case 200: break
        case 401, 403: throw EBirdRegionError.rejectedKey
        case 400, 404: throw EBirdRegionError.unknownRegion(code)
        default: throw EBirdRegionError.unavailable(status)
        }
        guard let species = try? JSONDecoder().decode([String].self, from: data), !species.isEmpty,
              species.allSatisfy({ $0.range(of: "^[a-z0-9]{2,12}$", options: .regularExpression) != nil }) else { throw EBirdRegionError.invalidResponse }
        return species
    }

    private func fetch(_ code: String, key: String?) async throws {
        let saved = Saved(code: code, species: try await request(code, key: key), fetchedAt: now().timeIntervalSince1970)
        memory[code] = saved
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent(code + ".json"), options: .atomic)
    }
}
