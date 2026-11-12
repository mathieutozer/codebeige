import BeigeBrand
import Foundation
import CryptoKit

/// Installer evidence, distinct from the doctor's file inventory.
public struct SetupReport: Codable, Equatable, Sendable {
  public struct Step: Codable, Equatable, Sendable {
    public var status: String
    public var error: String?
  }
  public struct LaunchProof: Codable, Equatable, Sendable {
    public var nonce: String
    public var firstHeartbeat: Int
    public var lastHeartbeat: Int
    public var screenshot: String
    public var isValid: Bool { nonce.count == 32 && firstHeartbeat > 0 && lastHeartbeat > firstHeartbeat }
  }
  public var schemaVersion: Int
  public var profile: String
  public var status: String
  public var steps: [String: Step]
  public var error: String?
  public var environment: String?
  public var environmentSHA256: String?
  public var launchProof: LaunchProof?
  public var sdkRoot: String?
  /// Setup had no ROM or System disk, so it set up everything but the emulator.
  public var emulatorSkipped: Bool?

  public func passed(_ step: String) -> Bool { steps[step]?.status == "passed" }
  public var needsSystemFiles: Bool {
    passed("sample-build") && steps["emulator-inputs"]?.status == "failed"
  }
  /// What stopped setup. A passed setup can still report a step it passes without (Beige Link).
  public var failure: String? {
    guard status != "passed" else { return nil }
    return error ?? steps.keys.sorted().compactMap { steps[$0]?.error }.first
  }

  /// Old reports, missing artifacts and changed configurations cannot unlock Ready.
  public func verifies(_ manifestData: Data, at url: URL, fileExists: (String) -> Bool) -> Bool {
    guard schemaVersion == 1, status == "passed", environment == url.path,
      environmentSHA256 == Self.sha256(manifestData),
      ["sdk", "retro68", "macemu", "sample-build", "native-preview"].allSatisfy(passed)
    else { return false }
    if emulatorSkipped == true { return steps["sample-launch"] == nil }
    guard passed("sample-launch"), let proof = launchProof, proof.isValid, fileExists(proof.screenshot) else { return false }
    return true
  }

  public static func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

public enum SetupLocations {
  public static var manifestURL: URL {
    if let path = UserDefaults.standard.string(forKey: "CodeBeige.environmentManifest"), path.hasPrefix("/") {
      return URL(fileURLWithPath: path)
    }
    return AppFolders.workspace.appendingPathComponent("environment.json")
  }
  public static var root: URL { manifestURL.deletingLastPathComponent() }
  public static var bundleURL: URL? {
    UserDefaults.standard.string(forKey: "CodeBeige.setupBundle").map { URL(fileURLWithPath: $0) }
  }
  public static var manifest: EnvironmentManifest? { try? EnvironmentManifest.load(from: manifestURL) }
  /// Literal POSIX argument quoting for the prompt pasted into an external agent.
  public static func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}
