//
//  KeychainStore.swift
//  boringNotch
//
//  Small wrapper over the Security framework's generic-password items, for
//  secrets (API keys, tokens) that must not live in UserDefaults.
//

import Foundation
import Security

struct KeychainStore: Sendable {
    /// The item service: the app's bundle identifier plus a feature suffix,
    /// so each feature's items can be listed and removed on their own.
    let service: String

    init(feature: String) {
        service = "\(Bundle.main.bundleIdentifier ?? "dev.lovinmaxwell.notchyard").\(feature)"
    }

    struct Failure: Error, LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return "Keychain error: \(message)"
        }
    }

    func string(for account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Stores `value` for `account`; an empty or nil value removes the item.
    func set(_ value: String?, for account: String) throws {
        guard let value, !value.isEmpty else {
            try remove(account)
            return
        }
        let data = Data(value.utf8)
        let query = baseQuery(account: account)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw Failure(status: addStatus) }
        default:
            throw Failure(status: status)
        }
    }

    func remove(_ account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
