import SwiftUI
import WidgetKit

@MainActor final class Dashboard: ObservableObject {
    @Published private(set) var session: Session?
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var details: [Provider: Details] = [:]
    @Published private(set) var detailErrors: [Provider: String] = [:]
    @Published private(set) var forecast: Forecast?
    @Published private(set) var forecastError: String?
    @Published private(set) var busy = false
    @Published var message: String?
    @Published var route: Route = .overview
    @Published var expanded: Set<String> = []
    private var loading: Set<Provider> = []
    private let store: SharedStore
    private let repo: Repository

    init(store: SharedStore = .live, repo: Repository = .shared) {
        self.store = store
        self.repo = repo
        restore()
    }

    var pools: [Pool] { snapshot?.summary.pools ?? [] }
    var selection: Provider? {
        if case .pool(let id) = route { return id }
        if route == .fable { return .claude }
        if route == .wallet { return .codex }
        return route == .overview ? pools.first?.id : nil
    }

    @Published private(set) var settingsProvider: Provider?
    @Published private(set) var savingSettings = false
    private var previousRoute: Route = .overview

    func manageAccounts(_ provider: Provider? = nil) {
        if route != .settings { previousRoute = route }
        settingsProvider = provider
        route = .settings
    }

    func closeSettings() {
        settingsProvider = nil
        route = previousRoute
        previousRoute = .overview
    }

    func settings(_ change: ServerSettings.Change? = nil) async throws -> ServerSettings {
        guard let session else { throw ServiceError.expired }
        if change != nil { savingSettings = true }
        defer { if change != nil { savingSettings = false } }
        do {
            let result = try await repo.settings(session: session, change: change)
            guard self.session?.id == session.id else { throw CancellationError() }
            return result
        } catch {
            if self.session?.id == session.id { _ = expired(error) }
            throw error
        }
    }

    func restore() {
        do {
            let saved = try store.session()
            if saved?.id != session?.id { reset() }
            session = saved
            snapshot = store.snapshot()
            if snapshot == nil { clearDetails() }
        } catch { reset(); message = ServiceError.storage.localizedDescription }
    }

    func connect(address: String, token: String) async {
        guard !busy else { return }
        busy = true
        message = nil
        do {
            session = try await repo.connect(address: address, token: token)
        } catch { message = explanation(error) }
        busy = false
        if session != nil { await sync() }
    }

    func disconnect() {
        guard let session else { return }
        do { try store.revoke(session); reset(); WidgetCenter.shared.reloadAllTimelines() }
        catch { message = ServiceError.storage.localizedDescription }
    }

    private func clearDetails() {
        details.removeAll()
        detailErrors.removeAll()
        forecast = nil
        forecastError = nil
        expanded.removeAll()
    }

    private func reset() {
        clearDetails()
        session = nil
        settingsProvider = nil
        previousRoute = .overview
        snapshot = nil
        route = .overview
        message = nil
    }

    func sync() async {
        guard !busy, let session else { return }
        busy = true
        message = nil
        defer { busy = false; WidgetCenter.shared.reloadAllTimelines() }
        do {
            let result = try await repo.sync()
            guard self.session?.id == session.id else { return }
            snapshot = result
            details = details.filter { key, _ in pools.contains { $0.id == key } }
            async let events: Void = loadForecast(session)
            let first = selection
            if let first { await loadDetail(first, force: true) }
            for pool in pools where pool.id != first {
                guard self.session?.id == session.id else { break }
                await loadDetail(pool.id, force: true)
            }
            await events
        } catch {
            guard self.session?.id == session.id else { return }
            restore()
            message = explanation(error)
        }
    }

    private func loadForecast(_ session: Session) async {
        do {
            let result = try await repo.forecast(session: session)
            guard self.session?.id == session.id else { return }
            forecast = result
            forecastError = nil
        } catch {
            guard self.session?.id == session.id, !expired(error) else { return }
            if (error as? ServiceError) == .forbidden { forecast = nil }
            forecastError = explanation(error)
        }
    }

    func loadDetail(_ id: Provider, force: Bool = false) async {
        guard let session, pools.contains(where: { $0.id == id }), !loading.contains(id),
              force || details[id] == nil else { return }
        loading.insert(id)
        defer { loading.remove(id) }
        do {
            let result = try await repo.detail(id, session: session)
            guard self.session?.id == session.id else { return }
            details[id] = result
            detailErrors[id] = nil
        } catch {
            guard self.session?.id == session.id, !expired(error) else { return }
            if (error as? ServiceError) == .forbidden { details[id] = nil }
            detailErrors[id] = explanation(error)
        }
    }

    private func expired(_ error: Error) -> Bool {
        guard (error as? ServiceError) == .expired else { return false }
        reset()
        message = ServiceError.expired.localizedDescription
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }

    private func explanation(_ error: Error) -> String {
        if error is DecodingError { return ServiceError.incompatible.localizedDescription }
        return ((error as? ServiceError) ?? .unavailable).localizedDescription
    }
}