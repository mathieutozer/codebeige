import ClassicRendering
import ComposableArchitecture
import BeigeModels
import DesignSystem
import SwiftUI

/// The menu bar canvas: a live Classic menu bar with the selected menu pulled
/// down. Click titles and items to select them; properties live in the
/// inspector, and menus/items also appear in the document outline.
public struct MenuEditorView: View {
  @Bindable var store: StoreOf<MenuEditorFeature>
  @Environment(\.design) var ds

  public init(store: StoreOf<MenuEditorFeature>) {
    self.store = store
  }

  private var menus: [MenuDefinition] { Array(store.menus) }

  public var body: some View {
    ClassicMenuBarCanvas(
      menus: menus,
      openMenuIndex: store.selectedMenuId.flatMap { id in menus.firstIndex { $0.id == id } },
      selectedItemId: store.selectedItemId,
      onSelectMenu: { index in store.send(.selectMenu(menus[index].id)) },
      onSelectItem: { index, itemId in store.send(.selectItem(menuId: menus[index].id, itemId: itemId)) },
      onAddMenu: { store.send(.addMenuButtonTapped) },
      onAddItem: { index in
        store.send(.selectMenu(menus[index].id))
        store.send(.addItemButtonTapped)
      }
    )
    .overlay(alignment: .bottomLeading) {
      Text("Click a title or item to select it · ⌫ deletes")
        .font(ds.typography.caption)
        .foregroundStyle(.black.opacity(0.5))
        .padding(12)
    }
  }
}

// MARK: - SwiftUI wrapper for ClassicMenuBarView

struct ClassicMenuBarCanvas: NSViewRepresentable {
  let menus: [MenuDefinition]
  let openMenuIndex: Int?
  let selectedItemId: String?
  let onSelectMenu: (Int) -> Void
  let onSelectItem: (Int, String) -> Void
  let onAddMenu: () -> Void
  let onAddItem: (Int) -> Void

  func makeNSView(context: Context) -> ClassicMenuBarView {
    let view = ClassicMenuBarView()
    view.isEditable = true
    return view
  }

  func updateNSView(_ nsView: ClassicMenuBarView, context: Context) {
    nsView.menus = menus
    nsView.openMenuIndex = openMenuIndex
    nsView.selectedItemId = selectedItemId
    nsView.isMenuTitleSelected = selectedItemId == nil
    nsView.onSelectMenu = onSelectMenu
    nsView.onSelectItem = onSelectItem
    nsView.onAddMenu = onAddMenu
    nsView.onAddItem = onAddItem
  }
}
