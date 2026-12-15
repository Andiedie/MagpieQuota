import Foundation

enum ServiceError: Error, LocalizedError {
    case address, invalidToken, rejectedToken, expired, forbidden, unavailable, incompatible, storage
    case readOnly, unsupported, conflict, invalidSettings, gateway, reenterKey

    var errorDescription: String? {
        switch self {
        case .address: return "请输入完整的 HTTPS 服务器地址，去掉账号、查询参数和片段。"
        case .invalidToken: return "Token 需包含 1 至 256 个可见 ASCII 字符，不能含空格。"
        case .rejectedToken: return "服务器拒绝连接，请核对服务器地址和 Token。Token 区分大小写。"
        case .expired: return "设备凭证已失效，请使用服务器地址和 Token 重新连接。"
        case .forbidden: return "此设备无权查看这项数据。"
        case .unavailable: return "暂时无法连接服务器，请检查网络和服务器地址后重试。"
        case .incompatible: return "服务数据格式不兼容。"
        case .reenterKey: return "更换地址后，请重新输入或清除网关密钥。"
        case .readOnly: return "当前连接仅可读取额度，无法管理共享设置。"
        case .unsupported: return "服务器暂不支持共享设置。"
        case .conflict: return "共享设置已变更，请重新载入。"
        case .invalidSettings: return "设置无效，请核对输入。"
        case .gateway: return "无法连接网关，请核对地址和密钥。"
        case .storage: return "无法读取共享存储，请解锁设备并检查签名与共享权限。"
        }
    }
}

enum Endpoint {
    case pair(String), summary, forecast, pool(Provider), settings(Data?)

    static func base(_ address: String) throws -> URL {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, let url = parts.url else { throw ServiceError.address }
        return url
    }

    private static func sharedToken(_ value: String) throws -> String {
        let token = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...256).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ServiceError.invalidToken }
        return token
    }

    func request(_ base: URL, token: String?) throws -> URLRequest {
        let path: String
        switch self {
        case .pair: path = "pair"
        case .summary: path = "summary"
        case .settings: path = "settings"
        case .forecast: path = "forecast"
        case .pool(let provider): path = "pools/" + provider.rawValue
        }
        let checked = try Self.base(base.absoluteString)
        var request = URLRequest(url: checked.appendingPathComponent("v1/" + path), timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if case .pair(let input) = self {
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(["token": Self.sharedToken(input), "device": "iPad"])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else {
            guard let token, !token.isEmpty, !token.contains(where: { $0.isWhitespace }) else { throw ServiceError.expired }
            request.httpMethod = "GET"
            if case .settings(let body) = self {
                request.cachePolicy = .reloadIgnoringLocalCacheData
                if let body {
                    request.httpMethod = "POST"
                    request.httpBody = body
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
            }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        return request
    }
}

struct Details: Decodable {
    struct Account: Decodable {
        let label, plan: String
        let email: String?
        let windows: [Window]

        var displayName: String {
            guard let address = email?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !address.isEmpty else { return label }
            return address
        }
    }
    struct Window: Decodable {
        let period: String
        let weight: Double?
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
    struct Fable: Decodable {
        let usedPct, expectedUsedPct, paceUsedPp, recoveryPp: Double?
        let nextResetAt: Date?
    }
    let fable: Fable?
    let usableFablePct: Double?
}
