import Foundation

// Only this non-secret reference is persisted. Each pairing has its own Keychain item,
// bound to the exact base URL even if someone later edits the preferences file.
struct ServerLink: Codable, Equatable {
    let address: String
    let serviceId: String
    let scopes: [String]
    let pairingID: UUID
    var keyID: String { hashID(address + "\0" + serviceId + "\0" + pairingID.uuidString) }
}

struct ServerKeys {
    let load: (String) -> String?
    let save: (String, String) -> Bool
    private static let service = "fun.ssoo.QuotaPace.server"
    static let keychain = ServerKeys(
        load: { Keys.get($0, service: service) }, save: { Keys.set($0, $1, service: service) })
}

private struct AccessError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Pairing {
    let link: ServerLink
    let token: String
}

final class ServerClient {
    typealias Send = (URLRequest) async throws -> (Data, URLResponse)
    private let send: Send
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    init(send: @escaping Send = { try await ServerClient.session.data(for: $0) }) {
        self.send = send
    }

    private static func base(_ address: String) throws -> String {
        guard let base = Source.validate(address), base.hasPrefix("https://"),
            !base.contains(where: { $0.isWhitespace || $0 == "\\" }),
            let parts = URLComponents(string: base), (1...65535).contains(parts.port ?? 443)
        else { throw ReadError("请填写 HTTPS 地址，移除账号、查询参数和片段。") }
        return base
    }

    private static func validToken(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    func pair(address: String, code: String) async throws -> Pairing {
        struct Reply: Decodable {
            let token, serviceId: String
            let scopes: [String]
        }
        let base = try Self.base(address)
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "-", with: "")
        guard clean.utf8.count == 16, clean.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) })
        else { throw ReadError("邀请码应为 16 位大写英文字母或数字，可含连字符。") }
        let body = try JSONEncoder().encode(["code": clean, "device": "macOS"])
        let reply: Reply = try await request(base, body: body)
        guard Self.validToken(reply.token), !reply.serviceId.isEmpty else { throw ReadError("配对响应格式无效。") }
        let link = ServerLink(address: base, serviceId: reply.serviceId, scopes: reply.scopes, pairingID: UUID())
        return Pairing(link: link, token: reply.token)
    }

    func read(_ link: ServerLink, token: String) async throws -> Snapshot {
        let address = try Self.base(link.address)
        guard address == link.address, Self.validToken(token) else { throw ReadError("连接信息无效，请重新配对。") }
        let snapshot: Snapshot = try await request(address, token: token)
        guard snapshot.groups.allSatisfy({ $0.key == $0.value.id && $0.value.source == "local" }) else {
            throw ReadError("服务器额度分组格式无效。")
        }
        return snapshot
    }

    func collect(_ link: ServerLink, keys: ServerKeys, previous: Snapshot) async -> Outcome {
        do {
            guard let token = keys.load(link.keyID) else { throw AccessError("无法读取钥匙串，请解锁或重新配对。") }
            try Task.checkCancellation()
            let snapshot = try await read(link, token: token)
            return Outcome(snapshot: snapshot, serverMessage: snapshot.errors["local"] ?? "已同步服务器读数")
        } catch {
            // Never keep displaying restricted account data after access has been withdrawn.
            var snapshot = error is AccessError ? Snapshot() : previous
            snapshot.errors["local"] = error.localizedDescription
            return Outcome(snapshot: snapshot, failed: 1, serverMessage: error.localizedDescription)
        }
    }

    private func request<T: Decodable>(_ base: String, body: Data? = nil, token: String? = nil) async throws -> T {
        let pairing = body != nil
        guard let url = URL(string: base + (pairing ? "/v1/pair" : "/v1/mac")) else {
            throw ReadError("服务器地址无效。")
        }
        var request = URLRequest(url: url)
        request.httpMethod = pairing ? "POST" : "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await send(request)
        } catch let e as URLError where e.code == .timedOut {
            throw ReadError("连接服务器超时，请稍后重试。")
        } catch {
            throw ReadError("无法连接 QuotaPace Server，请检查网络和 HTTPS 地址。")
        }
        guard let http = response as? HTTPURLResponse, http.url == url else { throw ReadError("无效的服务器响应。") }
        switch http.statusCode {
        case 200..<300: break
        case 300..<400: throw ReadError("不接受重定向，请使用服务器的最终 HTTPS 地址。")
        case 400 where pairing, 401 where pairing, 410 where pairing: throw ReadError("邀请码无效、已使用或已过期。")
        case 401: throw AccessError("设备授权已撤销，请在「来源」中重新配对。")
        case 403: throw AccessError("权限不足，请联系管理员检查设备权限。")
        case 429: throw ReadError("请求过于频繁，请稍后重试。")
        default: throw ReadError("服务器返回 HTTP \(http.statusCode)。")
        }
        guard data.count < 12 * 1024 * 1024, let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw ReadError("服务器响应格式无效。")
        }
        return value
    }
}