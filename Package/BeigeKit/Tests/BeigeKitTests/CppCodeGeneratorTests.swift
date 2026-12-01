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
        ViewDefinition(type: .button, name: "Quit", actionId: "quit"),
        ViewDefinition(type: .button, name: "Close", actionId: "closeWindow"),
      ]
    )
    // Even a project action named "quit" loses to the built-in.
    p.actions = [ActionDefinition(id: "quit", cppTypeName: "AppQuit")]
    let code = CppCodeGenerator.generate(from: p)
    #expect(code.contains("viewAs<ButtonView>(findByViewId(content, \"Quit\").get(), \"Button\")"))
    #expect(code.contains("v->setAction([]() { ClassicUI::quit(); });"))
    #expect(code.contains("viewAs<ButtonView>(findByViewId(content, \"Close\").get(), \"Button\")"))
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
    #expect(code.contains("v->onSubmit([](const std::string&) { ClassicUI::quit(); });"))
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
    #expect(code.contains("viewAs<PopupMenuView>(findByViewId(content, \"Popup Menu\").get(), \"PopupMenu\")"))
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
    #expect(code.contains("viewAs<ListViewImpl>(findByViewId(content, \"List\").get(), \"ListView\")"))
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
    #expect(code.contains("viewAs<ColumnListViewImpl>(findByViewId(content, \"Column List View\").get(), \"ColumnListView\")"))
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
    #expect(code.contains("viewAs<OutlineViewImpl>(findByViewId(content, \"Outline View\").get(), \"OutlineView\")"))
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
    #expect(code.contains("viewAs<TabBarView>(findByViewId(content, \"Tab Bar\").get(), \"TabBar\")"))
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
    #expect(code.contains("viewAs<DatePickerView>(findByViewId(content, \"Date Picker\").get(), \"DatePicker\")"))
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

  // MARK: - Wiring by view name

  private func projectWithTwoSaveButtonsAndSaveMenuItem() -> BeigeProject {
    project(
      views: [
        ViewDefinition(type: .button, name: "Save", actionId: "save"),
        ViewDefinition(type: .button, name: "Save 2", actionId: "save"),
      ],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")],
      menus: [MenuDefinition(title: "File", items: [MenuItem(title: "Save", shortcut: "S", actionId: "save")])]
    )
  }

  private func projectWithTwoWayTextFieldAndSubmit() -> BeigeProject {
    project(
      views: [ViewDefinition(type: .textField, name: "Name", bindingId: "name", actionId: "submitName")],
      bindings: [BindingDefinition(id: "name", type: .text, cppStateField: "name", changeActionId: "nameChanged")],
      actions: [
        ActionDefinition(id: "submitName", cppTypeName: "SubmitName", cppFields: [CppField(name: "text", cppType: "std::string")]),
        ActionDefinition(id: "nameChanged", cppTypeName: "NameChanged", cppFields: [CppField(name: "text", cppType: "std::string")]),
      ]
    )
  }

  private func projectWithTwoWayCheckboxThatAlsoSends() -> BeigeProject {
    project(
      views: [ViewDefinition(type: .checkbox, name: "Enabled", bindingId: "enabled", actionId: "toggled")],
      bindings: [BindingDefinition(id: "enabled", type: .boolean, cppStateField: "enabled", changeActionId: "enabledChanged")],
      actions: [
        ActionDefinition(id: "toggled", cppTypeName: "Toggled", cppFields: [CppField(name: "on", cppType: "bool")]),
        ActionDefinition(id: "enabledChanged", cppTypeName: "EnabledChanged", cppFields: [CppField(name: "on", cppType: "bool")]),
      ]
    )
  }

  @Test func manySendersShareOneAction() {
    let cpp = CppCodeGenerator.generate(from: projectWithTwoSaveButtonsAndSaveMenuItem())
    #expect(cpp.contains(#"viewAs<ButtonView>(findByViewId(content, "Save").get(), "Button")"#))
    #expect(cpp.contains(#"viewAs<ButtonView>(findByViewId(content, "Save 2").get(), "Button")"#))
    #expect(cpp.contains(#"{"save", [&store]() { store.send(Save{}); }}"#))
  }

  @Test func aTextFieldSendsOnReturnAndEditsOnChange() {
    let cpp = CppCodeGenerator.generate(from: projectWithTwoWayTextFieldAndSubmit())
    #expect(cpp.contains("v->onSubmit([&store](const std::string& text) { store.send(SubmitName{text}); });"))
    #expect(cpp.contains("v->onChange([&store](const std::string& text) { store.send(NameChanged{text}); });"))
  }

  @Test func aTwoWayCheckboxIgnoresItsSends() {
    let cpp = CppCodeGenerator.generate(from: projectWithTwoWayCheckboxThatAlsoSends())
    #expect(cpp.components(separatedBy: "setOnChange").count == 2)  // exactly one handler
    #expect(cpp.contains("// Enabled: Sends is covered by the binding's change action"))
    #expect(!cpp.contains("Toggled{"))
  }

  @Test func theOldFindHelpersAreStillEmitted() {
    let cpp = CppCodeGenerator.generate(from: projectWithTwoSaveButtonsAndSaveMenuItem())
    #expect(cpp.contains("inline ViewPtr findByActionId("))
    #expect(cpp.contains("inline ViewPtr findByBindingId("))
    #expect(cpp.contains("inline ViewPtr findByViewId(ViewPtr root, const std::string& id) {"))
    #expect(cpp.contains("if (root->viewId() == id) return root;"))
  }

  @Test func aViewNameIsEscapedInItsLookup() {
    let p = project(
      views: [ViewDefinition(type: .button, name: #"Say "hi"\"#, actionId: "save")],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains(#"findByViewId(content, "Say \"hi\"\\")"#))
  }

  @Test func everyAcceptedActionGeneratesRealWiring() {
    let candidates: [ActionDefinition] = [
      ActionDefinition(id: "plain", cppTypeName: "Plain"),
      ActionDefinition(id: "text", cppTypeName: "Text", cppFields: [CppField(name: "text", cppType: "std::string")]),
      ActionDefinition(id: "flag", cppTypeName: "Flag", cppFields: [CppField(name: "on", cppType: "bool")]),
      ActionDefinition(id: "index", cppTypeName: "Index", cppFields: [CppField(name: "index", cppType: "int")]),
      ActionDefinition(
        id: "date", cppTypeName: "Date",
        cppFields: [CppField(name: "year", cppType: "int"), CppField(name: "month", cppType: "int"), CppField(name: "day", cppType: "int")]),
    ]
    for type in ViewType.allCases {
      guard let sends = Plugs.plugs(for: type).first(where: { $0.kind == .sends }) else { continue }
      for action in candidates where Plugs.accepts(action, on: sends) {
        let p = project(views: [ViewDefinition(type: type, name: "V", actionId: action.id)], actions: [action])
        let cpp = CppCodeGenerator.generate(from: p)
        #expect(!cpp.contains("// TODO"), "\(type.rawValue) sending \(action.cppTypeName)")
        #expect(!cpp.contains("unsupported view type"), "\(type.rawValue) sending \(action.cppTypeName)")
      }
    }
  }

  // MARK: - Payloads filled by name (review C1)

  @Test func aPopupsNewActionFillsIndexAndTitleByName() {
    let p = project(
      views: [ViewDefinition(type: .popupMenu, name: "Size", actionId: "sizeChosen")],
      actions: [
        ActionDefinition(
          id: "sizeChosen", cppTypeName: "SizeChosen",
          cppFields: Plugs.plugs(for: .popupMenu)[0].parameters)
      ]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains("v->onChange([&store](int index, const std::string& title) {"))
    #expect(cpp.contains("SizeChosen a{};"))
    #expect(cpp.contains("a.index = index;"))
    #expect(cpp.contains("a.title = title;"))
    #expect(!cpp.contains("SizeChosen{title}"))
  }

  @Test func aListsNewActionFillsIndexAndItemByName() {
    let p = project(
      views: [ViewDefinition(type: .list, name: "Notes", actionId: "noteChosen")],
      actions: [
        ActionDefinition(id: "noteChosen", cppTypeName: "NoteChosen", cppFields: Plugs.plugs(for: .list)[0].parameters)
      ]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains("a.index = index;"))
    #expect(cpp.contains("a.item = item;"))
  }

  @Test func aStringFieldAfterAnIntIsFilledByName() {
    let p = project(
      views: [ViewDefinition(type: .textField, name: "Name", actionId: "rename")],
      actions: [
        ActionDefinition(
          id: "rename", cppTypeName: "Rename",
          cppFields: [CppField(name: "count", cppType: "int"), CppField(name: "text", cppType: "std::string")])
      ]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains("v->onSubmit([&store](const std::string& text) {"))
    #expect(cpp.contains("a.text = text;"))
    #expect(!cpp.contains("Rename{text}"))
  }

  @Test func aChangeActionWithTheValueSecondIsFilledByName() {
    let p = project(
      views: [ViewDefinition(type: .checkbox, name: "On", bindingId: "on")],
      bindings: [BindingDefinition(id: "on", type: .boolean, cppStateField: "on", changeActionId: "toggled")],
      actions: [
        ActionDefinition(
          id: "toggled", cppTypeName: "Toggled",
          cppFields: [CppField(name: "row", cppType: "int"), CppField(name: "on", cppType: "bool")],
          reducerNamespace: "Prefs")
      ]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains("v->setOnChange([&store](bool checked) {"))
    #expect(cpp.contains("Prefs::Toggled a{};"))
    #expect(cpp.contains("a.on = checked;"))
    #expect(cpp.contains("store.send(makeAppAction(a));"))
  }

  // MARK: - View names as the Mac reads them (review I2)

  @Test func aViewNameIsLookedUpInMacRoman() {
    let p = project(
      views: [ViewDefinition(type: .button, name: "Café", actionId: "save")],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")]
    )
    // é is 0x8E in Mac OS Roman, as the CUIv resource stores the name.
    #expect(CppCodeGenerator.generate(from: p).contains(#"findByViewId(content, "Caf\216")"#))
  }

  @Test func aLongViewNameIsCutWhereTheResourceCutsIt() {
    let name = String(repeating: "x", count: 300)
    let p = project(
      views: [ViewDefinition(type: .button, name: name, actionId: "save")],
      actions: [ActionDefinition(id: "save", cppTypeName: "Save")]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains("findByViewId(content, \"\(String(repeating: "x", count: 255))\")"))
  }

  // MARK: - Older documents with shared names (review I3)

  @Test func sharedNamesFallBackToTheirUniqueIds() {
    // Before unique names, every new button was "Button".
    let p = project(
      views: [
        ViewDefinition(type: .button, name: "Button", actionId: "go"),
        ViewDefinition(type: .button, name: "Button", actionId: "stop"),
        ViewDefinition(type: .text, name: "Text", bindingId: "status"),
        ViewDefinition(type: .text, name: "Text"),
      ],
      bindings: [BindingDefinition(id: "status", type: .text, cppStateField: "status")],
      actions: [ActionDefinition(id: "go", cppTypeName: "Go"), ActionDefinition(id: "stop", cppTypeName: "Stop")]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains(#"viewAs<ButtonView>(findByActionId(content, "go").get(), "Button")"#))
    #expect(cpp.contains(#"viewAs<ButtonView>(findByActionId(content, "stop").get(), "Button")"#))
    #expect(cpp.contains(#"viewAs<TextView>(findByBindingId(content, "status").get(), "Text")"#))
    #expect(!cpp.contains(#"findByViewId(content, "Button")"#))
  }

  @Test func aSharedNameWithASharedIdStaysOnTheName() {
    let p = project(
      views: [
        ViewDefinition(type: .button, name: "Button", actionId: "go"),
        ViewDefinition(type: .button, name: "Button", actionId: "go"),
      ],
      actions: [ActionDefinition(id: "go", cppTypeName: "Go")]
    )
    let cpp = CppCodeGenerator.generate(from: p)
    #expect(cpp.contains("// Button: its name isn't unique; rename it (see the issues list)"))
  }
}
