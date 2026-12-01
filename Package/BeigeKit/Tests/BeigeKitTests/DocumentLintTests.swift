import BeigeModels
import CppGeneration
import Foundation
import Testing

@testable import BeigeKit

/// The document checks for the state/action model: unwired ids, one-way
/// bindings, duplicate ids, and actions missing from the C++.
///
/// The issues carry stable identifiers (`ProjectIssue.id` is derived from
/// severity, group, detail and message), so the tests pin the messages.
@Suite struct DocumentLintTests {
  private func state(
    views: [ViewDefinition],
    bindings: [BindingDefinition] = [],
    actions: [ActionDefinition] = []
  ) -> BeigeFeature.State {
    var state = BeigeFeature.State()
    state.windows = [.defaultWindow(title: "Window", views: views)]
    state.bindings = bindings
    state.actions = actions
    return state
  }

  private func first(_ state: BeigeFeature.State, _ message: String) -> ProjectIssue? {
    state.documentIssues.first { $0.message == message }
  }

  // MARK: - unwired-action (error)

  @Test func anUndefinedActionIdIsAnError() throws {
    let state = state(views: [ViewDefinition(type: .button, name: "Go", actionId: "go")])
    let issue = try #require(first(state, "Action 'go' isn't defined"))
    #expect(issue.severity == .error)
  }

  @Test func aBuiltinActionIdIsWired() {
    let state = state(
      views: [
        ViewDefinition(type: .button, name: "Quit", actionId: "quit"),
        ViewDefinition(type: .button, name: "Close", actionId: "closeWindow"),
      ]
    )
    #expect(first(state, "Action 'quit' isn't defined") == nil)
    #expect(first(state, "Action 'closeWindow' isn't defined") == nil)
  }

  @Test func aDeclaredActionIdIsWired() {
    let state = state(
      views: [ViewDefinition(type: .button, name: "Go", actionId: "go")],
      actions: [ActionDefinition(id: "go", cppTypeName: "Go")]
    )
    #expect(first(state, "Action 'go' isn't defined") == nil)
  }

  // MARK: - unwired-binding (error)

  @Test func anUndefinedBindingIdIsAnError() throws {
    let state = state(views: [ViewDefinition(type: .textField, name: "Name", bindingId: "name")])
    let issue = try #require(first(state, "Binding 'name' isn't defined"))
    #expect(issue.severity == .error)
  }

  @Test func bindingIdsMatchCaseInsensitively() {
    let state = state(
      views: [ViewDefinition(type: .textField, name: "Name", bindingId: "name")],
      bindings: [BindingDefinition(id: "Name", type: .text, cppStateField: "name")]
    )
    #expect(first(state, "Binding 'name' isn't defined") == nil)
  }

  // MARK: - unknown-change-action (error)

  @Test func aChangeActionThatIsntDeclaredIsAnError() throws {
    let state = state(
      views: [ViewDefinition(type: .textField, name: "Name", bindingId: "name")],
      bindings: [
        BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "nope")
      ]
    )
    let issue = try #require(first(state, "Change action 'nope' isn't defined"))
    #expect(issue.severity == .error)
  }

  @Test func aChangeActionThatIsDeclaredIsFine() {
    let state = state(
      views: [ViewDefinition(type: .textField, name: "Name", bindingId: "name")],
      bindings: [
        BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "nameChanged")
      ],
      actions: [
        ActionDefinition(
          id: "nameChanged",
          cppTypeName: "NameChanged",
          cppFields: [CppField(name: "text", cppType: "std::string")]
        )
      ]
    )
    #expect(first(state, "Change action 'nameChanged' isn't defined") == nil)
  }

  // MARK: - one-way-binding (warning)

  @Test func aBoundEditableControlWithoutAChangeActionIsAWarning() throws {
    let state = state(
      views: [ViewDefinition(type: .textField, name: "Name", bindingId: "name")],
      bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name")]
    )
    let issue = try #require(first(state, "Edits never reach the state: the binding has no change action"))
    #expect(issue.severity == .warning)
  }

  @Test func aTwoWayEditableControlIsNotFlagged() {
    let state = state(
      views: [ViewDefinition(type: .checkbox, name: "On", bindingId: "on")],
      bindings: [
        BindingDefinition(id: "on", type: .boolean, cppStateField: "on", changeActionId: "onChanged")
      ],
      actions: [
        ActionDefinition(
          id: "onChanged",
          cppTypeName: "OnChanged",
          cppFields: [CppField(name: "on", cppType: "bool")]
        )
      ]
    )
    #expect(first(state, "Edits never reach the state: the binding has no change action") == nil)
  }

  @Test func aReadonlyBoundControlIsNotFlagged() {
    // A bound static text displays state; it edits nothing.
    let state = state(
      views: [ViewDefinition(type: .text, name: "Status", bindingId: "status")],
      bindings: [BindingDefinition(id: "status", type: .text, cppStateField: "statusText")]
    )
    #expect(first(state, "Edits never reach the state: the binding has no change action") == nil)
  }

  // MARK: - connected names (error)

  @Test func manyViewsMaySendOneAction() {
    let state = state(
      views: [
        ViewDefinition(type: .button, name: "A", actionId: "go"),
        ViewDefinition(type: .button, name: "B", actionId: "go"),
      ],
      actions: [ActionDefinition(id: "go", cppTypeName: "Go")]
    )
    #expect(!state.documentIssues.contains { $0.message.contains("views use") || $0.message.contains("named") })
  }

  @Test func renamingAConnectedViewToATakenNameIsAnError() throws {
    var state = BeigeFeature.State()
    state.actions = [ActionDefinition(id: "save", cppTypeName: "Save")]
    state.windows = [
      .defaultWindow(title: "One", views: [ViewDefinition(type: .button, name: "Save", actionId: "save")]),
      .defaultWindow(title: "Two", views: [ViewDefinition(type: .button, name: "Save", actionId: "save")]),
    ]
    let issue = try #require(first(state, "2 views are named 'Save'"))
    #expect(issue.severity == .error)
  }

  @Test func aConnectedViewSharingANameWithAnUnconnectedOneIsAnError() {
    let state = state(
      views: [
        ViewDefinition(type: .button, name: "Save"),
        ViewDefinition(type: .button, name: "Save", actionId: "save"),
      ],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")]
    )
    #expect(first(state, "2 views are named 'Save'")?.severity == .error)
  }

  @Test func unconnectedDuplicateNamesAreFine() {
    let state = state(
      views: [ViewDefinition(type: .button, name: "Button"), ViewDefinition(type: .button, name: "Button")]
    )
    #expect(first(state, "2 views are named 'Button'") == nil)
  }

  @Test func aTwoWayCheckboxThatAlsoSendsIsAWarning() throws {
    let state = state(
      views: [ViewDefinition(type: .checkbox, name: "Enabled", bindingId: "enabled", actionId: "toggled")],
      bindings: [BindingDefinition(id: "enabled", type: .boolean, cppStateField: "enabled", changeActionId: "enabledChanged")],
      actions: [
        ActionDefinition(id: "toggled", cppTypeName: "Toggled", cppFields: [CppField(name: "on", cppType: "bool")]),
        ActionDefinition(id: "enabledChanged", cppTypeName: "EnabledChanged", cppFields: [CppField(name: "on", cppType: "bool")]),
      ]
    )
    let issue = try #require(first(state, "Sends never fires: its click already sends 'enabledChanged'"))
    #expect(issue.severity == .warning)
  }

  @Test func aConnectedNameTheMacCantSpellIsAnError() throws {
    let state = state(
      views: [ViewDefinition(type: .button, name: "保存", actionId: "save")],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")]
    )
    let issue = try #require(first(state, "View name '保存' can't be written in Mac OS Roman"))
    #expect(issue.severity == .error)
  }

  @Test func aConnectedViewWithNoNameIsAnError() throws {
    let state = state(
      views: [ViewDefinition(type: .button, name: " ", actionId: "save")].map { var v = $0; v.name = ""; return v },
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")]
    )
    #expect(try #require(first(state, "A connected view has no name")).severity == .error)
  }

  // MARK: - action-not-in-cpp (warning, pre-existing)

  @Test func anActionMissingFromTheCppIsAWarning() throws {
    // What discovery would find in a main.cpp that knows no "Gone".
    let discovered = CppSourceParser.parse(
      """
      struct AppState {
        int count = 0;
      };

      struct Today {
      };

      using AppAction = std::variant<Today>;
      """
    )
    var state = state(
      views: [],
      actions: [ActionDefinition(id: "gone", cppTypeName: "Gone")]
    )
    state.discoveredCpp = discovered
    let issue = try #require(first(state, "main.cpp doesn't define action 'Gone'"))
    #expect(issue.severity == .warning)
  }
}
