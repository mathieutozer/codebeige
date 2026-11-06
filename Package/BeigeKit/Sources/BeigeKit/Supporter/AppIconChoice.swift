import AppKit
import Foundation
import Observation

/// The app icons a supporter can choose from, drawn in Code Beige itself
/// (scripts/render-app-icons.py puts them in the app's asset catalog).
public enum AppIcon: String, CaseIterable, Identifiable, Sendable {
  case diamond, diamondII, original

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .diamond: "Diamond"
    case .diamondII: "Diamond II"
    case .original: "Original"
    }
  }

  public var assetName: String {
    switch self {
    case .diamond: "AppIcon-Diamond"
    case .diamondII: "AppIcon-DiamondII"
    case .original: "AppIcon-Original"
    }
  }

  /// The icon's 1024 px image, from the app's asset catalog.
  public var image: NSImage? { NSImage(named: assetName) }
}

/// Which icon the Dock shows while the app runs. A supporter's choice is kept even when their key
/// is removed, so entering it again brings the choice back; meanwhile everyone sees the Diamond.
/// The app's bundle is never changed (that would break its signature).
@MainActor
@Observable
public final class AppIconChoice {
  public static let shared = AppIconChoice(defaults: .standard, supporter: .shared)
  static let defaultsKey = "CodeBeige.appIcon"

  private let defaults: UserDefaults
  private let supporter: Supporter
  public private(set) var chosen: AppIcon

  public init(defaults: UserDefaults, supporter: Supporter) {
    self.defaults = defaults
    self.supporter = supporter
    chosen = defaults.string(forKey: Self.defaultsKey).flatMap(AppIcon.init(rawValue:)) ?? .diamond
  }

  /// The icon to show: the choice for a supporter, the Diamond for everyone else.
  public var effective: AppIcon { supporter.unlocksExtras ? chosen : .diamond }

  public var isLocked: Bool { !supporter.unlocksExtras }

  /// Keeps a supporter's choice; refused without the extras.
  @discardableResult
  public func choose(_ icon: AppIcon) -> Bool {
    guard supporter.unlocksExtras else { return false }
    chosen = icon
    defaults.set(icon.rawValue, forKey: Self.defaultsKey)
    return true
  }

  /// What tapping an icon's tile does.
  public enum TileAction: Equatable, Sendable { case chose, support, nothing }

  /// A supporter chooses the icon. Without a key, the Diamond (everyone's) does nothing, and
  /// the others lead to Support. The stored choice is left alone either way.
  public func tap(_ icon: AppIcon) -> TileAction {
    if choose(icon) { return .chose }
    return icon == .diamond ? .nothing : .support
  }

  /// Shows the effective icon in the Dock (none set means the bundle's own, the Diamond).
  public func apply() {
    let icon = effective
    NSApplication.shared.applicationIconImage = icon == .diamond ? nil : icon.image
  }

  /// Applies the icon now and again whenever the choice or the key changes.
  public func keepApplied() {
    withObservationTracking {
      apply()
    } onChange: {
      Task { @MainActor in self.keepApplied() }
    }
  }
}
