import AppKit

/// Reaches a menu item from AppKit code, for when SwiftUI's openWindow isn't available yet
/// (a link can arrive while the app is still launching).
@MainActor
public enum AppMenu {
  /// Performs the item with this title, in any of the menu's submenus. False if there isn't one.
  @discardableResult
  public static func perform(title: String, in menu: NSMenu? = NSApp.mainMenu) -> Bool {
    let items = menu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
    guard let item = items.first(where: { $0.title == title }), let action = item.action else { return false }
    return NSApplication.shared.sendAction(action, to: item.target, from: item)
  }
}
