import Foundation
import Security

enum KeychainError: Error {
    case itemNotFound
    case unableToConvertData
    case unexpectedStatus(OSStatus)
}

class Keychain {
    private let appId = "com.milanave.lmwallet"
    private let tokenKey = "apiToken" // Use a constant for the token account name
    private let sharedAccessGroup = "group.com.littlebluebug.AppleCardSync"
    
    /// Debug helper. Lists item names only; never fetches or prints secret values.
    public func listAllKeychainItems() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
            kSecAttrAccessGroup as String: sharedAccessGroup
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecSuccess {
            if let items = result as? [[String: Any]] {
                for item in items {
                    if let service = item[kSecAttrService as String] as? String,
                       let account = item[kSecAttrAccount as String] as? String {
                        print("Service: \(service), Account: \(account)")
                    }
                }
            }
        } else if status == errSecItemNotFound {
            print("No Keychain items found.")
        } else {
            print("Failed to retrieve Keychain items: \(String(describing: SecCopyErrorMessageString(status, nil)))")
        }
    }
    
    /// Replaces the stored token in place so the item is never missing: the app
    /// and the background extension share it, and a delete-then-add would leave
    /// a gap where a concurrent read sees no token, or lose it if the add failed.
    /// Throws on failure, leaving any previously stored token untouched.
    func storeTokenInKeychain(token: String) throws {
        let tokenData = Data(token.utf8)
        let itemQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: appId,
            kSecAttrAccount as String: tokenKey,
            kSecAttrAccessGroup as String: sharedAccessGroup
        ]

        let updateStatus = SecItemUpdate(
            itemQuery as CFDictionary,
            [kSecValueData as String: tokenData] as CFDictionary
        )
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            print("❌ Failed to update Keychain item: \(String(describing: SecCopyErrorMessageString(updateStatus, nil)))")
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        // First save on this device: create the item
        var addQuery = itemQuery
        addQuery[kSecValueData as String] = tokenData
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            print("❌ Failed to add Keychain item: \(String(describing: SecCopyErrorMessageString(addStatus, nil)))")
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    func retrieveTokenFromKeychain() throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: appId,
            kSecAttrAccount as String: tokenKey,
            kSecReturnData as String: kCFBooleanTrue!,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecAttrAccessGroup as String: sharedAccessGroup
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        switch status {
        case errSecSuccess:
            // Convert data to a string
            if let data = item as? Data, let token = String(data: data, encoding: .utf8) {
                //print("retrieveTokenFromKeychain returning \(token)")
                return token
            } else {
                throw KeychainError.unableToConvertData
            }
        case errSecItemNotFound:
            throw KeychainError.itemNotFound
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
