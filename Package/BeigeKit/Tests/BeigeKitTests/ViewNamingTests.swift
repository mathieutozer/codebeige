import BeigeModels
import CppGeneration
import Testing

@testable import BeigeKit

/// View names are how the generated wiring finds a connected view, so new
/// and duplicated views get names nothing else in the document uses.
@MainActor @Suite struct ViewNamingTests {
  private func reduce(_ state: inout BeigeFeature.State, _ action: BeigeFeature.Action) {
    _ = BeigeFeature().reduce(into: &state, action: action)
  }

  private func windowState() -> (BeigeFeature.State, String) {
    var state = BeigeFeature.State()
    let window = WindowDefinition.defaultWindow(title: "Window", views: [])
    state.windows = [window]
    return (state, window.id)
  }

  @Test func addingTwoButtonsGivesUniqueNames() {
    var (state, windowId) = windowState()
    reduce(&state, .addRootView(windowId: windowId, type: .button))
    reduce(&state, .addRootView(windowId: windowId, type: .button))
    #expect(state.windows[id: windowId]?.views.map(\.name) == ["Button", "Button 2"])
  }

  @Test func namesAreUniqueAcrossWindows() {
    var (state, windowId) = windowState()
    let other = WindowDefinition.defaultWindow(title: "Other", views: [ViewDefinition(type: .button, name: "Button")])
    state.windows.append(other)
    reduce(&state, .addRootView(windowId: windowId, type: .button))
    #expect(state.windows[id: windowId]?.views.map(\.name) == ["Button 2"])
  }

  @Test func duplicatingAViewGivesItAUniqueName() {
    var (state, windowId) = windowState()
    let save = ViewDefinition(type: .button, name: "Save", actionId: "save")
    state.windows[id: windowId]?.views = [save]
    state.selection = .view(windowId: windowId, viewId: save.id)
    reduce(&state, .duplicateSelected)
    #expect(state.windows[id: windowId]?.views.map(\.name) == ["Save", "Save 2"])
  }

  @Test func duplicatingAContainerRenamesItsChildren() {
    var (state, windowId) = windowState()
    let stack = ViewDefinition(type: .vStack, name: "Form", children: [ViewDefinition(type: .button, name: "OK")])
    state.windows[id: windowId]?.views = [stack]
    state.selection = .view(windowId: windowId, viewId: stack.id)
    reduce(&state, .duplicateSelected)
    let names = state.windows[id: windowId]?.views.map { [$0.name] + $0.children.map(\.name) }
    #expect(names == [["Form", "OK"], ["Form 2", "OK 2"]])
  }

  @Test func rescanKeepsChangeActionIds() {
    var state = BeigeFeature.State()
    state.bindings = [BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "nameChanged")]
    state.discoveredCpp = CppSourceParser.parse(
      """
      struct AppState {
        std::string name;
      };

      struct NameChanged {
        std::string text;
      };

      using AppAction = std::variant<NameChanged>;
      """
    )
    reduce(&state, .syncBindingsFromCpp)
    #expect(state.bindings.first?.changeActionId == "nameChanged")
  }
}
