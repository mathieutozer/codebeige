import SwiftUI

/// The Settings window's panes. Only Supporter for now; the sidebar is ready for more.
public enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
  case supporter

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
    }
  }

  var symbol: String {
    switch self {
    case .supporter: "heart.fill"
    }
  }

  var tint: Color {
    switch self {
    case .supporter: Color(nsColor: .systemPink)
    }
  }
}
