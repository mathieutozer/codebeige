import Testing

@testable import BeigeKit

struct SettingsPaneTests {
  @Test func anUnknownStoredPaneFallsBack() {
    #expect(SettingsPane.resolve(nil) == .supporter)
    #expect(SettingsPane.resolve("a pane from a later version") == .supporter)
  }

  @Test func aStoredPaneComesBack() {
    #expect(SettingsPane.resolve("supporter") == .supporter)
  }

  @Test func paneTitlesAndStorage() {
    #expect(SettingsPane.supporter.title == "Supporter")
    #expect(SettingsPane.storageKey == "CodeBeige.settingsPane")
  }
}
