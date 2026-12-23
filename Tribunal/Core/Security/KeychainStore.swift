import Foundation
import Security

/// Items the app stores in the Keychain. Secrets live here and nowhere else (CLAUDE.md §0.2).
enum KeychainItem: String, CaseIterable, Sendable, Identifiable {
    case fmpAPIKey = "fmp.apikey"
    case claudeAPIKey = "claude.apikey"
    case zoyaAPIKey = "zoya.apikey"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fmpAPIKey: "FMP API key"
        case .claudeAPIKey: "Claude API key"
        case .zoyaAPIKey: "Zoya API key (halal screen)"
        }
    }
}

enum KeychainError: Error, LocalizedError, Equatable {
    case unexpectedStatus(OSStatus)
    case invalidData
    case emptyValue

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
            return "Keychain error \(status): \(message)"
        case .invalidData:
            return "Keychain item could not be decoded."
        case .emptyValue:
            return "Key is empty."
        }
    }
}

/// Thin, synchronous wrapper over the generic-password Keychain class.
/// Items are device-only and readable only while unlocked: they never sync to iCloud or restore to another device.
struct KeychainStore: Sendable {
    let service: String

    init(service: String = Bundle.main.bundleIdentifier ?? "tribunal") {
        self.service = service
    }

    func read(_ item: KeychainItem) throws -> String? {
        var query = baseQuery(for: item)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
                throw KeychainError.invalidData
            }
            return value
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    func write(_ value: String, for item: KeychainItem) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KeychainError.emptyValue }
        guard let data = trimmed.data(using: .utf8) else { throw KeychainError.invalidData }

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(baseQuery(for: item) as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var addQuery = baseQuery(for: item)
            addQuery.merge(attributes) { _, new in new }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
        default:
            throw KeychainError.unexpectedStatus(updateStatus)
        }
    }

    func delete(_ item: KeychainItem) throws {
        let status = SecItemDelete(baseQuery(for: item) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    private func baseQuery(for item: KeychainItem) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: item.rawValue,
        ]
    }
}
