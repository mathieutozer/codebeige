import Foundation
import Testing

@testable import BeigeKit

struct AboutInfoTests {
  @Test func versionLineHasTheVersionAndBuild() {
    #expect(AboutInfo.version(info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "412"]) == "Version 1.0 (412)")
  }

  @Test func aVersionWithoutABuildStandsAlone() {
    #expect(AboutInfo.version(info: ["CFBundleShortVersionString": "1.0"]) == "Version 1.0")
  }

  @Test func noVersionIsADevelopmentBuild() {
    #expect(AboutInfo.version(info: [:]) == "Development build")
    #expect(AboutInfo.version(info: ["CFBundleShortVersionString": "", "CFBundleVersion": "1"]) == "Development build")
  }

  @Test func acknowledgementsAreTheRepositorysList() {
    #expect(AppBrand.acknowledgementsURL.absoluteString.hasSuffix("/THIRD-PARTY.md"))
  }
}
