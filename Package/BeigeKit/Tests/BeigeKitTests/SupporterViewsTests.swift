import Foundation
import Testing

@testable import BeigeKit

struct SupporterTextTests {
  func key(issued: String) -> SupporterKey {
    SupporterKey(token: "t", name: "Tozer Test", issued: issued, purchase: "cs_test")
  }

  @Test func sinceTextNamesTheMonth() {
    #expect(SupporterText.since(key(issued: "2026-11-06")) == "Supporting since November 2026")
    #expect(SupporterText.since(key(issued: "2027-01-31")) == "Supporting since January 2027")
  }

  @Test func anUnreadableDateStillSaysSomethingKind() {
    #expect(SupporterText.since(key(issued: "garbage")) == "Supporting \(AppBrand.name)")
  }
}
