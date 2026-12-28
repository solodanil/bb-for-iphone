import Foundation
import Security

nonisolated struct StoredAccess: Codable, Hashable, Sendable {
    var device: DeviceCredential
    var session: ServerSession?
    /// Доступ отозван: ключ уже стёрт, а адрес нужен экрану повторного входа.
    var isRevoked = false
}

nonisolated protocol CredentialStoring: Sendable {
    func load() -> StoredAccess?
    func save(_ access: StoredAccess) throws
    func clear()
}

/// Ключ не уходит в iCloud и резервные копии и не читается, пока телефон не разблокировали после включения.
nonisolated struct KeychainStore: CredentialStoring {
    var service = "SoloSystems.BBApp.access"
    /// Общая группа Keychain, если ключ нужен и расширению.
    var group: String?
    private let account = "device"

    struct KeychainError: Error { let status: OSStatus }

    init(service: String = "SoloSystems.BBApp.access", group: String? = nil) {
        self.service = service
        self.group = group
    }

    private var query: [CFString: Any] {
        var query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        if let group { query[kSecAttrAccessGroup] = group }
        return query
    }

    func load() -> StoredAccess? {
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(StoredAccess.self, from: data)
    }

    func save(_ access: StoredAccess) throws {
        let values: [CFString: Any] = [
            kSecValueData: try JSONEncoder().encode(access),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    /// Правит запись, только если она ещё есть.
    func update(_ access: StoredAccess) {
        guard let data = try? JSONEncoder().encode(access) else { return }
        SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
    }

    func clear() { SecItemDelete(query as CFDictionary) }
}
