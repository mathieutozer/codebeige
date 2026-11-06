import ComposableArchitecture
import BeigeModels
import Foundation
import Omnibox

@Reducer
public struct ViewEditorFeature {

  @ObservableState
  public struct State: Equatable {
    public var views: IdentifiedArrayOf<ViewDefinition>
    public var selectedViewId: String?
    public var omnibox: OmniboxFeature.State

    public init(
      views: IdentifiedArrayOf<ViewDefinition> = [],
      selectedViewId: String? = nil,
      omnibox: OmniboxFeature.State = OmniboxFeature.State()
    ) {
      self.views = views
      self.selectedViewId = selectedViewId
      self.omnibox = omnibox
    }

    /// The currently selected view definition, searched recursively.
    public var selectedView: ViewDefinition? {
      guard let id = selectedViewId else { return nil }
      return findView(id: id, in: Array(views))
    }
  }

  public enum Action: BindableAction {
    case addRootView(ViewType)  // tca:internal
    case binding(BindingAction<State>)
    /// Deletes a view from the hierarchy by identifier.
    case deleteView(String)  // tca:api
    /// Inserts a new child view under the given parent identifier.
    case insertChild(parentId: String, type: ViewType)  // tca:api
    case moveView(id: String, newParentId: String?, index: Int)  // tca:internal
    case omnibox(OmniboxFeature.Action)
    case renameView(id: String, name: String)  // tca:internal
    /// Selects the active view in the editor.
    case selectView(String?)  // tca:view
    case showOmnibox  // tca:internal
    /// Sets the action identifier for a view.
    case updateActionId(id: String, actionId: String?)  // tca:api
    /// Sets the binding identifier for a view.
    case updateBindingId(id: String, bindingId: String?)  // tca:api
    /// Updates the Yoga layout configuration for a view.
    case updateLayout(id: String, layout: YogaLayout)  // tca:api
    /// Replaces the type-specific properties for a view.
    case updateProperties(id: String, properties: ViewProperties)  // tca:api
  }

  @Dependency(\.uuid) var uuid

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()

    Scope(state: \.omnibox, action: \.omnibox) {
      OmniboxFeature()
    }

    Reduce { state, action in
      switch action {
      case let .addRootView(type):
        let view = ViewDefinition(id: uuid().uuidString, type: type)
        state.views.append(view)
        state.selectedViewId = view.id
        return .none

      case .binding:
        return .none

      case let .deleteView(id):
        removeView(id: id, from: &state.views)
        if state.selectedViewId == id {
          state.selectedViewId = nil
        }
        return .none

      case let .insertChild(parentId, type):
        let child = ViewDefinition(id: uuid().uuidString, type: type)
        mutateView(id: parentId, in: &state.views) { parent in
          parent.children.append(child)
        }
        state.selectedViewId = child.id
        return .none

      case .moveView:
        // Tree reordering will be implemented with drag-and-drop
        return .none

      case let .omnibox(.delegate(.search(query))):
        state.omnibox.receive(query: query, sections: ComponentOmnibox.sections(matching: query))
        return .none

      case let .omnibox(.delegate(.selected(item, _))):
        guard let viewType = ComponentOmnibox.viewType(for: item) else { return .none }
        // If selected view is a container, insert as child; otherwise add as root
        if let selectedId = state.selectedViewId,
          let selectedView = findView(id: selectedId, in: Array(state.views)),
          selectedView.type.isContainer
        {
          return .send(.insertChild(parentId: selectedId, type: viewType))
        } else {
          return .send(.addRootView(viewType))
        }

      case .omnibox:
        return .none

      case let .renameView(id, name):
        mutateView(id: id, in: &state.views) { view in
          view.name = name
        }
        return .none

      case let .selectView(id):
        state.selectedViewId = id
        return .none

      case .showOmnibox:
        ComponentOmnibox.present(&state.omnibox)
        return .none

      case let .updateActionId(id, actionId):
        mutateView(id: id, in: &state.views) { view in
          view.actionId = actionId
        }
        return .none

      case let .updateBindingId(id, bindingId):
        mutateView(id: id, in: &state.views) { view in
          view.bindingId = bindingId
        }
        return .none

      case let .updateLayout(id, layout):
        mutateView(id: id, in: &state.views) { view in
          view.layout = layout
        }
        return .none

      case let .updateProperties(id, properties):
        mutateView(id: id, in: &state.views) { view in
          view.properties = properties
        }
        return .none
      }
    }
  }
}

// MARK: - Tree Helpers

/// Find a view by ID in a recursive tree.
func findView(id: String, in views: [ViewDefinition]) -> ViewDefinition? {
  for view in views {
    if view.id == id { return view }
    if let found = findView(id: id, in: view.children) { return found }
  }
  return nil
}

/// Mutate a view by ID in-place within a recursive tree.
func mutateView(
  id: String,
  in views: inout IdentifiedArrayOf<ViewDefinition>,
  transform: (inout ViewDefinition) -> Void
) {
  for index in views.indices {
    if views[index].id == id {
      transform(&views[index])
      return
    }
    mutateChildren(id: id, in: &views[index].children, transform: transform)
  }
}

private func mutateChildren(
  id: String,
  in children: inout [ViewDefinition],
  transform: (inout ViewDefinition) -> Void
) {
  for index in children.indices {
    if children[index].id == id {
      transform(&children[index])
      return
    }
    mutateChildren(id: id, in: &children[index].children, transform: transform)
  }
}

/// Remove a view by ID from a recursive tree.
func removeView(
  id: String,
  from views: inout IdentifiedArrayOf<ViewDefinition>
) {
  if views.remove(id: id) != nil { return }
  for index in views.indices {
    removeFromChildren(id: id, in: &views[index].children)
  }
}

private func removeFromChildren(
  id: String,
  in children: inout [ViewDefinition]
) {
  if let index = children.firstIndex(where: { $0.id == id }) {
    children.remove(at: index)
    return
  }
  for index in children.indices {
    removeFromChildren(id: id, in: &children[index].children)
  }
}
