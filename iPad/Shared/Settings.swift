import Foundation

struct ServerSettings: Decodable {
    struct Source: Decodable, Identifiable, Equatable {
        let id: String
        var name, url, prefix: String
        var enabled: Bool
        var providers: [Provider]
        let hasKey: Bool
    }

    struct GeminiCaps: Decodable, Equatable {
        let short: Double?
        let weekly: Double?
        private enum CodingKeys: String, CodingKey { case short = "5h", weekly = "7d" }
        init(short: Double? = nil, weekly: Double? = nil) {
            self.short = short
            self.weekly = weekly
        }
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            short = try box.decodeIfPresent(Double.self, forKey: .short)
            weekly = try box.decodeIfPresent(Double.self, forKey: .weekly)
        }
    }

    struct CapInputError: Error, LocalizedError {
        var errorDescription: String? { "额度上限需为 0.01 到 100 之间的百分比，最多两位小数。" }
    }

    let revision: String
    let sources: [Source]
    let geminiEnabled: Bool
    let geminiCaps: GeminiCaps?
    let staleMinutes: Int
    private static let minuteRange = 1...1440

    private enum CodingKeys: String, CodingKey {
        case revision, sources, refresh, staleMinutes, geminiEnabled, geminiCaps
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
        geminiCaps = try values.decodeIfPresent(GeminiCaps.self, forKey: .geminiCaps)
    }

    static func parseMinutes(_ text: String) -> Int? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(text),
              minuteRange.contains(value) else { return nil }
        return value
    }

    static func parseCap(_ text: String) throws -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard trimmed.range(of: #"^\d+(?:\.\d{1,2})?$"#, options: .regularExpression) != nil,
              let value = Double(trimmed), value.isFinite, (0.01...100).contains(value)
        else { throw CapInputError() }
        return value
    }

    static func capText(_ value: Double?) -> String {
        guard let value else { return "" }
        return String(format: "%.2f", value).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }

    private static func validCap(_ value: Double?) -> Bool {
        guard let value else { return true }
        return value.isFinite && (0.01...100).contains(value)
    }
}

extension ServerSettings {
    enum Action {
        case source(Source, key: String = "", clearKey: Bool = false, test: Bool = false)
        case remove(String)
        case refresh(Int)
        case gemini(Bool)
        case geminiCaps(Double?, Double?)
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
            case .geminiCaps(let short, let weekly):
                guard ServerSettings.validCap(short), ServerSettings.validCap(weekly) else {
                    throw ServiceError.invalidSettings
                }
                fields["action"] = "geminiCaps"
                fields["geminiCaps"] = [
                    "5h": short.map { $0 as Any } ?? NSNull(),
                    "7d": weekly.map { $0 as Any } ?? NSNull(),
                ]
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
