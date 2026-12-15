import Foundation

struct ServerSettings: Decodable {
    struct Source: Decodable, Identifiable, Equatable {
        let id: String
        var name, url, prefix: String
        var enabled: Bool
        var providers: [Provider]
        let hasKey: Bool
    }
    struct Account: Decodable, Identifiable, Equatable {
        let id, sourceId: String
        let provider: Provider
        let label, plan: String
        var enabled: Bool
        var caps, weights: [String: Double]

        static func numbers(_ input: [String: String], limit: Double) throws -> [String: Double] {
            var values: [String: Double] = [:]
            for (period, text) in input {
                let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: ",", with: ".")
                if normalized.isEmpty { continue }
                guard let number = Double(normalized), number > 0, number <= limit else {
                    throw ServiceError.invalidSettings
                }
                values[period] = number
            }
            return values
        }
    }
    struct Refresh: Codable, Equatable {
        var magpieMinutes, geminiMinutes: Int
        var refreshStale: Bool
        var staleMinutes: Int
        var geminiEnabled: Bool
    }
    let revision: String
    let sources: [Source]
    let accounts: [Account]
    let refresh: Refresh
}

extension ServerSettings {
    enum Action {
        case source(Source, key: String = "", clearKey: Bool = false, test: Bool = false)
        case remove(String)
        case account(Account)
        case resetAccount(String)
        case refresh(Refresh)
    }

    // Bind an edit to its original revision, including the original gateway address.
    struct Change {
        let original: ServerSettings
        let action: Action

        func body() throws -> Data {
            var fields: [String: Any] = ["revision": original.revision]
            switch action {
            case let .source(source, key, clearKey, test):
                let old = original.sources.first { $0.id == source.id }
                let local = source.id == "local"
                let validURL = local ? source.url == "http://127.0.0.1:3425" : (try? Endpoint.base(source.url)) != nil
                guard source.id.isEmpty ? original.sources.count < 8 : old != nil,
                      validURL, !source.url.contains(where: \.isWhitespace),
                      !source.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !source.prefix.hasPrefix("/"), !source.prefix.hasSuffix("/"),
                      !source.providers.isEmpty, source.providers.allSatisfy({ $0 != .gemini }),
                      !clearKey || key.isEmpty else { throw ServiceError.invalidSettings }
                if old?.hasKey == true, old?.url != source.url, key.isEmpty, !clearKey {
                    throw ServiceError.reenterKey
                }
                var value: [String: Any] = ["id": source.id, "name": source.name, "url": source.url,
                                            "prefix": source.prefix, "enabled": source.enabled,
                                            "providers": source.providers.map(\.rawValue)]
                if !key.isEmpty { value["key"] = key }
                if clearKey { value["clearKey"] = true }
                fields["action"] = test ? "test" : "source"
                fields["source"] = value
            case .account(let account):
                guard account.caps.values.allSatisfy({ $0 > 0 && $0 <= 100 }),
                      account.weights.values.allSatisfy({ $0 > 0 && $0 <= 1000 }) else {
                    throw ServiceError.invalidSettings
                }
                fields["action"] = "account"
                fields["account"] = ["id": account.id, "enabled": account.enabled,
                                     "caps": account.caps, "weights": account.weights] as [String: Any]
            case .resetAccount(let id):
                fields["action"] = "resetAccount"
                fields["id"] = id
            case .refresh(let refresh):
                guard [refresh.magpieMinutes, refresh.geminiMinutes, refresh.staleMinutes]
                    .allSatisfy({ (1...1440).contains($0) }) else { throw ServiceError.invalidSettings }
                fields["action"] = "refresh"
                fields["refresh"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(refresh))
            case .remove(let id):
                guard id != "local", original.sources.contains(where: { $0.id == id }) else {
                    throw ServiceError.invalidSettings
                }
                fields["action"] = "remove"
                fields["id"] = id
            }
            return try JSONSerialization.data(withJSONObject: fields)
        }
    }

    func change(_ action: Action) -> Change { Change(original: self, action: action) }
}
