import SwiftUI

/// A Settings sidebar row: its title beside a small rounded tile in the pane's colour, as in
/// System Settings.
public struct SettingsSidebarLabel: View {
  private let title: String
  private let symbol: String
  private let tint: Color

  private static let tileSize: CGFloat = 18
  /// The glyph's box inside the tile, leaving a margin as System Settings' icons do.
  private static let glyphSize: CGFloat = 11

  public init(title: String, symbol: String, tint: Color) {
    self.title = title
    self.symbol = symbol
    self.tint = tint
  }

  public var body: some View {
    Label {
      Text(title)
    } icon: {
      RoundedRectangle(cornerRadius: 5)
        .fill(tint.gradient)
        .frame(width: Self.tileSize, height: Self.tileSize)
        .overlay {
          // Sized to the tile, not by font: the sidebar scales its icons with the system's
          // sidebar icon size, and a font-sized glyph then crowds the tile's edges.
          Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .frame(width: Self.glyphSize, height: Self.glyphSize)
        }
    }
  }
}
