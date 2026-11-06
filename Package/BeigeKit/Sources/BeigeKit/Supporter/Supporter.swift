import Foundation
import Observation

/// Whether this Mac has a supporter key, and so the supporter extras. The key lives in
/// UserDefaults (it isn't a secret) and is checked again at every launch, so editing the
/// stored value unlocks nothing.
@MainActor
@Observable
public final class Supporter {
  public static let shared = Supporter()

  static let defaultsKey = "CodeBeige.supporterKey"

  /// Debug builds have every extra, so contributors can work on them.
  #if DEBUG
    public static let debugUnlocksEverything = true
  #else
    public static let debugUnlocksEverything = false
  #endif

  public private(set) var key: SupporterKey?
  private let defaults: UserDefaults
  private let publicKey: Data
  private let unlocksEverything: Bool

  public init(
    defaults: UserDefaults = .standard,
    publicKey: Data = Data(base64Encoded: AppBrand.supporterPublicKey) ?? Data(),
    unlocksEverything: Bool = Supporter.debugUnlocksEverything
  ) {
    self.defaults = defaults
    self.publicKey = publicKey
    self.unlocksEverything = unlocksEverything
    key = defaults.string(forKey: Self.defaultsKey).flatMap { try? SupporterKey.verify($0, publicKey: publicKey) }
  }

  /// Whether the supporter extras are on.
  public var unlocksExtras: Bool { key != nil || unlocksEverything }

  /// Checks the key and, if it's good, keeps it in place of any other.
  @discardableResult
  public func enter(_ text: String) throws(SupporterKeyError) -> SupporterKey {
    let key = try SupporterKey.verify(text, publicKey: publicKey)
    defaults.set(key.token, forKey: Self.defaultsKey)
    self.key = key
    return key
  }

  public func remove() {
    defaults.removeObject(forKey: Self.defaultsKey)
    key = nil
  }
}
