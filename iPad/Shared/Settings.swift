import Foundation

struct ServerSettings: Decodable {
    struct Source: Decodable, Identifiable, Equatable {
        let id: String
        var name, url, prefix: String
        var enabled: Bool
        var providers: [Provider]
        let hasKey: Bool
    }

    let revision: String
    let sources: [Source]
    let geminiEnabled: Bool
    let staleMinutes: Int
    private static let minuteRange = 1...1440

    private enum CodingKeys: String, CodingKey {
        case revision, sources, refresh, staleMinutes, geminiEnabled
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        revision = try values.decode(String.self, forKey: .revision)
        sources = try values.decode([Source].self, forKey: .sources)
        let refresh = try values.nestedContainer(keyedBy: CodingKeys.self, forKey: .refresh)
        staleMinutes = try refresh.decodeIfPresent(Int.self, forKey: .staleMinutes) ?? 30
        guard Self.minuteRange.contains(staleMinutes) else { throw ServiceError.incompatible }
        geminiEnabled = try values.decodeIfPresent(Bool.self, forKey: .geminiEnabled)
            ?? refresh.decode(Bool.self, forKey: .geminiEnabled)
    }

    static func parseMinutes(_ text: String) -> Int? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(text),
              minuteRange.contains(value) else { return nil }
        return value
    }
}

extension ServerSettings {
    enum Action {
        case source(Source, key: String = "", clearKey: Bool = false, test: Bool = false)
        case remove(String)
        case refresh(Int)
        case gemini(Bool)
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
            case .refresh(let minutes):
                guard ServerSettings.minuteRange.contains(minutes) else { throw ServiceError.invalidSettings }
                fields["action"] = "refresh"
                fields["refresh"] = ["staleMinutes": minutes]
            case .gemini(let enabled):
                fields["action"] = "gemini"
                fields["enabled"] = enabled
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
