import BeigeModels
import CppGeneration
import Foundation
import Testing

/// Small hand-built projects the generator runs against.
///
/// The assertions are on generated substrings, not whole-file snapshots:
/// the generator changes often and only the emitted calls matter here.
@Suite struct CppCodeGeneratorTests {
  private func project(
    name: String = "Gallery",
    views: [ViewDefinition] = [],
    bindings: [BindingDefinition] = [],
    actions: [ActionDefinition] = [],
    menus: [MenuDefinition] = []
  ) -> BeigeProject {
    BeigeProject(
      appInfo: AppInfo(name: name),
      menus: menus,
      windows: [.defaultWindow(title: "Window", views: views)],
      bindings: bindings,
      actions: actions
    )
  }

  // MARK: - Built-in actions

  @Test func builtinsWireButtonsBeforeProjectActionsResolve() {
    var p = project(
      views: [
        ViewDefinition(type: .button, actionId: "quit"),
        ViewDefinition(type: .button, actionId: "closeWindow"),
      ]
    )
    // Even a project action named "quit" loses to the built-in.
    p.actions = [ActionDefinition(id: "quit", cppTypeName: "AppQuit")]
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<ButtonView>(findByActionId(content, \"quit\").get(), \"Button\")"))
    #expect(code.contains("v->setAction([]() { ClassicUI::quit(); });"))
    #expect(code.contains("viewAs<ButtonView>(findByActionId(content, \"closeWindow\").get(), \"Button\")"))
    // closeWindow captures the view; it is a stable raw pointer in the resource tree.
    #expect(code.contains("v->setAction([v]() { if (auto* win = ClassicWindow::lookup(windowForView(v))) win->close(); });"))
    #expect(!code.contains("AppQuit"))
  }

  @Test func builtinsWireTheMenuBar() {
    let p = project(
      menus: [
        MenuDefinition(
          title: "File",
          items: [
            MenuItem(title: "Close Window", shortcut: "W", actionId: "closeWindow"),
            MenuItem(title: "Quit", shortcut: "Q", actionId: "quit"),
          ]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("{\"closeWindow\", []() { if (auto* win = ClassicWindow::lookup(GetFrontWindow())) win->close(); }}"))
    #expect(code.contains("{\"quit\", []() { ClassicUI::quit(); }}"))
  }

  @Test func builtinsOnACallbacklessViewAreATodo() {
    let p = project(views: [ViewDefinition(type: .text, actionId: "quit")])
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("// TODO: built-in action quit can't be wired to a text"))
    #expect(!code.contains("ClassicUI::quit()"))
  }

  @Test func builtinsOnNewViewTypesUseTheirCallbacks() {
    let p = project(
      views: [
        ViewDefinition(type: .textField, actionId: "quit"),
        ViewDefinition(type: .datePicker, actionId: "closeWindow"),
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("v->onChange([](const std::string&) { ClassicUI::quit(); });"))
    #expect(
      code.contains(
        "v->setOnChange([v](int, int, int) { if (auto* win = ClassicWindow::lookup(windowForView(v))) win->close(); });"
      )
    )
  }

  // MARK: - Two-way input bindings

  @Test func textFieldBindingSendsItsChangeAction() {
    let p = project(
      views: [ViewDefinition(type: .textField, bindingId: "name")],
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
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("v->setText(store.state().name);"))
    #expect(code.contains("v->onChange([&store](const std::string& text) { store.send(NameChanged{text}); });"))
  }

  @Test func checkboxBindingSendsItsChangeAction() {
    let p = project(
      views: [ViewDefinition(type: .checkbox, bindingId: "enabled")],
      bindings: [
        BindingDefinition(id: "enabled", type: .boolean, cppStateField: "enabled", changeActionId: "enabledChanged")
      ],
      actions: [
        ActionDefinition(
          id: "enabledChanged",
          cppTypeName: "EnabledChanged",
          cppFields: [CppField(name: "on", cppType: "bool")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("v->setChecked(store.state().enabled);"))
    #expect(code.contains("v->setOnChange([&store](bool on) { store.send(EnabledChanged{on}); });"))
  }

  @Test func textEditorBindingSendsItsChangeAction() {
    let p = project(
      views: [ViewDefinition(type: .textEditor, bindingId: "body")],
      bindings: [
        BindingDefinition(id: "body", type: .text, cppStateField: "body", changeActionId: "bodyChanged")
      ],
      actions: [
        ActionDefinition(
          id: "bodyChanged",
          cppTypeName: "BodyChanged",
          cppFields: [CppField(name: "text", cppType: "std::string")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("v->setText(store.state().body);"))
    #expect(code.contains("store.subscribe([v](const auto& s) {"))
    #expect(code.contains("v->onTextChange([&store](const std::string& text) { store.send(BodyChanged{text}); });"))
  }

  @Test func aChangeActionWithoutAPayloadFieldIsATodo() {
    let p = project(
      views: [ViewDefinition(type: .textField, bindingId: "name")],
      bindings: [
        BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "touched")
      ],
      actions: [ActionDefinition(id: "touched", cppTypeName: "Touched")]
    )
    let code = CppCodeGenerator.generate(from: p)
    // The initial set still goes out; the callback is a TODO, never broken code.
    #expect(code.contains("v->setText(store.state().name);"))
    #expect(code.contains("// TODO: change action Touched has no std::string field"))
    #expect(!code.contains("v->onChange"))
  }

  @Test func aOneWayBindingStaysOneWay() {
    let p = project(
      views: [ViewDefinition(type: .textField, bindingId: "name")],
      bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name")]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("v->setText(store.state().name);"))
    #expect(!code.contains("v->onChange"))
  }

  // MARK: - Action view types

  @Test func popupMenuSendsTheSelectedTitle() {
    let p = project(
      views: [ViewDefinition(type: .popupMenu, actionId: "sizeChanged")],
      actions: [
        ActionDefinition(
          id: "sizeChanged",
          cppTypeName: "SizeChanged",
          cppFields: [CppField(name: "size", cppType: "std::string")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<PopupMenuView>(findByActionId(content, \"sizeChanged\").get(), \"PopupMenu\")"))
    #expect(code.contains("v->onChange([&store](int, const std::string& size) { store.send(SizeChanged{size}); });"))
  }

  @Test func listSendsTheSelectedItem() {
    let p = project(
      views: [ViewDefinition(type: .list, actionId: "itemSelected")],
      actions: [
        ActionDefinition(
          id: "itemSelected",
          cppTypeName: "ItemSelected",
          cppFields: [CppField(name: "item", cppType: "std::string")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<ListViewImpl>(findByActionId(content, \"itemSelected\").get(), \"ListView\")"))
    #expect(code.contains("v->onSelection([&store](int, const std::string& item) { store.send(ItemSelected{item}); });"))
  }

  @Test func columnListSendsTheSelectedRowId() {
    let p = project(
      views: [ViewDefinition(type: .columnListView, actionId: "rowSelected")],
      actions: [
        ActionDefinition(
          id: "rowSelected",
          cppTypeName: "RowSelected",
          cppFields: [CppField(name: "row", cppType: "std::string")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<ColumnListViewImpl>(findByActionId(content, \"rowSelected\").get(), \"ColumnListView\")"))
    #expect(code.contains("v->onSelection([&store](const std::string& row) { store.send(RowSelected{row}); });"))
  }

  @Test func outlineViewSendsTheSelectedId() {
    let p = project(
      views: [ViewDefinition(type: .outlineView, actionId: "outlineSelected")],
      actions: [
        ActionDefinition(
          id: "outlineSelected",
          cppTypeName: "OutlineSelected",
          cppFields: [CppField(name: "id", cppType: "std::string")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<OutlineViewImpl>(findByActionId(content, \"outlineSelected\").get(), \"OutlineView\")"))
    #expect(code.contains("v->onSelection([&store](const std::string& id) { store.send(OutlineSelected{id}); });"))
  }

  @Test func tabViewSendsIndexAndTitle() {
    let p = project(
      views: [ViewDefinition(type: .tabView, actionId: "tabChanged")],
      actions: [
        ActionDefinition(
          id: "tabChanged",
          cppTypeName: "TabChanged",
          cppFields: [
            CppField(name: "index", cppType: "int"),
            CppField(name: "title", cppType: "std::string"),
          ]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<TabBarView>(findByActionId(content, \"tabChanged\").get(), \"TabBar\")"))
    #expect(code.contains("v->setOnTabChange([&store](int index, const std::string& title) {"))
    #expect(code.contains("TabChanged a;"))
    #expect(code.contains("a.index = index;"))
    #expect(code.contains("a.title = title;"))
    #expect(code.contains("store.send(a);"))
  }

  @Test func tabViewWithOnlyAnIntFieldSendsTheIndex() {
    let p = project(
      views: [ViewDefinition(type: .tabView, actionId: "tabMoved")],
      actions: [
        ActionDefinition(
          id: "tabMoved",
          cppTypeName: "TabMoved",
          cppFields: [CppField(name: "index", cppType: "int")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("v->setOnTabChange([&store](int index, const std::string&) { store.send(TabMoved{index}); });"))
  }

  @Test func datePickerSendsYearMonthDay() {
    let p = project(
      views: [ViewDefinition(type: .datePicker, actionId: "dateChanged")],
      actions: [
        ActionDefinition(
          id: "dateChanged",
          cppTypeName: "DateChanged",
          cppFields: [
            CppField(name: "year", cppType: "int"),
            CppField(name: "month", cppType: "int"),
            CppField(name: "day", cppType: "int"),
          ]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<DatePickerView>(findByActionId(content, \"dateChanged\").get(), \"DatePicker\")"))
    #expect(code.contains("v->setOnChange([&store](int year, int month, int day) {"))
    #expect(code.contains("DateChanged a;"))
    #expect(code.contains("a.year = year;"))
    #expect(code.contains("a.month = month;"))
    #expect(code.contains("a.day = day;"))
    #expect(code.contains("store.send(a);"))
  }

  @Test func datePickerWithUnnamedIntFieldsTakesTheFirstThree() {
    let p = project(
      views: [ViewDefinition(type: .datePicker, actionId: "datePicked")],
      actions: [
        ActionDefinition(
          id: "datePicked",
          cppTypeName: "DatePicked",
          cppFields: [
            CppField(name: "y", cppType: "int"),
            CppField(name: "m", cppType: "int"),
            CppField(name: "d", cppType: "int"),
          ]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("DatePicked a;"))
    #expect(code.contains("a.y = year;"))
    #expect(code.contains("a.m = month;"))
    #expect(code.contains("a.d = day;"))
  }

  @Test func datePickerWithTooFewIntFieldsIsATodo() {
    let p = project(
      views: [ViewDefinition(type: .datePicker, actionId: "dayPicked")],
      actions: [
        ActionDefinition(
          id: "dayPicked",
          cppTypeName: "DayPicked",
          cppFields: [CppField(name: "day", cppType: "int")]
        )
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("// TODO: DatePicker action DayPicked needs three int fields (year, month, day)"))
    #expect(!code.contains("v->setOnChange"))
  }

  @Test func anActionOnAnUnsupportedViewTypeIsATodo() {
    let p = project(
      views: [ViewDefinition(type: .progressBar, actionId: "bump")],
      actions: [ActionDefinition(id: "bump", cppTypeName: "Bump")]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("// Action Bump on unsupported view type progressBar"))
  }

  @Test func namespacedActionsGoThroughMakeAppAction() {
    let p = project(
      views: [
        ViewDefinition(type: .button, actionId: "noteSelected"),
        ViewDefinition(type: .textField, bindingId: "noteTitle"),
      ],
      bindings: [
        BindingDefinition(id: "noteTitle", type: .text, cppStateField: "title", changeActionId: "noteChanged")
      ],
      actions: [
        ActionDefinition(
          id: "noteSelected",
          cppTypeName: "NoteSelected",
          cppFields: [CppField(name: "id", cppType: "std::string")],
          reducerNamespace: "Notes"
        ),
        ActionDefinition(
          id: "noteChanged",
          cppTypeName: "NoteChanged",
          cppFields: [CppField(name: "title", cppType: "std::string")],
          reducerNamespace: "Notes"
        ),
      ]
    )
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("store.send(makeAppAction(Notes::NoteSelected{}));"))
    #expect(code.contains("v->onChange([&store](const std::string& title) { store.send(makeAppAction(Notes::NoteChanged{title})); });"))
  }
}
