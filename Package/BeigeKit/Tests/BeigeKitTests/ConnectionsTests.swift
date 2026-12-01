import BeigeModels
import CppGeneration
import Testing

@testable import BeigeKit

/// Connections as Interface Builder drew them: a control's Sends, Value and
/// Edits send plugs, joined to the Store's state fields and actions.
@Suite struct ConnectionsTests {
  private let windowId = "main"

  private func state(
    views: [ViewDefinition],
    bindings: [BindingDefinition] = [],
    actions: [ActionDefinition] = [],
    menus: [MenuDefinition] = []
  ) -> BeigeFeature.State {
    var state = BeigeFeature.State()
    state.windows = [WindowDefinition(id: windowId, title: "Window", views: views)]
    state.bindings = bindings
    state.actions = actions
    state.menuEditor.menus = .init(uniqueElements: menus)
    return state
  }

  private func view(_ state: BeigeFeature.State, _ id: String) -> ViewDefinition? {
    findView(id: id, in: state.windows[id: windowId]?.views ?? [])
  }

  private let textAction = ActionDefinition(
    id: "rename", cppTypeName: "Rename", cppFields: [CppField(name: "text", cppType: "std::string")])
  private let plainAction = ActionDefinition(id: "save", cppTypeName: "Save")

  // MARK: - Connecting

  @Test func connectingAButtonSetsItsActionId() {
    let button = ViewDefinition(id: "b", type: .button, name: "Save")
    var s = state(views: [button], actions: [plainAction])
    s.connect(.view(windowId: windowId, viewId: "b"), .sends, to: .action(id: "save"))
    #expect(view(s, "b")?.actionId == "save")
  }

  @Test func connectingAMenuItemToQuitStoresTheBuiltin() {
    let item = MenuItem(id: "q", title: "Quit", shortcut: "Q")
    let menu = MenuDefinition(id: "file", title: "File", items: [item])
    var s = state(views: [], menus: [menu])
    s.connect(.menuItem(menuId: "file", itemId: "q"), .sends, to: .builtin(.quit))
    #expect(s.menuEditor.menus[id: "file"]?.items.first?.actionId == "quit")
  }

  @Test func editsSendLivesOnTheBinding() {
    let field = ViewDefinition(id: "f", type: .textField, name: "Name", bindingId: "name")
    var s = state(
      views: [field], bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name")],
      actions: [textAction])
    s.connect(.view(windowId: windowId, viewId: "f"), .editsSend, to: .action(id: "rename"))
    #expect(s.bindings.first?.changeActionId == "rename")
  }

  @Test func anIncompatibleConnectionIsRefused() {
    let popup = ViewDefinition(id: "p", type: .popupMenu, name: "Size")
    var s = state(views: [popup], actions: [plainAction])
    s.connect(.view(windowId: windowId, viewId: "p"), .sends, to: .action(id: "save"))
    #expect(view(s, "p")?.actionId == nil)
  }

  @Test func connectingRenamesAViewWhoseNameIsTaken() {
    var s = state(
      views: [ViewDefinition(id: "a", type: .button, name: "Button"), ViewDefinition(id: "b", type: .button, name: "Button")],
      actions: [plainAction])
    s.connect(.view(windowId: windowId, viewId: "b"), .sends, to: .action(id: "save"))
    #expect(view(s, "a")?.name == "Button")
    #expect(view(s, "b")?.name == "Button 2")
  }

  @Test func disconnectingClearsEachPlug() {
    let field = ViewDefinition(id: "f", type: .textField, name: "Name", bindingId: "name", actionId: "rename")
    var s = state(
      views: [field],
      bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "rename")],
      actions: [textAction])
    let source = ConnectionSource.view(windowId: windowId, viewId: "f")
    s.disconnect(source, .editsSend)
    #expect(s.bindings.first?.changeActionId == nil)
    s.disconnect(source, .sends)
    #expect(view(s, "f")?.actionId == nil)
    s.disconnect(source, .value)
    #expect(view(s, "f")?.bindingId == nil)
  }

  // MARK: - Reading

  @Test func compatibleTargetsFollowThePlugTable() {
    let popup = ViewDefinition(id: "p", type: .popupMenu, name: "Size")
    let field = ViewDefinition(id: "f", type: .textField, name: "Name")
    let s = state(
      views: [popup, field],
      bindings: [
        BindingDefinition(id: "name", type: .text, cppStateField: "name"),
        BindingDefinition(id: "on", type: .boolean, cppStateField: "on"),
      ],
      actions: [plainAction, textAction])
    #expect(
      s.compatibleTargets(for: .view(windowId: windowId, viewId: "p"), plug: .sends)
        == [.action(id: "rename"), .builtin(.quit), .builtin(.closeWindow)])
    #expect(s.compatibleTargets(for: .view(windowId: windowId, viewId: "f"), plug: .value) == [.stateField(bindingId: "name")])
  }

  @Test func aTwoWayCheckboxsSendsIsDisabled() {
    let box = ViewDefinition(id: "c", type: .checkbox, name: "On", bindingId: "on")
    let s = state(
      views: [box],
      bindings: [BindingDefinition(id: "on", type: .boolean, cppStateField: "on", changeActionId: "toggle")],
      actions: [ActionDefinition(id: "toggle", cppTypeName: "Toggle", cppFields: [CppField(name: "on", cppType: "bool")])])
    let connections = s.connections(of: .view(windowId: windowId, viewId: "c"))
    #expect(connections.map(\.plug) == [.sends, .value, .editsSend])
    #expect(connections[0].isDisabled)
    #expect(connections[2].target == .action(id: "toggle"))
    #expect(s.compatibleTargets(for: .view(windowId: windowId, viewId: "c"), plug: .sends).isEmpty)
  }

  @Test func manualValuesAreMarked() {
    let list = ViewDefinition(id: "l", type: .list, name: "Notes", bindingId: "notes")
    let s = state(views: [list], bindings: [BindingDefinition(id: "notes", type: .arrayController, cppStateField: "notes")])
    let value = s.connections(of: .view(windowId: windowId, viewId: "l")).first { $0.plug == .value }
    #expect(value?.target == .stateField(bindingId: "notes"))
    #expect(value?.isManual == true)
  }

  @Test func referencingSourcesListsViewsAndMenuItems() {
    let button = ViewDefinition(id: "b", type: .button, name: "Save", actionId: "save")
    let item = MenuItem(id: "s", title: "Save", shortcut: "S", actionId: "save")
    let s = state(
      views: [button], actions: [plainAction],
      menus: [MenuDefinition(id: "file", title: "File", items: [item])])
    let refs = s.referencingSources(of: .action(id: "save"))
    #expect(refs.map(\.source) == [.view(windowId: windowId, viewId: "b"), .menuItem(menuId: "file", itemId: "s")])
    #expect(refs.allSatisfy { $0.plug == .sends })
  }

  // MARK: - Declaring

  @Test func newActionFromADatePickerHasYearMonthDay() throws {
    var s = state(views: [ViewDefinition(id: "d", type: .datePicker, name: "Due Date")])
    let made = s.newAction(for: .view(windowId: windowId, viewId: "d"), .sends)
    let id = try #require(made)
    let action = try #require(s.actions.first { $0.id == id })
    #expect(action.cppTypeName == "DueDateChosen")
    #expect(action.cppFields.map(\.name) == ["year", "month", "day"])
    #expect(view(s, "d")?.actionId == id)
  }

  @Test func newActionFromAButtonIsClicked() throws {
    var s = state(views: [ViewDefinition(id: "b", type: .button, name: "Push Button")])
    let made = s.newAction(for: .view(windowId: windowId, viewId: "b"), .sends)
    let id = try #require(made)
    #expect(id == "pushButtonClicked")
    #expect(s.actions.first?.cppFields.isEmpty == true)
  }

  @Test func connectTwoWayCreatesFieldChanged() throws {
    var s = state(
      views: [ViewDefinition(id: "f", type: .textField, name: "Name")],
      bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name")])
    s.connectTwoWay(.view(windowId: windowId, viewId: "f"), bindingId: "name")
    let action = try #require(s.actions.first)
    #expect(action.cppTypeName == "NameChanged")
    #expect(action.cppFields == [CppField(name: "text", cppType: "std::string")])
    #expect(view(s, "f")?.bindingId == "name")
    #expect(s.bindings.first?.changeActionId == action.id)
  }

  @Test func declaredNamesBecomeValidUniqueIdentifiers() {
    var s = state(views: [])
    #expect(s.declareAction(named: "Save File", fields: []) == "saveFile")
    #expect(s.declareAction(named: "Save File", fields: []) == "saveFile2")
    #expect(s.declareAction(named: "2go", fields: []) == "a2go")
    #expect(s.declareAction(named: "class", fields: []) == "aClass")
    #expect(s.declareAction(named: "", fields: []) == "action")
    #expect(s.declareAction(named: "quit", fields: []) == "quit2")  // never shadows a built-in
    #expect(s.actions.map(\.cppTypeName) == ["SaveFile", "SaveFile2", "A2go", "Class", "Action", "Quit2"])
    #expect(s.declareStateField(named: "class", type: .text) == "aClass")
    #expect(s.bindings.first?.cppStateField == "aClass")
  }

  @Test func renamingAnActionRemapsEverySender() {
    let button = ViewDefinition(id: "b", type: .button, name: "Go", actionId: "rename")
    let field = ViewDefinition(id: "f", type: .textField, name: "Name", bindingId: "name")
    let item = MenuItem(id: "m", title: "Go", shortcut: "G", actionId: "rename")
    var s = state(
      views: [button, field],
      bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "rename")],
      actions: [textAction], menus: [MenuDefinition(id: "file", title: "File", items: [item])])
    s.renameAction(id: "rename", to: "Retitle")
    #expect(s.actions.first?.cppTypeName == "Retitle")
    #expect(view(s, "b")?.actionId == "retitle")
    #expect(s.menuEditor.menus[id: "file"]?.items.first?.actionId == "retitle")
    #expect(s.bindings.first?.changeActionId == "retitle")
  }

  @Test func renamingAStateFieldRebindsItsViews() {
    let label = ViewDefinition(id: "t", type: .text, name: "Status", bindingId: "status")
    var s = state(views: [label], bindings: [BindingDefinition(id: "status", type: .text, cppStateField: "status")])
    s.renameStateField(id: "status", to: "status text")
    #expect(s.bindings.first?.cppStateField == "statusText")
    #expect(view(s, "t")?.bindingId == "statusText")
  }

  @Test func deletingAnActionDisconnectsEverySender() {
    let button = ViewDefinition(id: "b", type: .button, name: "Go", actionId: "rename")
    let item = MenuItem(id: "m", title: "Go", shortcut: "G", actionId: "rename")
    var s = state(
      views: [button],
      bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "rename")],
      actions: [textAction], menus: [MenuDefinition(id: "file", title: "File", items: [item])])
    s.deleteAction(id: "rename")
    #expect(s.actions.isEmpty)
    #expect(view(s, "b")?.actionId == nil)
    #expect(s.menuEditor.menus[id: "file"]?.items.first?.actionId == nil)
    #expect(s.bindings.first?.changeActionId == nil)
  }

  @Test func deletingAStateFieldUnbindsItsViews() {
    let label = ViewDefinition(id: "t", type: .text, name: "Status", bindingId: "status")
    var s = state(views: [label], bindings: [BindingDefinition(id: "status", type: .text, cppStateField: "status")])
    s.deleteStateField(id: "status")
    #expect(s.bindings.isEmpty)
    #expect(view(s, "t")?.bindingId == nil)
  }

  @Test func changingAnActionsFieldsDisconnectsSendersThatCantFillIt() {
    let popup = ViewDefinition(id: "p", type: .popupMenu, name: "Size", actionId: "rename")
    var s = state(views: [popup], actions: [textAction])
    s.updateActionFields(id: "rename", fields: [CppField(name: "on", cppType: "bool")])
    #expect(view(s, "p")?.actionId == nil)
  }

  @Test func changingAStateFieldsTypeUnbindsViewsThatCantShowIt() {
    let box = ViewDefinition(id: "c", type: .checkbox, name: "On", bindingId: "on")
    var s = state(views: [box], bindings: [BindingDefinition(id: "on", type: .boolean, cppStateField: "on")])
    s.updateStateFieldType(id: "on", type: .text)
    #expect(view(s, "c")?.bindingId == nil)
  }

  @Test func aCppOwnedSchemaIsReadOnlyButConnectable() {
    var s = state(views: [ViewDefinition(id: "b", type: .button, name: "Go")], actions: [plainAction])
    s.discoveredCpp = CppSourceParser.parse(
      """
      struct AppState {
        int count = 0;
      };

      struct Save {
      };

      using AppAction = std::variant<Save>;
      """
    )
    #expect(s.schemaOwner == .cpp(stateTypeName: "AppState"))
    #expect(s.declareAction(named: "Other", fields: []) == nil)
    #expect(s.declareStateField(named: "x", type: .text) == nil)
    s.renameAction(id: "save", to: "Keep")
    s.deleteAction(id: "save")
    #expect(s.actions == [plainAction])
    #expect(s.newAction(for: .view(windowId: windowId, viewId: "b"), .sends) == nil)
    s.connect(.view(windowId: windowId, viewId: "b"), .sends, to: .action(id: "save"))
    #expect(view(s, "b")?.actionId == "save")
  }

  @MainActor @Test func newActionFromPlugSelectsItForRenaming() {
    var s = state(views: [ViewDefinition(id: "b", type: .button, name: "Go")])
    _ = BeigeFeature().reduce(into: &s, action: .newActionFromPlug(.view(windowId: windowId, viewId: "b"), .sends))
    #expect(s.selection == .storeAction(id: "goClicked"))
    #expect(s.renamingStoreItem)
  }

  @MainActor @Test func renamingKeepsTheRenamedActionSelected() {
    var s = state(views: [], actions: [plainAction])
    s.selection = .storeAction(id: "save")
    _ = BeigeFeature().reduce(into: &s, action: .renameAction(id: "save", name: "Store It"))
    #expect(s.selection == .storeAction(id: "storeIt"))
  }

  @Test func actionFieldNamesBecomeValidUniqueIdentifiers() {
    var s = state(views: [], actions: [plainAction])
    s.updateActionFields(
      id: "save",
      fields: [
        CppField(name: "first name", cppType: "std::string"), CppField(name: "", cppType: "int"),
        CppField(name: "class", cppType: "bool"), CppField(name: "first name", cppType: "std::string"),
        CppField(name: "store", cppType: "std::string"),
      ])
    #expect(s.actions.first?.cppFields.map(\.name) == ["firstName", "value", "aClass", "firstName2", "aStore"])
  }

  @Test func connectingNamesAViewThatHasNoName() {
    var button = ViewDefinition(id: "b", type: .button)
    button.name = ""
    var s = state(views: [button], actions: [plainAction])
    s.connect(.view(windowId: windowId, viewId: "b"), .sends, to: .action(id: "save"))
    #expect(view(s, "b")?.name == "Button")
  }

  @Test func renamingAStateFieldToItsOwnNameChangesNothing() {
    // Gallery's binding "status" is the C++ field statusText.
    var s = state(views: [], bindings: [BindingDefinition(id: "status", type: .text, cppStateField: "statusText")])
    #expect(s.renameStateField(id: "status", to: "status") == "status")
    #expect(s.bindings.first?.cppStateField == "statusText")
  }

  @Test func renamingAnActionToItsOwnNameChangesNothing() {
    var s = state(views: [], actions: [ActionDefinition(id: "save", cppTypeName: "SaveIt")])
    #expect(s.renameAction(id: "save", to: "save") == "save")
    #expect(s.actions.first?.cppTypeName == "SaveIt")
  }
}
