import Foundation
import Security

enum CloudCredentialError: LocalizedError {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychain(let status):
            "Could not access the macOS Keychain (\(SecCopyErrorMessageString(status, nil) as String? ?? "code \(status)"))."
        }
    }
}

/// Stores the cloud proofreading credential only in the user's login Keychain.
struct CloudCredentialStore: Sendable {
    private let service: String
    private let account = "proofreading-api-key"

    init(service: String = Bundle.main.bundleIdentifier ?? "com.mshl.ghostwriter") {
        self.service = service + ".cloud-proofreading"
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    func key() throws -> String? {
        var request = query
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
                throw CloudCredentialError.keychain(errSecDecode)
            }
            return value
        case errSecItemNotFound:
            return nil
        default:
            throw CloudCredentialError.keychain(status)
        }
    }

    func save(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { try delete(); return }
        let data = Data(trimmed.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = data
            item[kSecAttrLabel] = "Ghostwriter cloud proofreading API key"
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw CloudCredentialError.keychain(addStatus) }
        } else if status != errSecSuccess {
            throw CloudCredentialError.keychain(status)
        }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CloudCredentialError.keychain(status)
        }
    }

    var hasCredential: Bool {
        (try? key())?.isEmpty == false
    }
}
