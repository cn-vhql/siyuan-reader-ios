import Foundation
import Security

/// API token 存 Keychain，不落 UserDefaults。
enum KeychainStore {
  private static let service = "com.siyuanreader.app.token"

  static func save(token: String, for account: String) {
    let data = Data(token.utf8)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account
    ]
    SecItemDelete(query as CFDictionary)

    var add = query
    add[kSecValueData as String] = data
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    SecItemAdd(add as CFDictionary, nil)
  }

  static func load(for account: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
          let data = item as? Data,
          let token = String(data: data, encoding: .utf8)
    else { return nil }
    return token
  }

  static func delete(for account: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account
    ]
    SecItemDelete(query as CFDictionary)
  }

  // 非敏感信息用 UserDefaults
  private static let baseURLKey = "siyuan.baseURL"

  static func saveBaseURL(_ value: String) {
    UserDefaults.standard.set(value, forKey: baseURLKey)
  }

  static func loadBaseURL() -> String? {
    UserDefaults.standard.string(forKey: baseURLKey)
  }

  static func clearBaseURL() {
    UserDefaults.standard.removeObject(forKey: baseURLKey)
  }
}
