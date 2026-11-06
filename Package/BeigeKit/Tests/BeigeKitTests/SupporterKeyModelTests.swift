import Foundation
import Testing

@testable import BeigeKit

@MainActor
struct SupporterKeyModelTests {
  let token = SupporterKeyTests.vectors.valid[0].token

  func model() -> (SupporterKeyModel, Supporter) {
    let supporter = Supporter(
      defaults: UserDefaults(suiteName: "key-model-" + UUID().uuidString)!,
      publicKey: SupporterKeyTests.publicKey, unlocksEverything: false)
    return (SupporterKeyModel(supporter: supporter), supporter)
  }

  @Test func submittingAGoodKeyEntersIt() {
    let (model, supporter) = model()
    model.text = token
    #expect(model.submit())
    #expect(supporter.key?.token == token)
    #expect(model.text.isEmpty)
    #expect(model.error == nil)
  }

  @Test func aBadKeyKeepsTheTextAndSaysWhy() {
    let (model, supporter) = model()
    model.text = "not-a-key"
    #expect(!model.submit())
    #expect(model.error == .malformed)
    #expect(model.text == "not-a-key")
    #expect(supporter.key == nil)
  }

  @Test func typingAgainClearsTheError() {
    let (model, _) = model()
    model.text = "not-a-key"
    model.submit()
    model.text = "not-a-key, fixed"
    #expect(model.error == nil)
  }

  @Test func aPastedLinkIsAcceptedAsAKey() {
    let (model, supporter) = model()
    model.text = "  codebeige://supporter?key=\(token)\n"
    #expect(model.submit())
    #expect(supporter.key?.token == token)
  }

  @Test func aLinkEntersTheKey() {
    let (model, supporter) = model()
    model.receive(link: token)
    #expect(supporter.key?.token == token)
  }

  @Test func aLinkFillsTheWindowEvenWhenBad() {
    let (model, supporter) = model()
    model.receive(link: "junk")
    #expect(model.text == "junk")
    #expect(model.error == .malformed)
    #expect(supporter.key == nil)
  }

  @Test func removingGoesBackToEntry() {
    let (model, supporter) = model()
    model.receive(link: token)
    model.remove()
    #expect(supporter.key == nil)
    #expect(model.text.isEmpty)
    #expect(model.error == nil)
  }

  @Test func aLinkBeforeTheWindowCanOpenIsShownLater() {
    let (model, _) = model()
    #expect(!model.takePresentationRequest())
    model.requestPresentation()
    #expect(model.takePresentationRequest())
    #expect(!model.takePresentationRequest())
  }

  @Test func whitespaceIsEmpty() {
    let (model, _) = model()
    model.text = "  \n "
    #expect(model.isEmpty)
  }
}
