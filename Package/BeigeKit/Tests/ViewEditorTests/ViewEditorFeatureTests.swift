import ComposableArchitecture
import BeigeModels
import Foundation
import Testing
import ViewEditor

@MainActor
@Suite("ViewEditorFeature Tests")
struct ViewEditorFeatureTests {
  private let generatedViewId = "00000000-0000-0000-0000-000000000000"
  private let generatedViewUUID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

  private func makeStore(
    initialState: ViewEditorFeature.State = .init()
  ) -> TestStoreOf<ViewEditorFeature> {
    TestStore(initialState: initialState) {
      ViewEditorFeature()
    } withDependencies: {
      $0.uuid = .constant(generatedViewUUID)
    }
  }

  @Test("addRootView appends a root view and selects it")
  func addRootView() async {
    let store = makeStore()

    await store.send(.addRootView(.text)) {
      $0.views = [ViewDefinition(id: self.generatedViewId, type: .text)]
      $0.selectedViewId = self.generatedViewId
    }
  }

  @Test("deleteView removes a nested view and clears its selection")
  func deleteView() async {
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(
            id: "root",
            type: .vStack,
            children: [
              ViewDefinition(id: "child", type: .text)
            ]
          )
        ],
        selectedViewId: "child"
      )
    )

    await store.send(.deleteView("child")) {
      $0.views[0].children = []
      $0.selectedViewId = nil
    }
  }

  @Test("insertChild appends a child to the parent and selects it")
  func insertChild() async {
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(id: "parent", type: .vStack)
        ]
      )
    )

    await store.send(.insertChild(parentId: "parent", type: .button)) {
      $0.views[0].children = [ViewDefinition(id: self.generatedViewId, type: .button)]
      $0.selectedViewId = self.generatedViewId
    }
  }

  @Test("moveView currently returns no effect")
  func moveView() async {
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(id: "root", type: .vStack)
        ]
      )
    )

    await store.send(.moveView(id: "root", newParentId: nil, index: 0))
  }

  @Test("renameView updates the matching view name")
  func renameView() async {
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(id: "root", type: .text, name: "Old Name")
        ]
      )
    )

    await store.send(.renameView(id: "root", name: "New Name")) {
      $0.views[0].name = "New Name"
    }
  }

  @Test("selectView updates selectedViewId")
  func selectView() async {
    let store = makeStore()

    await store.send(.selectView("root")) {
      $0.selectedViewId = "root"
    }
  }

  @Test("showOmnibox presents the omnibox")
  func showOmnibox() async {
    let store = makeStore()

    await store.send(.showOmnibox) {
      $0.omnibox.isOpen = true
      $0.omnibox.placeholder = ComponentOmnibox.placeholder
      $0.omnibox.emptyQuerySections = ComponentOmnibox.sections(matching: "")
    }
  }

  @Test("updateActionId stores the action identifier")
  func updateActionId() async {
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(id: "root", type: .button)
        ]
      )
    )

    await store.send(.updateActionId(id: "root", actionId: "save")) {
      $0.views[0].actionId = "save"
    }
  }

  @Test("updateBindingId stores the binding identifier")
  func updateBindingId() async {
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(id: "root", type: .textField)
        ]
      )
    )

    await store.send(.updateBindingId(id: "root", bindingId: "username")) {
      $0.views[0].bindingId = "username"
    }
  }

  @Test("updateLayout replaces the layout")
  func updateLayout() async {
    let layout = YogaLayout(
      flexDirection: .row,
      width: .points(320),
      gap: 12
    )
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(id: "root", type: .vStack)
        ]
      )
    )

    await store.send(.updateLayout(id: "root", layout: layout)) {
      $0.views[0].layout = layout
    }
  }

  @Test("updateProperties replaces the view properties")
  func updateProperties() async {
    let properties = ViewProperties(title: "Save", bold: true, isDefault: true)
    let store = makeStore(
      initialState: ViewEditorFeature.State(
        views: [
          ViewDefinition(id: "root", type: .button)
        ]
      )
    )

    await store.send(.updateProperties(id: "root", properties: properties)) {
      $0.views[0].properties = properties
    }
  }
}
