import Foundation

public struct MenuDefinition: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var title: String
  public var menuType: MenuType
  public var items: [MenuItem]

  public enum MenuType: String, Codable, Equatable, Sendable {
    case apple
    case standard
  }

  public init(
    id: String = UUID().uuidString,
    title: String = "Menu",
    menuType: MenuType = .standard,
    items: [MenuItem] = []
  ) {
    self.id = id
    self.title = title
    self.menuType = menuType
    self.items = items
  }

  public static func appleMenu(aboutTitle: String = "About This App...") -> MenuDefinition {
    MenuDefinition(
      id: "appleMenu",
      title: "Apple",
      menuType: .apple,
      items: [
        MenuItem(title: aboutTitle, actionId: "showAbout")
      ]
    )
  }
}

public struct MenuItem: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var title: String
  public var shortcut: String?
  public var actionId: String?
  public var isSeparator: Bool
  public var enabled: Bool
  public var hasCheckMark: Bool

  public init(
    id: String = UUID().uuidString,
    title: String = "New Item",
    shortcut: String? = nil,
    actionId: String? = nil,
    isSeparator: Bool = false,
    enabled: Bool = true,
    hasCheckMark: Bool = false
  ) {
    self.id = id
    self.title = title
    self.shortcut = shortcut
    self.actionId = actionId
    self.isSeparator = isSeparator
    self.enabled = enabled
    self.hasCheckMark = hasCheckMark
  }

  public static func separator() -> MenuItem {
    MenuItem(title: "-", isSeparator: true)
  }
}
