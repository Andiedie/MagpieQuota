import Foundation

actor Repository {
    static let shared = Repository(store: .live, client: Client())
    let store: SharedStore
    let client: Client
    private var pending: [UUID: Task<Snapshot, Error>] = [:]

    init(store: SharedStore, client: Client) {
        self.store = store
        self.client = client
    }

    func connect(address: String, token: String) async throws -> Session {
        let session = try await client.connect(address: address, token: token)
        try store.replace(with: session)
        return session
    }

    func sync(minimumAge: TimeInterval = 0) async throws -> Snapshot {
        guard let session = try store.session() else { throw ServiceError.expired }
        if let task = pending[session.id] { return try await task.value }
        if minimumAge > 0, let cached = store.snapshot(), !cached.offline,
           Date().timeIntervalSince(cached.receivedAt) < minimumAge { return cached }
        let task = Task { try await self.fetchSummary(session) }
        pending[session.id] = task
        defer { pending[session.id] = nil }
        return try await task.value
    }

    private func fetchSummary(_ session: Session) async throws -> Snapshot {
        let start = Date()
        do {
            let bytes = try await fetch(.summary, session)
            let summary = try Client.parseSummary(bytes)
            let now = Date()
            let saved = try store.update(for: session) { previous in
                if let previous, previous.receivedAt > start { return previous }
                return previous?.accepting(summary, at: now) ?? Snapshot(summary: summary, receivedAt: now, offline: false)
            }
            guard let saved else { throw ServiceError.storage }
            return saved
        } catch ServiceError.forbidden {
            try store.update(for: session) { _ in nil }
            throw ServiceError.forbidden
        } catch {
            if (error as? ServiceError) != .expired {
                _ = try? store.update(for: session) { cached in
                    var value = cached
                    if let cached, cached.receivedAt <= start { value?.offline = true }
                    return value
                }
            }
            throw error
        }
    }

    private func fetch(_ endpoint: Endpoint, _ session: Session) async throws -> Data {
        guard try store.session()?.id == session.id else { throw ServiceError.expired }
        do {
            let bytes = try await client.get(endpoint, using: session)
            guard try store.session()?.id == session.id else { throw ServiceError.expired }
            return bytes
        } catch ServiceError.expired {
            try store.revoke(session)
            throw ServiceError.expired
        }
    }

    func detail(_ provider: Provider, session: Session) async throws -> Details {
        guard !session.scopes.isDisjoint(with: ["detail", "wallet"]) else { throw ServiceError.forbidden }
        let bytes = try await fetch(.pool(provider), session)
        let result = try Wire.decode(Details.self, bytes)
        guard result.id == provider else { throw ServiceError.incompatible }
        let canReadWallet = provider == .codex && session.scopes.contains("wallet")
        var accounts = session.scopes.contains("detail") ? result.accounts : []
        if !canReadWallet {
            for index in accounts.indices { accounts[index].wallet = nil }
        }
        return Details(id: result.id, label: result.label,
                       accounts: accounts, wallet: canReadWallet ? result.wallet : nil,
                       fable: session.scopes.contains("detail") ? result.fable : nil,
                       usableFablePct: session.scopes.contains("detail") ? result.usableFablePct : nil,
                       issues: session.scopes.contains("detail") ? result.issues : nil,
                       reason: session.scopes.contains("detail") ? result.reason : nil)
    }

    func settings(session: Session, change: ServerSettings.Change? = nil) async throws -> ServerSettings {
        let data = try await fetch(.settings(change?.body()), session)
        return try Wire.decode(ServerSettings.self, data)
    }

    func forecast(session: Session) async throws -> Forecast {
        let bytes = try await fetch(.forecast, session)
        return try Wire.decode(Forecast.self, bytes)
    }
}