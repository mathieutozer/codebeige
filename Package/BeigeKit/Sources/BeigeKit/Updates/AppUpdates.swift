import Foundation
import Observation

/// What the app's updater (Sparkle, in the app target) offers the rest of the app: whether this
/// build updates itself, a manual check, and Sparkle's own automatic-check setting.
@MainActor
public protocol UpdateEngine: AnyObject {
  /// Whether this build checks for updates at all (see UpdatePolicy.isEnabled).
  var isEnabled: Bool { get }
  /// Whether a check can start now: false while one is already running.
  var canCheckForUpdates: Bool { get }
  var automaticallyChecksForUpdates: Bool { get set }
  var lastUpdateCheckDate: Date? { get }
  /// Checks now, showing the result (including "you're up to date").
  func checkForUpdates()
}

/// The updates the menu and Settings › Updates show: the app hands it its updater at launch.
/// Without one (a preview, a test, or before launch) nothing can check.
@MainActor
@Observable
public final class AppUpdates {
  public static let shared = AppUpdates()

  /// The app's updater, set once it's running.
  public var engine: (any UpdateEngine)?

  @ObservationIgnored private let defaults: UserDefaults

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    wantsBetas = defaults.bool(forKey: UpdatePolicy.betasKey)
  }

  /// Whether this build updates itself.
  public var isAvailable: Bool { engine?.isEnabled ?? false }

  /// Whether "Check for Updates…" can run now.
  public var canCheck: Bool { isAvailable && (engine?.canCheckForUpdates ?? false) }

  /// Settings › Updates › "Get beta versions". The updater reads it at each check.
  public var wantsBetas: Bool {
    didSet { defaults.set(wantsBetas, forKey: UpdatePolicy.betasKey) }
  }

  /// Settings › Updates › "Check for updates automatically": Sparkle's own setting.
  public var automaticallyChecks: Bool {
    get { engine?.automaticallyChecksForUpdates ?? false }
    set { engine?.automaticallyChecksForUpdates = newValue }
  }

  public var lastCheck: Date? { engine?.lastUpdateCheckDate }

  public func checkNow() {
    guard canCheck else { return }
    engine?.checkForUpdates()
  }
}
