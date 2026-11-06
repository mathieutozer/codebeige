import Foundation

/// A Classic SDK version: what an SDK's VERSION file says, or what a project's
/// document pins with "sdk". The rules match the SDK's own
/// (cmake/ClassicVersion.cmake) and setup's (sdk_versions.py); all three are
/// tested against ClassicSDK/Tests/Version/cases.json.
public struct SDKVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
  public let major: Int
  public let minor: Int
  public let patch: Int

  /// An SDK from before VERSION existed.
  public static let unversioned = SDKVersion(major: 0, minor: 1, patch: 0)

  public init(major: Int, minor: Int, patch: Int) {
    self.major = major
    self.minor = minor
    self.patch = patch
  }

  /// "x.y.z", or "x.y" as x.y.0; nil for anything else.
  public init?(_ text: String) {
    guard let match = text.wholeMatch(of: /([0-9]+)\.([0-9]+)(?:\.([0-9]+))?/),
      let major = Int(match.1), let minor = Int(match.2)
    else { return nil }
    let patch = match.3.map { Int($0) } ?? 0
    guard let patch else { return nil }
    self.init(major: major, minor: minor, patch: patch)
  }

  /// Whether an SDK of version `sdk` satisfies this pin (Cargo's caret rule):
  /// below 1.0 the same minor and at least this patch; from 1.0 the same major
  /// and at least this minor and patch.
  public func isSatisfied(by sdk: SDKVersion) -> Bool {
    guard sdk.major == major else { return false }
    if major == 0 { return sdk.minor == minor && sdk.patch >= patch }
    return (sdk.minor, sdk.patch) >= (minor, patch)
  }

  /// The versions a pin accepts, for people: "0.2" below 1.0, "1" from it.
  public var line: String { major == 0 ? "0.\(minor)" : "\(major)" }

  public var description: String { "\(major).\(minor).\(patch)" }

  public static func < (lhs: SDKVersion, rhs: SDKVersion) -> Bool {
    (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
  }
}
