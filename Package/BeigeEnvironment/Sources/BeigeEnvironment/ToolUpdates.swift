import Foundation
import BeigeBrand

/// A tool this Mac has that's older than the one this Code Beige expects.
public struct ToolUpdate: Equatable, Identifiable, Sendable {
  public enum Kind: String, Sendable, CaseIterable {
    case toolchain, emulator, sdk
  }

  public let kind: Kind
  public let installed: String
  public let expected: String

  public var id: String { kind.rawValue }

  public var name: String {
    switch kind {
    case .toolchain: "Retro68 toolchain"
    case .emulator: "BasiliskII emulator"
    case .sdk: "Classic SDK"
    }
  }

  /// One line for the Issue Navigator.
  public var message: String {
    switch kind {
    case .toolchain: "Retro68 is older than this \(AppBrand.name) expects (\(installed), needs \(expected))"
    case .emulator: "BasiliskII is older than this \(AppBrand.name) expects (\(installed), needs \(expected))"
    case .sdk: "The Classic SDK is older than this \(AppBrand.name)’s (\(installed), \(AppBrand.name) has \(expected))"
    }
  }

  /// What updating it involves, for Workspace Setup.
  public var detail: String {
    switch kind {
    case .toolchain: "\(installed) installed, \(expected) expected · rebuilds in about an hour"
    case .emulator: "\(installed) installed, \(expected) expected · rebuilds in about 10 minutes"
    case .sdk: "Managed copy \(installed), \(AppBrand.name) has \(expected) · updates in seconds"
    }
  }
}

/// Compares what Workspace Setup installed with what this Code Beige was made
/// with: the bundled setup profile pins Retro68 and BasiliskII by commit and
/// the managed SDK by checksum, and each installation records what it built.
/// Only reads small files, so it's cheap to run at launch.
public enum ToolUpdates {
  /// The setup profile bundled with this Code Beige.
  public static var bundledProfileURL: URL? {
    Bundle.main.url(forResource: "AgentSetup", withExtension: nil)?.appendingPathComponent("profile.json")
  }

  private struct Profile: Decodable {
    var retro68: String
    var macemu: String
    var sdkArchiveSHA256: String
    var sdkSourceBaseline: Baseline?
    struct Baseline: Decodable { var revision: String }
  }

  private struct BuildRecord: Decodable { var revision: String }

  /// Out-of-date tools, oldest first. Empty when nothing is set up yet (setup
  /// itself handles that), when the profile can't be read, or when all match.
  public static func check(
    profileURL: URL? = bundledProfileURL,
    root: URL = SetupLocations.root,
    manifest: EnvironmentManifest? = SetupLocations.manifest
  ) -> [ToolUpdate] {
    guard let manifest, let profileURL, let data = try? Data(contentsOf: profileURL),
      let profile = try? JSONDecoder().decode(Profile.self, from: data)
    else { return [] }
    var updates: [ToolUpdate] = []
    func record(_ name: String) -> String? {
      guard let data = try? Data(contentsOf: root.appendingPathComponent(name)) else { return nil }
      return (try? JSONDecoder().decode(BuildRecord.self, from: data))?.revision
    }
    if let built = record("retro68-build.json"), built != profile.retro68 {
      updates.append(ToolUpdate(kind: .toolchain, installed: short(built), expected: short(profile.retro68)))
    }
    if let built = record("macemu-build.json"), built != profile.macemu {
      updates.append(ToolUpdate(kind: .emulator, installed: short(built), expected: short(profile.macemu)))
    }
    // Setup names a managed SDK folder after its archive's checksum. A
    // developer checkout is never checked: it's whatever its developer made it.
    if manifest.isManagedSDK {
      let installed = URL(fileURLWithPath: manifest.sdkRoot).lastPathComponent
      let expected = String(profile.sdkArchiveSHA256.prefix(16))
      if installed != expected {
        let revision = profile.sdkSourceBaseline.map { "classic-sdk " + short($0.revision) } ?? expected
        updates.append(ToolUpdate(kind: .sdk, installed: installed.prefix(7).description, expected: revision))
      }
    }
    return updates
  }

  /// Arguments for setup.py that bring these tools up to date, keeping the
  /// installation's SDK choice. Only the SDK: `--update-sdk`, in seconds.
  /// Anything else: setup again, which reuses whatever already matches.
  public static func setupArguments(for updates: [ToolUpdate], manifest: EnvironmentManifest?) -> [String] {
    if updates.allSatisfy({ $0.kind == .sdk }) { return ["--update-sdk"] }
    if let manifest, !manifest.isManagedSDK { return ["--sdk", manifest.sdkRoot] }
    return []
  }

  /// The Beige Link version the SDK would build: `kVersion` in its LinkHost.cpp.
  public static func linkVersion(sdkRoot: String? = SetupLocations.manifest?.sdkRoot) -> Int? {
    guard let sdkRoot,
      let source = try? String(contentsOfFile: sdkRoot + "/Link/LinkHost.cpp", encoding: .utf8),
      let match = source.firstMatch(of: /kVersion = "(\d+)"/)
    else { return nil }
    return Int(match.1)
  }

  private static func short(_ revision: String) -> String { String(revision.prefix(7)) }
}
