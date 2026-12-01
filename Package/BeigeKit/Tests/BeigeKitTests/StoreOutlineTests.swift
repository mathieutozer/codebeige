import BeigeModels
import Testing

@testable import BeigeKit

/// The Store in the document outline: the app's state and actions, and
/// the built-ins, as Interface Builder showed File's Owner.
@Suite struct StoreOutlineTests {
  private func storeNode(_ nodes: [OutlineTreeNode]) -> OutlineTreeNode? {
    nodes.first { if case .store = $0.item { true } else { false } }
  }

  @Test func theStoreListsStateActionsAndBuiltins() throws {
    let nodes = buildOutlineTree(
      from: [], bindings: [BindingDefinition(id: "status", cppStateField: "statusText")],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")], stateTypeName: "GalleryState")
    let store = try #require(storeNode(nodes))
    #expect(store.children.map(\.item.id) == ["##store.state", "##store.actions", "##store.builtins"])
    #expect(store.children[0].children.map(\.item.id) == ["state:status"])
    #expect(store.children[1].children.map(\.item.id) == ["action:save"])
    #expect(store.children[2].children.map(\.item.id) == ["builtin:quit", "builtin:closeWindow"])
    #expect(store.children[1].children[0].parent === store.children[1])
  }

  @Test func theStoreComesAfterTheAPIAndBeforeIcons() {
    let ids = buildOutlineTree(from: [], stateTypeName: "AppState").map(\.item.id)
    let api = ids.firstIndex(of: "##api")
    let store = ids.firstIndex(of: "##store")
    let icons = ids.firstIndex(of: "##icons")
    #expect(api != nil && store != nil && icons != nil)
    #expect(api! < store! && store! < icons!)
  }

  @Test func anAppWithItsOwnRezHasNoStore() {
    let nodes = buildOutlineTree(from: [], generatesResources: false, stateTypeName: "AppState")
    #expect(storeNode(nodes) == nil)
  }

  @Test func storeRowsSelectTheirStoreItems() throws {
    let nodes = buildOutlineTree(
      from: [], bindings: [BindingDefinition(id: "status", cppStateField: "statusText")],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")], stateTypeName: "GalleryState")
    let store = try #require(storeNode(nodes))
    #expect(store.item.documentSelection == .store)
    #expect(store.children[0].children[0].item.documentSelection == .storeStateField(id: "status"))
    #expect(store.children[1].children[0].item.documentSelection == .storeAction(id: "save"))
    #expect(store.children[2].children[0].item.documentSelection == .storeBuiltin(.quit))
  }

  @Test func onlyADocumentOwnedSchemaIsRenamable() throws {
    let owned = buildOutlineTree(
      from: [], actions: [ActionDefinition(id: "save", cppTypeName: "Save")], stateTypeName: "S", storeEditable: true)
    let cpp = buildOutlineTree(
      from: [], actions: [ActionDefinition(id: "save", cppTypeName: "Save")], stateTypeName: "S", storeEditable: false)
    #expect(try #require(storeNode(owned)).children[1].children[0].item.isRenamable)
    #expect(!(try #require(storeNode(cpp)).children[1].children[0].item.isRenamable))
  }

  @Test func theAncestorsOfANewActionAreTheStoreAndActions() {
    let nodes = buildOutlineTree(
      from: [], actions: [ActionDefinition(id: "save", cppTypeName: "Save")], stateTypeName: "S")
    let path = outlinePath(to: "action:save", in: nodes)
    #expect(path.map(\.item.id) == ["##store", "##store.actions", "action:save"])
    #expect(outlinePath(to: "action:missing", in: nodes).isEmpty)
  }
}
