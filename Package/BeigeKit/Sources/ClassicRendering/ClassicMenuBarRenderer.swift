import AppKit
import BeigeModels

/// Static renderer for the Classic Mac menu bar.
///
/// Extracted from ``ClassicMenuBarView`` so the menu bar can be composited
/// into the device simulator preview without an interactive NSView.
public enum ClassicMenuBarRenderer {

  // MARK: - Constants

  /// Height of the Classic Mac menu bar in pixels.
  public static let menuBarHeight: CGFloat = 20

  private static let titlePadding: CGFloat = 12
  private static let appleLogoWidth: CGFloat = 18

  private static var menuFont: NSFont {
    ClassicFontProvider.systemFont(ofSize: 12)
  }

  private static var menuFontAttributes: [NSAttributedString.Key: Any] {
    [.font: menuFont, .foregroundColor: NSColor.black]
  }

  // MARK: - Drawing

  /// Draws a Classic Mac menu bar into the given rect.
  ///
  /// The rect should be positioned at the top of the classic screen and
  /// have a height of ``menuBarHeight`` (20px). Drawing assumes a flipped
  /// (top-down) coordinate system.
  ///
  /// - Parameters:
  ///   - menus: Menu definitions to render as titles.
  ///   - rect: The rect to draw the menu bar into.
  public static func drawMenuBar(menus: [MenuDefinition], in rect: NSRect) {
    // White background
    NSColor.white.setFill()
    NSBezierPath.fill(rect)

    // Bottom border line
    NSColor.black.setStroke()
    let bottomLine = NSBezierPath()
    bottomLine.move(to: NSPoint(x: rect.minX, y: rect.maxY))
    bottomLine.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
    bottomLine.stroke()

    // Menu titles
    drawMenuTitles(menus: menus, in: rect)
  }

  private static func drawMenuTitles(menus: [MenuDefinition], in barRect: NSRect) {
    let font = menuFont
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: NSColor.black,
    ]
    var x: CGFloat = barRect.minX + 8

    for menu in menus {
      if menu.menuType == .apple {
        let appleStr = NSAttributedString(
          string: "\u{F8FF}",
          attributes: attrs
        )
        let strSize = appleStr.size()
        appleStr.draw(
          at: NSPoint(
            x: x + 6,
            y: barRect.minY + (menuBarHeight - strSize.height) / 2
          )
        )
        x += appleLogoWidth + titlePadding
      } else {
        let title = NSAttributedString(string: menu.title, attributes: attrs)
        let titleSize = title.size()
        title.draw(
          at: NSPoint(
            x: x + titlePadding / 2,
            y: barRect.minY + (menuBarHeight - titleSize.height) / 2
          )
        )
        x += titleSize.width + titlePadding
      }
    }
  }
}
