import Foundation
import Testing

@testable import BeigeKit

struct SupporterKeyTests {
  struct Vectors: Decodable {
    struct Payload: Decodable { let version: Int; let product, name, issued, purchase: String }
    struct Valid: Decodable { let token: String; let payload: Payload }
    struct Invalid: Decodable { let token, reason: String }
    let publicKey: String
    let valid: [Valid]
    let invalid: [Invalid]
  }

  static let vectors: Vectors = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("../../../../Services/SupporterKeys/test-vectors.json").standardizedFileURL
    return try! JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
  }()
  static var publicKey: Data { Data(base64Encoded: vectors.publicKey)! }

  @Test func validKeysVerify() throws {
    for v in Self.vectors.valid {
      let key = try SupporterKey.verify(v.token, publicKey: Self.publicKey)
      #expect(key.token == v.token && key.name == v.payload.name && key.issued == v.payload.issued && key.purchase == v.payload.purchase)
    }
  }

  @Test func invalidKeysAreRefusedForTheirReason() {
    let expected: [String: SupporterKeyError] = ["malformed": .malformed, "signature": .badSignature, "version": .unsupported, "product": .unsupported]
    for v in Self.vectors.invalid {
      #expect(throws: expected[v.reason]!) { try SupporterKey.verify(v.token, publicKey: Self.publicKey) }
    }
  }

  @Test func keysSurviveEmailWrapping() throws {
    let token = Self.vectors.valid[0].token
    let wrapped = "  \"" + token.prefix(40) + "\n " + token.dropFirst(40) + "\"\n"
    #expect(try SupporterKey.verify(wrapped, publicKey: Self.publicKey).token == token)
  }

  @Test func noKeyVerifiesWithoutAPublicKey() {
    #expect(throws: SupporterKeyError.badSignature) { try SupporterKey.verify(Self.vectors.valid[0].token, publicKey: Data()) }
  }
}

@MainActor
struct SupporterTests {
  let vectors = SupporterKeyTests.vectors
  let publicKey = SupporterKeyTests.publicKey
  func defaults() -> UserDefaults { UserDefaults(suiteName: "supporter-" + UUID().uuidString)! }

  @Test func theBrandPointsAtTheService() {
    #expect(AppBrand.supportURL.absoluteString == "https://codebeige.mathieutozer.com/support")
  }

  @Test func theAppIsCalledCodeBeige() {
    #expect(AppBrand.name == "Code Beige")
    #expect(AppBrand.linkName == "Beige Link")
    #expect(AppBrand.urlScheme == "codebeige")
  }

  @Test func aKeyIsKeptAndComesBackOnLaunch() throws {
    let d = defaults()
    let first = Supporter(defaults: d, publicKey: publicKey, unlocksEverything: false)
    let key = try first.enter(vectors.valid[0].token)
    #expect(first.key == key && first.unlocksExtras)
    #expect(Supporter(defaults: d, publicKey: publicKey, unlocksEverything: false).key == key)
  }

  @Test func aStoredKeyEditedByHandDoesNotUnlock() {
    let d = defaults()
    d.set(vectors.invalid.first { $0.reason == "signature" }!.token, forKey: Supporter.defaultsKey)
    let supporter = Supporter(defaults: d, publicKey: publicKey, unlocksEverything: false)
    #expect(supporter.key == nil && !supporter.unlocksExtras)
  }

  @Test func aBadKeyLeavesTheGoodOneInPlace() throws {
    let supporter = Supporter(defaults: defaults(), publicKey: publicKey, unlocksEverything: false)
    let good = try supporter.enter(vectors.valid[0].token)
    #expect(throws: SupporterKeyError.malformed) { try supporter.enter("not-a-key") }
    #expect(supporter.key == good)
  }

  @Test func removingForgetsTheKey() throws {
    let d = defaults()
    let supporter = Supporter(defaults: d, publicKey: publicKey, unlocksEverything: false)
    try supporter.enter(vectors.valid[0].token)
    supporter.remove()
    #expect(supporter.key == nil && d.string(forKey: Supporter.defaultsKey) == nil)
  }

  @Test func debugBuildsUnlockEverything() {
    #expect(Supporter(defaults: defaults(), publicKey: Data(), unlocksEverything: true).unlocksExtras)
  }

  @Test func theAppCarriesAPublicKey() {
    #expect(Data(base64Encoded: AppBrand.supporterPublicKey)?.count == 32)
    // The production key, not the test vectors' TEST-ONLY one.
    #expect(AppBrand.supporterPublicKey != vectors.publicKey)
    // So a key signed with the test key unlocks nothing in a real build.
    let d = defaults()
    d.set(vectors.valid[0].token, forKey: Supporter.defaultsKey)
    #expect(Supporter(defaults: d, unlocksEverything: false).key == nil)
  }
}

struct SupporterLinkTests {
  @Test func supporterLinksCarryTheKey() {
    #expect(SupporterLink.key(from: URL(string: "codebeige://supporter?key=abc.def")!) == "abc.def")
    #expect(SupporterLink.key(from: URL(string: "codebeige://supporter?key=a%2Db.c")!) == "a-b.c")
    #expect(SupporterLink.key(from: URL(string: "other://supporter?key=abc")!) == nil)
    #expect(SupporterLink.key(from: URL(string: "codebeige://project?key=abc")!) == nil)
    #expect(SupporterLink.key(from: URL(string: "codebeige://supporter")!) == nil)
  }
}
