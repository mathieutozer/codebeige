import Foundation
import Testing

@testable import BeigeKit

@MainActor
final class FakeUpdateEngine: UpdateEngine {
  var isEnabled = true
  var canCheckForUpdates = true
  var automaticallyChecksForUpdates = true
  var lastUpdateCheckDate: Date?
  var checks = 0
  func checkForUpdates() { checks += 1 }
}

@MainActor
struct AppUpdatesTests {
  func defaults() -> UserDefaults { UserDefaults(suiteName: "updates-" + UUID().uuidString)! }

  @Test func withoutAnEngineNothingCanCheck() {
    let updates = AppUpdates(defaults: defaults())
    #expect(!updates.isAvailable)
    #expect(!updates.canCheck)
    updates.checkNow()  // does nothing, and doesn't crash
  }

  @Test func checkNowGoesToTheEngineOnlyWhenItCanCheck() {
    let engine = FakeUpdateEngine()
    let updates = AppUpdates(defaults: defaults())
    updates.engine = engine
    #expect(updates.isAvailable && updates.canCheck)
    updates.checkNow()
    #expect(engine.checks == 1)
    engine.canCheckForUpdates = false
    updates.checkNow()
    #expect(engine.checks == 1)
  }

  @Test func aBuildThatDoesntUpdateIsntAvailable() {
    let engine = FakeUpdateEngine()
    engine.isEnabled = false
    let updates = AppUpdates(defaults: defaults())
    updates.engine = engine
    #expect(!updates.isAvailable)
    #expect(!updates.canCheck)
  }

  @Test func theBetaChoiceIsRemembered() {
    let store = defaults()
    let updates = AppUpdates(defaults: store)
    #expect(!updates.wantsBetas)
    updates.wantsBetas = true
    #expect(store.bool(forKey: UpdatePolicy.betasKey))
    #expect(AppUpdates(defaults: store).wantsBetas)
  }

  @Test func automaticChecksAreTheEnginesSetting() {
    let engine = FakeUpdateEngine()
    let updates = AppUpdates(defaults: defaults())
    updates.engine = engine
    updates.automaticallyChecks = false
    #expect(!engine.automaticallyChecksForUpdates)
    #expect(!updates.automaticallyChecks)
  }
}
