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
    @Published var showGuide = false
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
        return route == .overview ? pools.first?.id : nil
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
            showGuide = true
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
        snapshot = nil
        route = .overview
        showGuide = false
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
            if let selection { await loadDetail(selection, force: true) }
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
