import Foundation
import Testing

@testable import BeigeKit

@MainActor
struct AppIconChoiceTests {
  let token = SupporterKeyTests.vectors.valid[0].token

  func make(supporter keyed: Bool, defaults: UserDefaults = UserDefaults(suiteName: "icon-" + UUID().uuidString)!) -> (AppIconChoice, Supporter, UserDefaults) {
    let supporter = Supporter(defaults: defaults, publicKey: SupporterKeyTests.publicKey, unlocksEverything: false)
    if keyed { _ = try? supporter.enter(token) }
    return (AppIconChoice(defaults: defaults, supporter: supporter), supporter, defaults)
  }

  @Test func theDefaultIsTheDiamond() {
    let (choice, _, _) = make(supporter: true)
    #expect(choice.chosen == .diamond)
    #expect(choice.effective == .diamond)
  }

  @Test func aSupportersChoiceIsKept() {
    let (choice, supporter, defaults) = make(supporter: true)
    #expect(choice.choose(.original))
    #expect(choice.effective == .original)
    #expect(AppIconChoice(defaults: defaults, supporter: supporter).chosen == .original)
  }

  @Test func withoutAKeyTheDiamondShowsButTheChoiceStays() {
    let (choice, supporter, _) = make(supporter: true)
    choice.choose(.diamondII)
    supporter.remove()
    #expect(choice.effective == .diamond)
    #expect(choice.chosen == .diamondII)
  }

  @Test func choosingWhileLockedIsRefused() {
    let (choice, _, _) = make(supporter: false)
    #expect(!choice.choose(.original))
    #expect(choice.chosen == .diamond)
  }

  @Test func withoutAKeyTheDiamondTileDoesNothing() {
    let (choice, supporter, _) = make(supporter: true)
    choice.choose(.original)
    supporter.remove()
    #expect(choice.tap(.diamond) == .nothing)
    #expect(choice.chosen == .original)
    #expect(choice.tap(.diamondII) == .support)
  }

  @Test func aSupportersTapChooses() {
    let (choice, _, _) = make(supporter: true)
    #expect(choice.tap(.diamondII) == .chose)
    #expect(choice.chosen == .diamondII)
  }

  @Test func iconsHaveNamesAndAssets() {
    #expect(AppIcon.allCases.map(\.title) == ["Diamond", "Diamond II", "Original"])
    #expect(AppIcon.allCases.map(\.assetName) == ["AppIcon-Diamond", "AppIcon-DiamondII", "AppIcon-Original"])
  }
}
