import Foundation

struct Session: Codable {
    let id: UUID
    let base: URL
    let serviceId, token: String
    let scopes: Set<String>
}

struct Forecast: Decodable {
    struct Event: Decodable {
        let id: Provider
        let at: Date
        let recoveryPp, afterUsedPct: Double?
    }
    let events: [Event]

    struct Change {
        let event: Event
        let before: Double?
        var after: Double? { event.afterUsedPct }
    }

    func changes(at now: Date, pools: [Pool], provider: Provider? = nil) -> [Change] {
        var current: [Provider: Double] = [:]
        for pool in pools { current[pool.id] = pool.usedPct }
        return upcoming(at: now, provider: provider).map { event in
            let change = Change(event: event, before: current[event.id])
            current[event.id] = event.afterUsedPct
            return change
        }
    }

    func upcoming(at now: Date, provider: Provider? = nil) -> [Event] {
        events.filter { $0.at > now && $0.at.timeIntervalSince(now) <= 7 * 86400 && (provider == nil || $0.id == provider) }
            .sorted { $0.at < $1.at }
    }
}

// Never forward the shared token or the device credential on a redirect.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct Client {
    typealias Transport = (URLRequest) async throws -> (Data, Int)
    var transport: Transport = { request in
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.unavailable }
        return (data, http.statusCode)
    }

    static func validate(status: Int, pairing: Bool) throws {
        if pairing && [400, 401, 403].contains(status) { throw ServiceError.rejectedToken }
        switch status {
        case 200...299: return
        case 401: throw ServiceError.expired
        case 403: throw ServiceError.forbidden
        default: throw ServiceError.unavailable
        }
    }

    static func session(base: URL, response: Data) throws -> Session {
        struct Grant: Decodable {
            let token, serviceId: String
            let scopes: Set<String>
        }
        let grant = try Wire.decode(Grant.self, response)
        guard !grant.serviceId.isEmpty, !grant.token.isEmpty,
              !grant.token.contains(where: { $0.isWhitespace }) else { throw ServiceError.incompatible }
        guard grant.scopes.contains("summary") else { throw ServiceError.forbidden }
        return Session(id: UUID(), base: base, serviceId: grant.serviceId, token: grant.token, scopes: grant.scopes)
    }

    static func parseSummary(_ data: Data) throws -> Summary {
        let value = try Wire.decode(Summary.self, data)
        guard value.schemaVersion == 1, Set(value.pools.map(\.id)).count == value.pools.count,
              value.pools.allSatisfy({ $0.period == "7d" }) else { throw ServiceError.incompatible }
        return value
    }

    func connect(address: String, token: String) async throws -> Session {
        let base = try Endpoint.base(address)
        let (data, status) = try await transport(Endpoint.pair(token).request(base, token: nil))
        try Self.validate(status: status, pairing: true)
        let session = try Self.session(base: base, response: data)
        guard session.token != token.trimmingCharacters(in: .whitespacesAndNewlines) else { throw ServiceError.incompatible }
        return session
    }

    func get(_ resource: Endpoint, using session: Session) async throws -> Data {
        let (data, status) = try await transport(resource.request(session.base, token: session.token))
        if case .settings = resource {
            switch status {
            case 400: throw ServiceError.invalidSettings
            case 403: throw ServiceError.readOnly
            case 404: throw ServiceError.unsupported
            case 409: throw ServiceError.conflict
            case 422: throw ServiceError.gateway
            default: break
            }
        }
        try Self.validate(status: status, pairing: false)
        return data
    }
}
