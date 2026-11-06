import BeigeBrand
import Foundation
import Security
import Synchronization

/// The Anthropic API key for Code Beige's built-in Claude chat service, kept in
/// the login Keychain. Only Code Beige reads it, to call Anthropic over HTTPS;
/// Classic apps reach the service over loopback HTTP and never see the key.
///
/// Like Anthropic's SDKs, `ANTHROPIC_API_KEY` in Code Beige's environment is
/// used instead when set, which suits launching a development build.
public enum AnthropicAPIKey {
  private static let service = "\(AppBrand.name) Anthropic API Key"
  private static let account = "default"
  /// Reading the Keychain can show an access prompt, so read it once.
  private static let cached = Mutex<String?>(nil)

  private static var query: [String: Any] { query(service) }

  private static func query(_ service: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
  }

  private static func stored(_ service: String) -> String? {
    var query = query(service)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: AnyObject?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
      let key = String(data: data, encoding: .utf8), !key.isEmpty
    else { return nil }
    return key
  }

  public static var value: String? {
    if let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !key.isEmpty { return key }
    if let key = cached.withLock({ $0 }) { return key }
    guard let key = stored(service) else { return nil }
    cached.withLock { $0 = key }
    return key
  }

  public static var isSet: Bool { value != nil }

  /// Replaces the stored key; an empty key removes it.
  @discardableResult
  public static func save(_ key: String) -> Bool {
    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
    SecItemDelete(query as CFDictionary)
    cached.withLock { $0 = nil }
    guard !trimmed.isEmpty else { return true }
    var item = query
    item[kSecValueData as String] = Data(trimmed.utf8)
    item[kSecAttrLabel as String] = service
    guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return false }
    cached.withLock { $0 = trimmed }
    return true
  }

  /// The last four characters, for showing which key is in use.
  public static var hint: String? {
    guard let value, value.count > 4 else { return nil }
    return "…" + value.suffix(4)
  }
}
