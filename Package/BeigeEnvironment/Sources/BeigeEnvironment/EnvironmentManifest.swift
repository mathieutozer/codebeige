import Foundation

/// Machine-specific locations shared by Code Beige and its setup helper.
/// A manifest records configuration; it is never evidence of a successful build.
public struct EnvironmentManifest: Codable, Equatable, Sendable {
  public var schemaVersion: Int
  public var sdkRoot: String
  /// Omitted values are treated as local checkouts, never as installer-owned directories.
  public var sdkMode: SDKMode?
  public var cmakeExecutable: String
  public var swiftExecutable: String
  public var hostCompilerExecutable: String
  public var toolchainFile: String
  public var compilerExecutable: String
  public var rezExecutable: String
  public var multiversalIncludes: String
  public var fontFile: String
  public var emulator: Emulator?

  public enum SDKMode: String, Codable, Sendable {
    case localCheckout
    case managed
  }

  /// Only an explicitly managed SDK can be considered for automatic replacement.
  public var isManagedSDK: Bool { sdkMode == .managed }

  /// A dedicated Code Beige emulator configuration, independent of global preferences.
  public struct Emulator: Codable, Equatable, Sendable {
    public var executable: String
    public var launchScript: String
    public var pythonExecutable: String
    public var preferencesFile: String
    public var romFile: String
    public var systemDisk: String
    public var sharedDirectory: String
  }

  /// Default location; a user or installer must explicitly create this file.
  public static var defaultURL: URL {
    SetupLocations.manifestURL
  }

  /// Decodes a supported manifest and rejects ambiguous relative paths.
  public static func load(from url: URL) throws -> Self {
    try decode(Data(contentsOf: url))
  }

  /// Decodes a manifest without consulting the machine or executing tools.
  public static func decode(_ data: Data) throws -> Self {
    let manifest = try JSONDecoder().decode(Self.self, from: data)
    guard manifest.schemaVersion == 1 else {
      throw ManifestError.unsupportedVersion(manifest.schemaVersion)
    }
    var paths = [
      manifest.sdkRoot, manifest.cmakeExecutable, manifest.swiftExecutable,
      manifest.hostCompilerExecutable, manifest.toolchainFile,
      manifest.compilerExecutable, manifest.rezExecutable, manifest.multiversalIncludes,
      manifest.fontFile,
    ]
    if let emulator = manifest.emulator {
      paths += [
        emulator.executable, emulator.launchScript, emulator.pythonExecutable,
        emulator.preferencesFile, emulator.romFile, emulator.systemDisk,
        emulator.sharedDirectory,
      ]
    }
    for path in paths where !path.hasPrefix("/") || path.contains("\0") {
      throw ManifestError.invalidPath(path)
    }
    return manifest
  }
}

/// Invalid configuration must surface to the user instead of falling back to guessed paths.
public enum ManifestError: Error, LocalizedError {
  case unsupportedVersion(Int)
  case invalidPath(String)

  public var errorDescription: String? {
    switch self {
    case .unsupportedVersion(let version):
      return "Unsupported environment schema \(version); this helper supports schema 1."
    case .invalidPath(let path):
      return "Environment paths must be absolute: \(path)"
    }
  }
}
