import Foundation

enum ServiceError: Error, LocalizedError {
    case address, invitation, expired, forbidden, unavailable, incompatible, storage

    var errorDescription: String? {
        switch self {
        case .address: return "请输入完整的 HTTPS 服务地址，去掉账户、查询参数和片段。"
        case .invitation: return "请检查 16 位配对码。若已过期，请重新生成。"
        case .expired: return "设备授权已失效，请重新配对。"
        case .forbidden: return "此设备无权查看这项数据。"
        case .unavailable: return "暂时无法连接服务，请检查网络和地址后重试。"
        case .incompatible: return "服务数据格式不兼容。"
        case .storage: return "无法读取共享存储，请解锁设备并检查签名与共享权限。"
        }
    }
}

enum Endpoint {
    case pair(String), summary, forecast, pool(Provider)

    static func base(_ address: String) throws -> URL {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, let url = parts.url else { throw ServiceError.address }
        return url
    }

    static func invitation(_ value: String) throws -> String {
        let code = value.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != "-" }
        guard code.utf8.count == 16, code.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) })
        else { throw ServiceError.invitation }
        return code
    }

    func request(_ base: URL, token: String?) throws -> URLRequest {
        let path: String
        switch self {
        case .pair: path = "pair"
        case .summary: path = "summary"
        case .forecast: path = "forecast"
        case .pool(let provider): path = "pools/" + provider.rawValue
        }
        let checked = try Self.base(base.absoluteString)
        var request = URLRequest(url: checked.appendingPathComponent("v1/" + path), timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if case .pair(let code) = self {
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(["code": Self.invitation(code), "device": "iPad"])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else {
            guard let token, !token.isEmpty, !token.contains(where: { $0.isWhitespace }) else { throw ServiceError.expired }
            request.httpMethod = "GET"
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        return request
    }
}

struct Details: Decodable {
    struct Account: Decodable {
        let label, plan: String
        let windows: [Window]
    }
    struct Window: Decodable {
        let period: String
        let usedPct, rawUsedPct, capPct, expectedUsedPct: Double?
        var rawExpected: Double? {
            guard let capPct, let expectedUsedPct else { return nil }
            return capPct * expectedUsedPct / 100
        }
        let resetAt: Date?
        let estimated: Bool
        var title: String {
            switch period {
            case "5h": return "5 小时"
            case "7d": return "7 天"
            case "fable/7d": return "Fable 周"
            default: return period
            }
        }
    }
    struct Wallet: Decodable {
        let credits: Double?
        let expiries: [Date?]
    }
    let id: Provider
    let label: String
    let accounts: [Account]
    let wallet: Wallet?
    let usableFablePct: Double?
}
