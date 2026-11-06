import BeigeKit
import Foundation
import Observation
import Sparkle

/// Owns Sparkle's updater for the life of the app, as AppUpdates' engine.
///
/// App plumbing, not app state: whether and where to check is UpdatePolicy's decision (tested in
/// BeigeKit), and this only hands it to Sparkle.
@MainActor
@Observable
final class AppUpdater: UpdateEngine {
  let policy: UpdatePolicy
  private(set) var canCheckForUpdates = false
  private(set) var lastUpdateCheckDate: Date?
  /// Sparkle's own setting (it stores it), mirrored so Settings can observe it.
  var automaticallyChecksForUpdates: Bool {
    didSet {
      if controller.updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates {
        controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
      }
    }
  }

  @ObservationIgnored private let controller: SPUStandardUpdaterController
  @ObservationIgnored private let delegate: UpdaterDelegate
  @ObservationIgnored private var observations: [NSKeyValueObservation] = []

  init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
    #if DEBUG
    let isDebug = true
    #else
    let isDebug = false
    #endif
    let policy = UpdatePolicy(
      isDebugBuild: isDebug,
      gitCommitSHA: bundle.object(forInfoDictionaryKey: "GitCommitSHA") as? String,
      feedOverride: defaults.string(forKey: UpdatePolicy.feedOverrideKey)
    )
    let delegate = UpdaterDelegate(policy: policy, defaults: defaults)
    self.policy = policy
    self.delegate = delegate
    controller = SPUStandardUpdaterController(
      startingUpdater: policy.isEnabled, updaterDelegate: delegate, userDriverDelegate: nil)
    automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
    lastUpdateCheckDate = controller.updater.lastUpdateCheckDate

    let updater = controller.updater
    observations = [
      updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
        let canCheck = change.newValue ?? false
        // Sparkle can say it could check even when this build never started it.
        Task { @MainActor in self?.canCheckForUpdates = canCheck && policy.isEnabled }
      },
      updater.observe(\.lastUpdateCheckDate, options: [.new]) { [weak self] updater, _ in
        let date = updater.lastUpdateCheckDate
        Task { @MainActor in self?.lastUpdateCheckDate = date }
      },
      updater.observe(\.automaticallyChecksForUpdates, options: [.new]) { [weak self] updater, _ in
        let on = updater.automaticallyChecksForUpdates
        Task { @MainActor in
          if self?.automaticallyChecksForUpdates != on { self?.automaticallyChecksForUpdates = on }
        }
      },
    ]
  }

  var isEnabled: Bool { policy.isEnabled }

  func checkForUpdates() {
    guard policy.isEnabled else { return }
    controller.checkForUpdates(nil)
  }
}

/// Gives Sparkle the feed, and the beta channel when the person has asked for betas (read at
/// each check, so the Settings switch takes effect on the next one).
@MainActor
private final class UpdaterDelegate: NSObject, SPUUpdaterDelegate {
  private let policy: UpdatePolicy
  private let defaults: UserDefaults

  init(policy: UpdatePolicy, defaults: UserDefaults) {
    self.policy = policy
    self.defaults = defaults
  }

  func feedURLString(for updater: SPUUpdater) -> String? {
    policy.feedURLString
  }

  func allowedChannels(for updater: SPUUpdater) -> Set<String> {
    UpdatePolicy(
      isDebugBuild: policy.isDebugBuild, gitCommitSHA: policy.gitCommitSHA,
      feedOverride: policy.feedOverride, wantsBetas: defaults.bool(forKey: UpdatePolicy.betasKey)
    ).allowedChannels
  }
}
