import AddictBridge
import Foundation
import Security

protocol KeyStore {
    func read() -> KeyRead
    func save(_ key: String) -> KeyStoreResult
    func delete() -> KeyStoreResult
}

struct KeychainStore: KeyStore {
    let service: String
    let account: String
    private let add: (CFDictionary) -> OSStatus

    init(service: String = "io.github.doqhu.Addict", account: String = "deepl-api-key",
         add: @escaping (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }) {
        self.service = service
        self.account = account
        self.add = add
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func read() -> KeyRead {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return .failed(failure: .missing) }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else {
            return .failed(failure: .unreadable)
        }
        return .loaded(key: key)
    }

    func save(_ key: String) -> KeyStoreResult {
        let data = Data(key.utf8)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = add(item as CFDictionary)
        if status == errSecDuplicateItem {
            return outcome(SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary))
        }
        return outcome(status)
    }

    func delete() -> KeyStoreResult {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecItemNotFound ? .success : outcome(status)
    }

    private func outcome(_ status: OSStatus) -> KeyStoreResult {
        if status == errSecSuccess { return .success }
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? String(status)
        return .failed(failure: .failed(detail: detail))
    }
}
