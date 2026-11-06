import ComposableArchitecture
import BeigeModels
import Foundation

@Reducer
public struct MenuEditorFeature {
  @ObservableState
  public struct State: Equatable {
    public var menus: IdentifiedArrayOf<MenuDefinition>
    public var selectedMenuId: MenuDefinition.ID?
    public var selectedItemId: MenuItem.ID?

    public init(
      menus: IdentifiedArrayOf<MenuDefinition> = [],
      selectedMenuId: MenuDefinition.ID? = nil,
      selectedItemId: MenuItem.ID? = nil
    ) {
      self.menus = menus
      self.selectedMenuId = selectedMenuId
      self.selectedItemId = selectedItemId
    }

    public var selectedMenu: MenuDefinition? {
      guard let id = selectedMenuId else { return nil }
      return menus[id: id]
    }

    public var selectedItem: MenuItem? {
      guard let menuId = selectedMenuId,
        let itemId = selectedItemId,
        let menu = menus[id: menuId]
      else { return nil }
      return menu.items.first(where: { $0.id == itemId })
    }
  }

  public enum Action: BindableAction {
    case addMenuButtonTapped
    case binding(BindingAction<State>)
    case deleteMenuButtonTapped
    case addItemButtonTapped
    case addSeparatorButtonTapped
    case deleteItemButtonTapped
    case menuItemTitleChanged(menuId: MenuDefinition.ID, itemId: MenuItem.ID, title: String)
    case menuItemShortcutChanged(menuId: MenuDefinition.ID, itemId: MenuItem.ID, shortcut: String?)
    case menuItemActionIdChanged(menuId: MenuDefinition.ID, itemId: MenuItem.ID, actionId: String?)
    case menuItemEnabledChanged(menuId: MenuDefinition.ID, itemId: MenuItem.ID, enabled: Bool)
    case menuItemCheckMarkChanged(menuId: MenuDefinition.ID, itemId: MenuItem.ID, hasCheckMark: Bool)
    case menuItemSeparatorChanged(menuId: MenuDefinition.ID, itemId: MenuItem.ID, isSeparator: Bool)
    case moveSelectedItem(by: Int)
    case selectMenu(MenuDefinition.ID?)
    case selectItem(menuId: MenuDefinition.ID, itemId: MenuItem.ID?)
    case menuTitleChanged(menuId: MenuDefinition.ID, title: String)
    case moveMenuItems(menuId: MenuDefinition.ID, fromOffsets: IndexSet, toOffset: Int)
    case moveMenus(fromOffsets: IndexSet, toOffset: Int)
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .addMenuButtonTapped:
        let menuNumber =
          state.menus.filter { $0.menuType == MenuDefinition.MenuType.standard }.count + 1
        let newMenu = MenuDefinition(
          title: "Menu \(menuNumber)",
          menuType: .standard,
          items: []
        )
        state.menus.append(newMenu)
        state.selectedMenuId = newMenu.id
        return .none

      case .binding:
        return .none

      case .deleteMenuButtonTapped:
        guard let id = state.selectedMenuId,
          state.menus[id: id]?.menuType != .apple
        else { return .none }
        state.menus.remove(id: id)
        state.selectedMenuId = state.menus.first?.id
        state.selectedItemId = nil
        return .none

      case .addItemButtonTapped:
        guard let menuId = state.selectedMenuId else { return .none }
        let newItem = MenuItem(title: "New Item")
        state.menus[id: menuId]?.items.append(newItem)
        state.selectedItemId = newItem.id
        return .none

      case .addSeparatorButtonTapped:
        guard let menuId = state.selectedMenuId else { return .none }
        let sep = MenuItem.separator()
        state.menus[id: menuId]?.items.append(sep)
        state.selectedItemId = sep.id
        return .none

      case .deleteItemButtonTapped:
        guard let menuId = state.selectedMenuId,
          let itemId = state.selectedItemId
        else { return .none }
        state.menus[id: menuId]?.items.removeAll { $0.id == itemId }
        state.selectedItemId = nil
        return .none

      case let .menuItemTitleChanged(menuId, itemId, title):
        if let index = state.menus[id: menuId]?.items.firstIndex(where: { $0.id == itemId }) {
          state.menus[id: menuId]?.items[index].title = title
        }
        return .none

      case let .menuItemShortcutChanged(menuId, itemId, shortcut):
        if let index = state.menus[id: menuId]?.items.firstIndex(where: { $0.id == itemId }) {
          state.menus[id: menuId]?.items[index].shortcut = shortcut
        }
        return .none

      case let .menuItemActionIdChanged(menuId, itemId, actionId):
        if let index = state.menus[id: menuId]?.items.firstIndex(where: { $0.id == itemId }) {
          state.menus[id: menuId]?.items[index].actionId = actionId
        }
        return .none

      case let .menuItemEnabledChanged(menuId, itemId, enabled):
        if let index = state.menus[id: menuId]?.items.firstIndex(where: { $0.id == itemId }) {
          state.menus[id: menuId]?.items[index].enabled = enabled
        }
        return .none

      case let .menuItemCheckMarkChanged(menuId, itemId, hasCheckMark):
        if let index = state.menus[id: menuId]?.items.firstIndex(where: { $0.id == itemId }) {
          state.menus[id: menuId]?.items[index].hasCheckMark = hasCheckMark
        }
        return .none

      case let .menuItemSeparatorChanged(menuId, itemId, isSeparator):
        if let index = state.menus[id: menuId]?.items.firstIndex(where: { $0.id == itemId }) {
          state.menus[id: menuId]?.items[index].isSeparator = isSeparator
          if isSeparator {
            state.menus[id: menuId]?.items[index].shortcut = nil
            state.menus[id: menuId]?.items[index].actionId = nil
          } else if state.menus[id: menuId]?.items[index].title.isEmpty == true
            || state.menus[id: menuId]?.items[index].title == "-"
          {
            state.menus[id: menuId]?.items[index].title = "New Item"
          }
        }
        return .none

      case let .moveSelectedItem(offset):
        guard let menuId = state.selectedMenuId,
          let itemId = state.selectedItemId,
          let items = state.menus[id: menuId]?.items,
          let index = items.firstIndex(where: { $0.id == itemId })
        else { return .none }
        let target = index + offset
        guard items.indices.contains(target) else { return .none }
        state.menus[id: menuId]?.items.swapAt(index, target)
        return .none

      case let .selectMenu(menuId):
        state.selectedMenuId = menuId
        state.selectedItemId = nil
        return .none

      case let .selectItem(menuId, itemId):
        state.selectedMenuId = menuId
        state.selectedItemId = itemId
        return .none

      case let .menuTitleChanged(menuId, title):
        state.menus[id: menuId]?.title = title
        return .none

      case let .moveMenuItems(menuId, fromOffsets, toOffset):
        state.menus[id: menuId]?.items.move(fromOffsets: fromOffsets, toOffset: toOffset)
        return .none

      case let .moveMenus(fromOffsets, toOffset):
        state.menus.move(fromOffsets: fromOffsets, toOffset: toOffset)
        return .none
      }
    }
  }
}
