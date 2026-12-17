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
    @Published var showsEmail = true
    @Published var expanded: Set<String> = []
    private var loading: Set<Provider> = []
    private var detailReceivedAt: [Provider: Date] = [:]
    private var forecastReceivedAt: Date?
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

    func currentDetail(_ id: Provider, at now: Date) -> Details? {
        guard let last = snapshot?.receivedAt, now.timeIntervalSince(last) < 86400 else { return nil }
        return details[id]
    }

    @Published private(set) var savingSettings = false
    @Published var showsSettings = false

    func openSettings() { showsSettings = session != nil }
    func closeSettings() { showsSettings = false }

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
        guard session == nil, !busy else { return }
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
        detailReceivedAt.removeAll()
        forecastReceivedAt = nil
        forecast = nil
        forecastError = nil
        expanded.removeAll()
    }

    private func reset() {
        clearDetails()
        session = nil
        closeSettings()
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
            if (error as? ServiceError) == .forbidden {
                message = "当前连接无权查看额度汇总。"
            } else if let snapshot {
                message = failure(error, for: "额度汇总", previous: snapshot.receivedAt)
            } else { message = explanation(error) }
        }
    }

    private func loadForecast(_ session: Session) async {
        do {
            let result = try await repo.forecast(session: session)
            guard self.session?.id == session.id else { return }
            forecast = result
            forecastReceivedAt = .now
            forecastError = nil
        } catch {
            guard self.session?.id == session.id, !expired(error) else { return }
            if (error as? ServiceError) == .forbidden {
                forecast = nil
                forecastReceivedAt = nil
                forecastError = "当前连接无权查看重置预测。"
            } else {
                forecastError = failure(error, for: "重置预测", previous: forecastReceivedAt)
            }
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
            detailReceivedAt[id] = .now
            detailErrors[id] = nil
        } catch {
            guard self.session?.id == session.id, !expired(error) else { return }
            if (error as? ServiceError) == .forbidden {
                details[id] = nil
                detailReceivedAt[id] = nil
                detailErrors[id] = "当前连接无权查看账号明细。"
            } else {
                let previous = currentDetail(id, at: .now) == nil ? nil : detailReceivedAt[id]
                detailErrors[id] = failure(error, for: "账号明细", previous: previous)
            }
        }
    }

    private func expired(_ error: Error) -> Bool {
        guard (error as? ServiceError) == .expired else { return false }
        reset()
        message = ServiceError.expired.localizedDescription
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }

    private func failure(_ error: Error, for subject: String, previous: Date?) -> String {
        let reason = error is DecodingError || (error as? ServiceError) == .incompatible
            ? "数据格式不兼容" : "刷新失败"
        if let previous {
            let age = Stamp.time(previous)
            return "\(subject)\(reason)，沿用\(age == "刚刚" ? age : " " + age)同步的数据。"
        }
        return "\(subject)\(reason)，请稍后重试。"
    }

    private func explanation(_ error: Error) -> String {
        if error is DecodingError { return ServiceError.incompatible.localizedDescription }
        return ((error as? ServiceError) ?? .unavailable).localizedDescription
    }
}