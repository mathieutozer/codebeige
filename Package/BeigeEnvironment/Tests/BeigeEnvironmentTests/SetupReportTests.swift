import Foundation
import Testing
@testable import BeigeEnvironment

struct SetupReportTests {
  private let data = Data("configuration".utf8)
  private let url = URL(fileURLWithPath: "/tmp/codebeige/environment.json")

  private var report: SetupReport {
    SetupReport(schemaVersion: 1, profile: "test", status: "passed",
      steps: Dictionary(uniqueKeysWithValues: ["sdk", "retro68", "macemu", "sample-build", "native-preview", "sample-launch"].map { ($0, .init(status: "passed")) }),
      environment: url.path, environmentSHA256: SetupReport.sha256(data),
      launchProof: .init(nonce: String(repeating: "a", count: 32), firstHeartbeat: 1, lastHeartbeat: 2, screenshot: "/tmp/sample.png"))
  }

  @Test func verifiesCompleteEvidence() {
    #expect(report.verifies(data, at: url, fileExists: { _ in true }))
  }

  @Test func neverAcceptsOldReportOrMissingPreview() {
    var old = report
    old.environmentSHA256 = nil
    #expect(!old.verifies(data, at: url, fileExists: { _ in true }))
    old = report
    old.steps.removeValue(forKey: "native-preview")
    #expect(!old.verifies(data, at: url, fileExists: { _ in true }))
  }

  @Test func rejectsChangedConfigurationOrMissingScreenshot() {
    #expect(!report.verifies(Data("changed".utf8), at: url, fileExists: { _ in true }))
    #expect(!report.verifies(data, at: url, fileExists: { _ in false }))
    #expect(!report.verifies(data, at: URL(fileURLWithPath: "/other/environment.json"), fileExists: { _ in true }))
  }

  @Test func heartbeatMustAdvance() {
    var frozen = report
    frozen.launchProof?.lastHeartbeat = 1
    #expect(!frozen.verifies(data, at: url, fileExists: { _ in true }))
  }

  @Test func missingDiskIsRecoverableWithoutClaimingReady() {
    var pending = report
    pending.status = "incomplete"
    pending.steps["emulator-inputs"] = .init(status: "failed", error: "Supply a disk")
    #expect(pending.needsSystemFiles)
    #expect(!pending.verifies(data, at: url, fileExists: { _ in true }))
  }

  @Test func readyWithoutTheEmulatorOnlyWhenSetupLeftItOut() {
    var skipped = report
    skipped.steps.removeValue(forKey: "sample-launch")
    skipped.launchProof = nil
    skipped.emulatorSkipped = true
    #expect(skipped.verifies(data, at: url, fileExists: { _ in true }))
    skipped.emulatorSkipped = nil
    #expect(!skipped.verifies(data, at: url, fileExists: { _ in true }))
    skipped.emulatorSkipped = true
    skipped.steps["native-preview"] = .init(status: "failed")
    #expect(!skipped.verifies(data, at: url, fileExists: { _ in true }))
  }

  @Test func beigeLinkMissingStillPassesWithoutAWarning() {
    // Setup passes without Beige Link (Run types at the Finder instead), so its failure isn't
    // the one step that needs attention.
    var withoutLink = report
    withoutLink.steps["beige-link"] = .init(status: "failed", error: "Beige Link didn't answer in the emulator.")
    #expect(withoutLink.verifies(data, at: url, fileExists: { _ in true }))
    #expect(withoutLink.failure == nil)
    withoutLink.status = "incomplete"
    withoutLink.steps["sample-launch"] = .init(status: "failed", error: "Sample did not produce an advancing heartbeat")
    withoutLink.error = "Sample did not produce an advancing heartbeat"
    #expect(withoutLink.failure == "Sample did not produce an advancing heartbeat")
  }

  @Test func promptPathsRemainLiteralShellArguments() {
    #expect(SetupLocations.shellQuote("/a path/it's $(private)") == "'/a path/it'\\''s $(private)'")
  }
}
