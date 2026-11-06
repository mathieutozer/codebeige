import Foundation

/// Decides whether this build checks for updates, where, and on which channels.
///
/// Pure value logic with no Sparkle in it, so it's unit-tested; the app's `AppUpdater` gives it
/// the facts about the running build and hands its answers to Sparkle.
public struct UpdatePolicy: Sendable, Equatable {
  /// Defaults key that overrides the feed (and turns the updater on) in any build: for trying
  /// updates against a local service, or a private feed. Updates still need a valid signature.
  public static let feedOverrideKey = "CodeBeige.updateFeedURL"
  /// Defaults key for "Get beta versions" in Settings.
  public static let betasKey = "CodeBeige.betaUpdates"
  /// The Sparkle channel betas are published on. Items without a channel are stable releases,
  /// which every copy is offered.
  public static let betaChannel = "beta"

  /// The service's appcast: every stable release, and the newest beta on the beta channel.
  public static var defaultFeed: String { AppBrand.serviceURL.appending(path: "appcast.xml").absoluteString }

  /// `true` for a Debug build.
  public let isDebugBuild: Bool
  /// The Info.plist `GitCommitSHA`: `893caac2f`, or `893caac2f-dirty` for uncommitted changes.
  public let gitCommitSHA: String?
  /// The feed override, if it's a usable http(s) URL.
  public let feedOverride: String?
  /// Whether the person asked for beta versions.
  public let wantsBetas: Bool

  public init(isDebugBuild: Bool, gitCommitSHA: String?, feedOverride: String?, wantsBetas: Bool = false) {
    self.isDebugBuild = isDebugBuild
    self.gitCommitSHA = gitCommitSHA
    self.feedOverride = Self.normalized(feedOverride)
    self.wantsBetas = wantsBetas
  }

  /// Whether this build checks for updates. A feed override always turns it on; otherwise only a
  /// clean, identified Release build does, so a developer's own build is never replaced by a
  /// published one.
  public var isEnabled: Bool {
    if feedOverride != nil { return true }
    if isDebugBuild { return false }
    guard let sha = gitCommitSHA, !sha.isEmpty, sha != "unknown", !sha.hasSuffix("-dirty") else { return false }
    return true
  }

  /// The appcast this build reads.
  public var feedURLString: String { feedOverride ?? Self.defaultFeed }

  /// The channels besides stable that this copy may be offered.
  public var allowedChannels: Set<String> { wantsBetas ? [Self.betaChannel] : [] }

  private static func normalized(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
      let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty
    else { return nil }
    return trimmed
  }
}
