import BeigeModels
import CppGeneration
import Testing
import ViewEditor

@testable import BeigeKit

/// What a connection drop offers: one choice applies at once, several pop
/// up a menu, none refuses the drop.
@Suite struct ConnectionChoiceTests {
  private let windowId = "main"

  private func state(_ views: [ViewDefinition]) -> BeigeFeature.State {
    var state = BeigeFeature.State()
    state.windows = [WindowDefinition(id: windowId, title: "Window", views: views)]
    state.bindings = [
      BindingDefinition(id: "name", type: .text, cppStateField: "name"),
      BindingDefinition(id: "on", type: .boolean, cppStateField: "on"),
    ]
    state.actions = [
      ActionDefinition(id: "save", cppTypeName: "Save"),
      ActionDefinition(id: "rename", cppTypeName: "Rename", cppFields: [CppField(name: "text", cppType: "std::string")]),
    ]
    return state
  }

  private func canvas(_ viewId: String) -> ConnectionDragPayload {
    ConnectionDragPayload(windowId: windowId, viewId: viewId)
  }

  @Test func aButtonDroppedOnAnActionRowConnectsSends() {
    let s = state([ViewDefinition(id: "b", type: .button, name: "Go")])
    let choices = s.connectionChoices(for: canvas("b"), droppedOn: .storeAction(id: "save"))
    #expect(choices.map(\.kind) == [.connect(.view(windowId: windowId, viewId: "b"), .sends, .action(id: "save"))])
  }

  @Test func aButtonDroppedOnQuitConnectsTheBuiltin() {
    let s = state([ViewDefinition(id: "b", type: .button, name: "Go")])
    let choices = s.connectionChoices(for: canvas("b"), droppedOn: .storeBuiltin(.quit))
    #expect(choices.map(\.kind) == [.connect(.view(windowId: windowId, viewId: "b"), .sends, .builtin(.quit))])
  }

  @Test func aTextFieldDroppedOnAStateRowOffersTwoWay() {
    let s = state([ViewDefinition(id: "f", type: .textField, name: "Name")])
    let choices = s.connectionChoices(for: canvas("f"), droppedOn: .storeStateField(id: "name"))
    #expect(choices.map(\.title) == ["Value ← name", "Value ↔ name (two-way)"])
    #expect(choices.last?.kind == .twoWay(.view(windowId: windowId, viewId: "f"), bindingId: "name"))
  }

  @Test func droppingOnTheStoreListsCompatibleTargetsAndNewAction() {
    let s = state([ViewDefinition(id: "b", type: .button, name: "Go")])
    let choices = s.connectionChoices(for: canvas("b"), droppedOn: .store)
    #expect(choices.map(\.title) == ["Sends → save", "Sends → rename", "Sends → Quit", "Sends → Close Window", "New Action…"])
    #expect(choices.last?.kind == .newAction(.view(windowId: windowId, viewId: "b"), .sends))
  }

  @Test func droppingOnAGroupOnlyOffersThatGroup() {
    let s = state([ViewDefinition(id: "f", type: .textField, name: "Name")])
    let titles = s.connectionChoices(for: canvas("f"), droppedOn: .storeGroup(.state)).map(\.title)
    #expect(titles == ["Value ← name", "Value ↔ name (two-way)"])
  }

  @Test func anIncompatibleDropHasNoChoices() {
    let s = state([ViewDefinition(id: "c", type: .checkbox, name: "On")])
    #expect(s.connectionChoices(for: canvas("c"), droppedOn: .storeStateField(id: "name")).isEmpty)
    #expect(s.connectionChoices(for: canvas("c"), droppedOn: .storeAction(id: "save")).isEmpty)
  }

  @Test func aCppOwnedSchemaOffersNoNewActionOrTwoWay() {
    var s = state([ViewDefinition(id: "f", type: .textField, name: "Name")])
    s.discoveredCpp = CppSourceParser.parse(
      """
      struct AppState {
        std::string name;
      };

      struct Rename {
        std::string text;
      };

      using AppAction = std::variant<Rename>;
      """
    )
    let titles = s.connectionChoices(for: canvas("f"), droppedOn: .store).map(\.title)
    #expect(!titles.contains("New Action…"))
    #expect(!titles.contains { $0.contains("two-way") })
    #expect(titles.contains("Value ← name"))
  }

  @Test func aPlugCircleDragOnlyOffersItsPlug() {
    let s = state([ViewDefinition(id: "f", type: .textField, name: "Name", bindingId: "name")])
    var payload = canvas("f")
    payload.plug = .editsSend
    let choices = s.connectionChoices(for: payload, droppedOn: .store)
    #expect(choices.map(\.title) == ["Edits send → rename", "New Action…"])
    #expect(choices.last?.kind == .newAction(.view(windowId: windowId, viewId: "f"), .editsSend))
  }

  @Test func aMenuItemPayloadConnectsTheItem() {
    var s = state([])
    s.menuEditor.menus = [MenuDefinition(id: "file", title: "File", items: [MenuItem(id: "q", title: "Quit")])]
    let payload = ConnectionDragPayload(menuId: "file", itemId: "q", plug: .sends)
    let choices = s.connectionChoices(for: payload, droppedOn: .storeBuiltin(.quit))
    #expect(choices.map(\.kind) == [.connect(.menuItem(menuId: "file", itemId: "q"), .sends, .builtin(.quit))])
  }
}
