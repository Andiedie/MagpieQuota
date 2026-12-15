import Foundation
import Security
import Darwin

protocol Vault {
    func read() throws -> Session?
    func write(_ session: Session?) throws
}

private struct KeychainVault: Vault {
    private func query() throws -> [String: Any] {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SharedKeychainGroup") as? String,
              !group.isEmpty else { throw ServiceError.storage }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "fun.ssoo.quotapace",
                kSecAttrAccount as String: "paired-device",
                kSecAttrAccessGroup as String: group]
    }

    func read() throws -> Session? {
        var fields = try query()
        fields[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(fields as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data else { throw ServiceError.storage }
        return try JSONDecoder().decode(Session.self, from: bytes)
    }

    func write(_ session: Session?) throws {
        let key = try query()
        guard let session else {
            let status = SecItemDelete(key as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw ServiceError.storage }
            return
        }
        let fields: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(session),
                                   kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(fields) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ServiceError.storage }
    }
}

struct SharedStore {
    static let live = SharedStore(directory: FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: "group.fun.ssoo.quotapace"), vault: KeychainVault())
    let directory: URL?
    let vault: Vault
    private struct Cache: Codable {
        let owner: UUID
        let value: Snapshot
    }

    // Hold the cross-process lock only during local reads and commits, never over HTTPS.
    private func locked<T>(_ body: (URL) throws -> T) throws -> T {
        guard let directory else { throw ServiceError.storage }
        let fd = open(directory.appendingPathComponent("sync.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw ServiceError.storage }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw ServiceError.storage }
        defer { flock(fd, LOCK_UN) }
        return try body(directory.appendingPathComponent("summary.json"))
    }

    func session() throws -> Session? { try locked { _ in try vault.read() } }

    private func cached(_ url: URL, for owner: UUID) -> Snapshot? {
        guard let bytes = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(Cache.self, from: bytes), cache.owner == owner else { return nil }
        return cache.value
    }

    func snapshot() -> Snapshot? {
        try? locked { url -> Snapshot? in
            guard let owner = try vault.read()?.id else { return nil }
            return cached(url, for: owner)
        }
    }

    func replace(with session: Session) throws {
        try locked { url in
            try vault.write(session)
            try? FileManager.default.removeItem(at: url)
        }
    }

    func revoke(_ session: Session) throws {
        try locked { url in
            guard try vault.read()?.id == session.id else { return }
            try vault.write(nil)
            try? FileManager.default.removeItem(at: url)
        }
    }

    @discardableResult
    func update(for session: Session, _ transform: (Snapshot?) -> Snapshot?) throws -> Snapshot? {
        try locked { url in
            guard try vault.read()?.id == session.id else { throw ServiceError.expired }
            guard let snapshot = transform(cached(url, for: session.id)) else {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                return nil
            }
            let bytes = try JSONEncoder().encode(Cache(owner: session.id, value: snapshot))
            try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return snapshot
        }
    }
}
