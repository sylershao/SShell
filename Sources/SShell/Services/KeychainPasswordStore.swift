import Foundation
import Security

enum KeychainPasswordStoreError: LocalizedError {
    case unexpectedStatus(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return message
            }
            return "Keychain returned status \(status)."
        case .invalidData:
            return "The saved Keychain item is not valid UTF-8 text."
        }
    }
}

struct KeychainPasswordStore {
    private let service = "SShell SSH Password"

    func hasPassword(for serverID: ServerProfile.ID) -> Bool {
        var query = baseQuery(for: serverID)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func password(for serverID: ServerProfile.ID) throws -> String? {
        var query = baseQuery(for: serverID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainPasswordStoreError.unexpectedStatus(status)
        }
        guard let data = item as? Data, let password = String(data: data, encoding: .utf8) else {
            throw KeychainPasswordStoreError.invalidData
        }
        return password
    }

    func save(_ password: String, for serverID: ServerProfile.ID) throws {
        let data = Data(password.utf8)
        var query = baseQuery(for: serverID)
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainPasswordStoreError.unexpectedStatus(updateStatus)
        }

        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(query as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainPasswordStoreError.unexpectedStatus(addStatus)
        }
    }

    func deletePassword(for serverID: ServerProfile.ID) {
        let query = baseQuery(for: serverID)
        SecItemDelete(query as CFDictionary)
    }

    private func baseQuery(for serverID: ServerProfile.ID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID.uuidString
        ]
    }
}

