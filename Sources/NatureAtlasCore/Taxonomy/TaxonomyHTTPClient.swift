import Foundation

public struct TaxonomyHTTPResponse: Sendable {
    public let data: Data
    public let status: Int
    public let retryAfter: TimeInterval?
    public init(data: Data, status: Int = 200, retryAfter: TimeInterval? = nil) { self.data = data; self.status = status; self.retryAfter = retryAfter }
}

public protocol TaxonomyHTTPTransport: Sendable {
    func get(_ url: URL) async throws -> TaxonomyHTTPResponse
}

public struct URLSessionTaxonomyTransport: TaxonomyHTTPTransport {
    public init() {}
    public func get(_ url: URL) async throws -> TaxonomyHTTPResponse {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("NatureAtlasStudio/Phase4 (public taxonomy cache)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, data.count <= 5_000_000 else { throw TaxonomySyncError.invalidResponse("响应过大或不是 HTTP 数据") }
        let retry: TimeInterval?
        if let header = response.value(forHTTPHeaderField: "Retry-After"), let seconds = TimeInterval(header) { retry = max(0, seconds) }
        else if let header = response.value(forHTTPHeaderField: "Retry-After") {
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            retry = formatter.date(from: header).map { max(0, $0.timeIntervalSinceNow) }
        } else { retry = nil }
        return TaxonomyHTTPResponse(data: data, status: response.statusCode, retryAfter: retry)
    }
}

/// One shared client reserves slots before suspension, so actor reentrancy cannot burst requests.
public actor TaxonomyHTTPClient {
    private let transport: any TaxonomyHTTPTransport
    private let interval: TimeInterval
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var nextSlot = Date.distantPast
    private var blockedUntil = Date.distantPast
    private var inFlight: [URL: Task<Data, Error>] = [:]
    private var requests = 0
    public init(transport: any TaxonomyHTTPTransport = URLSessionTaxonomyTransport(), interval: TimeInterval = 1.1,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in try await Task.sleep(for: .seconds(seconds)) }) {
        self.transport = transport; self.interval = max(0, interval); self.sleep = sleep
    }
    public func json(at url: URL) async throws -> Data {
        guard url.scheme == "https", ["api.ebird.org", "api.inaturalist.org", "api.gbif.org", "api.checklistbank.org", "www.birds.cornell.edu"].contains(url.host ?? "") else { throw TaxonomySyncError.invalidResponse("不支持的分类服务地址") }
        if let pending = inFlight[url] { return try await pending.value }
        let task = Task { try await self.perform(url) }
        inFlight[url] = task
        defer { inFlight[url] = nil }
        return try await task.value
    }
    private func perform(_ url: URL) async throws -> Data {
        guard Date() >= blockedUntil, requests < 5000 else { throw TaxonomySyncError.throttled }
        for attempt in 0..<3 {
            try Task.checkCancellation()
            let delay = max(0, nextSlot.timeIntervalSinceNow)
            nextSlot = max(Date(), nextSlot).addingTimeInterval(interval)
            if delay > 0 { try await sleep(delay) }
            requests += 1
            let response: TaxonomyHTTPResponse
            do { response = try await transport.get(url) }
            catch is CancellationError { throw CancellationError() }
            catch {
                if attempt == 2 { throw error }
                try await sleep(TimeInterval(1 << attempt)); continue
            }
            if response.status == 429 || response.status == 503 {
                let delay = response.retryAfter ?? TimeInterval(2 << attempt)
                if attempt == 2 || delay > 30 {
                    blockedUntil = Date().addingTimeInterval(max(1, delay)); throw TaxonomySyncError.throttled
                }
                nextSlot = max(nextSlot, Date().addingTimeInterval(delay))
                try await sleep(delay); continue
            }
            guard (200..<300).contains(response.status) else { throw TaxonomySyncError.http(response.status) }
            guard !response.data.isEmpty, response.data.count <= 5_000_000 else { throw TaxonomySyncError.invalidResponse("空响应或超过缓存大小限制") }
            return response.data
        }
        throw TaxonomySyncError.throttled
    }
}
