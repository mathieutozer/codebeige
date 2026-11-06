import SwiftUI

/// The Settings window's panes.
public enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
  case supporter
  case updates

  public var id: String { rawValue }

  /// Where the window remembers the pane last shown.
  public static let storageKey = "CodeBeige.settingsPane"

  /// The stored pane, or the first one when nothing (or a pane this version lacks) is stored.
  public static func resolve(_ stored: String?) -> SettingsPane {
    stored.flatMap(SettingsPane.init(rawValue:)) ?? .supporter
  }

  public var title: String {
    switch self {
    case .supporter: "Supporter"
    case .updates: "Updates"
    }
  }

  var symbol: String {
    switch self {
    case .supporter: "heart.fill"
    case .updates: "arrow.triangle.2.circlepath"
    }
  }

  var tint: Color {
    switch self {
    case .supporter: Color(nsColor: .systemPink)
    case .updates: Color(nsColor: .systemBlue)
    }
  }
}
