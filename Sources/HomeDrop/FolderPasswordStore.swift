import Foundation
import Security

enum PasswordStoreError: LocalizedError {
    case keychain(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .keychain(let status): "Ошибка связки ключей: \(status)"
        case .invalidData: "Пароль в связке ключей повреждён"
        }
    }
}

struct FolderPasswordStore {
    private let service = "com.homedrop.personal.folder-password"

    // Security.framework принимает параметры запроса только как словарь CFDictionary.
    private func query(address: String, device: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(address)|\(device)",
        ]
    }

    func save(_ password: String, address: String, device: String) throws {
        let query = query(address: address, device: device)
        let data = Data(password.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw PasswordStoreError.keychain(status) }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw PasswordStoreError.keychain(addStatus) }
    }

    func load(address: String, device: String) throws -> String? {
        var attributes = query(address: address, device: device)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw PasswordStoreError.keychain(status) }
        guard let data = result as? Data, let password = String(data: data, encoding: .utf8) else {
            throw PasswordStoreError.invalidData
        }
        return password
    }

    func remove(address: String, device: String) throws {
        let status = SecItemDelete(query(address: address, device: device) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PasswordStoreError.keychain(status)
        }
    }
}
