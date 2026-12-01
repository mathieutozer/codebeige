# Interface Builder–style Connections Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire a Code Beige app together like Interface Builder: a Store object in the outline, Control-drag noodles from canvas controls to it, and a Connections inspector with plug circles. The generated C++ wiring makes every connection work, including several controls sending one action.

**Architecture:**
- **Plug table.** One table in `BeigeModels` says which plugs each view type has (Sends, Value, Edits send) and their C++ callback parameters. The generator and the UI both use it.
- **Connection logic.** Pure, tested functions on `BeigeFeature.State` read and mutate connections. Thin reducer cases call them.
- **Noodle.** An `NSDraggingSession` carries a connection payload from the canvas or from an inspector plug circle to Store rows in the `NSOutlineView`, while a transparent overlay window draws the line.

**Tech Stack:**
- Swift 6, The Composable Architecture, SwiftUI inspectors, AppKit canvas and outline, Swift Testing.
- Generated C++17 for the Classic SDK (Retro68).

**Spec:** `docs/superpowers/specs/2026-12-01-interface-builder-connections-design.md`

## Global Constraints

- **Generated C++** must compile with the Classic SDK (Retro68, C++17). It looks up views with the existing `View::viewId()`, which `ResourceView.cpp` sets from the view's `name`.
- **Backward compatibility.**
  - Older `.beige` files open unchanged, and new document fields only appear when used.
  - Keep emitting `findByActionId` and `findByBindingId`, because hand-written `main.cpp` files call them (Gallery's does).
- **Schema owner.** When the C++ scan found a schema (`state.discoveredCpp != nil`), the Store's state and actions are read-only. Connections can still be made and broken.
- **Rescans keep two-way bindings.** A C++ rescan must keep each binding's `changeActionId`, matched by `cppStateField`.
- **Return vs. edits.**
  - A text field's Sends fires on Return (`onSubmit`), and its Edits send fires on every edit (`onChange`).
  - A checkbox or text editor whose Value is two-way has its Sends disabled.
- **Unique names.** Names of connected views must be unique across the whole document. Adding or duplicating a view gives it a unique name, and connecting a view whose name is shared renames it.
- **No dead connections.** A connection the UI allows must generate working wiring, or be shown as **manual** (list, outline and column-list Value plugs). Incompatible targets don't highlight.
- **One editing surface.** The Connections inspector replaces the view inspector's Binding and Action pickers and the menu item's Action picker. Don't keep both.
- **Tests.** Run with `cd Package/BeigeKit && swift test --filter <Suite>`. Today 21 `ClassicRenderingTests` snapshot tests already fail, before any of this work, so ignore those.

## Review Focus

1. **Deleting a connected action or state field.** Every view, menu item and `changeActionId` that pointed at it is cleared; nothing is left dangling. Test: Task 4 `deletingAnActionDisconnectsEverySender`.
2. **Renaming a view so it shares a name with another connected view.** The issues list shows the duplicate-name error naming both views. Test: Task 3 `renamingAConnectedViewToATakenNameIsAnError`.
3. **Names that aren't C++ identifiers** ("Save File", "2go", "class", "") become valid, unique identifiers, and the scaffold still compiles. Test: Task 4 `declaredNamesBecomeValidUniqueIdentifiers`.
4. **A C++-owned schema.** Declaring, renaming or deleting in the Store changes nothing, but connecting still works. Test: Task 4 `aCppOwnedSchemaIsReadOnlyButConnectable`.
5. **One action, many senders**, a button and a menu item both sending `save`: every sender is wired. Test: Task 2 `manySendersShareOneAction`.

---

## File Structure

- Create `Package/BeigeKit/Sources/BeigeModels/Plugs.swift`: the plug table and action compatibility.
- Modify `Package/BeigeKit/Sources/CppGeneration/CppCodeGenerator.swift`: per-view wiring by name, `onSubmit`, use `Plugs`.
- Create `Package/BeigeKit/Sources/BeigeKit/Connections.swift`: connection types, queries and mutations on `BeigeFeature.State`.
- Modify `Package/BeigeKit/Sources/BeigeKit/BeigeFeature.swift`: reducer cases, `DocumentSelection` Store cases, unique names on add/duplicate, rescan keeps `changeActionId`.
- Modify `Package/BeigeKit/Sources/BeigeKit/ProjectIssues.swift`: lint changes.
- Modify `Package/BeigeKit/Sources/BeigeKit/DocumentOutlineSidebar.swift`: Store nodes, context menu, connection drops.
- Create `Package/BeigeKit/Sources/BeigeKit/ConnectionsInspector.swift`: the Connections section and the Store inspectors.
- Modify `Package/BeigeKit/Sources/BeigeKit/Inspectors.swift`: remove the pickers and route to the new inspectors.
- Create `Package/BeigeKit/Sources/ViewEditor/ConnectionDrag.swift`: payload, pasteboard type, plug circle view.
- Create `Package/BeigeKit/Sources/ViewEditor/NoodleOverlay.swift`: the overlay window that draws the noodle.
- Modify `Package/BeigeKit/Sources/ViewEditor/ClassicCanvasView.swift`: Control/right-drag starts a connection, and connection highlight.
- Tests:
  - Create `Tests/BeigeKitTests/PlugsTests.swift`, `ConnectionsTests.swift` and `ConnectionChoiceTests.swift`.
  - Extend `CppCodeGeneratorTests.swift` and `DocumentLintTests.swift`.

---

### Task 1: Plug table

**Files:**
- Create: `Package/BeigeKit/Sources/BeigeModels/Plugs.swift`
- Test: `Package/BeigeKit/Tests/BeigeKitTests/PlugsTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public enum PlugKind: String, Codable, CaseIterable, Sendable { case sends, value, editsSend }
  public struct PlugSpec: Equatable, Sendable {
    public let kind: PlugKind
    public let parameters: [CppField]        // SDK callback params, in order; [] for .value
    public let bindingTypes: Set<BindingDefinition.BindingType>  // .value only
    public let isManual: Bool                // generator emits a "wire by hand" comment
  }
  public enum Plugs {
    public static func plugs(for type: ViewType) -> [PlugSpec]
    public static let menuItem: [PlugSpec]   // [.sends, no parameters]
    public static func accepts(_ action: ActionDefinition, on plug: PlugSpec) -> Bool
  }
  ```

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct PlugsTests {
  @Test func aTextFieldHasSendsValueAndEditsSend() {
    let kinds = Plugs.plugs(for: .textField).map(\.kind)
    #expect(kinds == [.sends, .value, .editsSend])
    #expect(Plugs.plugs(for: .textField)[0].parameters == [CppField(name: "text", cppType: "std::string")])
  }
  @Test func aButtonOnlySends() {
    #expect(Plugs.plugs(for: .button).map(\.kind) == [.sends])
    #expect(Plugs.plugs(for: .button)[0].parameters.isEmpty)
  }
  @Test func aDatePickerSendsYearMonthDay() {
    #expect(Plugs.plugs(for: .datePicker)[0].parameters.map(\.name) == ["year", "month", "day"])
  }
  @Test func aTextLabelOnlyHasAValue() {
    #expect(Plugs.plugs(for: .text).map(\.kind) == [.value])
  }
  @Test func listValuesAreManual() {
    #expect(Plugs.plugs(for: .list).first { $0.kind == .value }?.isManual == true)
  }
  @Test func aPopupNeedsAStringField() {
    let popup = Plugs.plugs(for: .popupMenu)[0]
    #expect(!Plugs.accepts(ActionDefinition(id: "a", cppTypeName: "A"), on: popup))
    #expect(Plugs.accepts(ActionDefinition(id: "a", cppTypeName: "A", cppFields: [CppField(name: "t", cppType: "std::string")]), on: popup))
  }
  @Test func aButtonAcceptsAnyAction() {
    #expect(Plugs.accepts(ActionDefinition(id: "a", cppTypeName: "A"), on: Plugs.plugs(for: .button)[0]))
  }
}
```

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `cd Package/BeigeKit && swift test --filter PlugsTests`
Expected: FAIL to compile, because `Plugs` is not defined.

- [ ] **Step 3: Implement `Plugs` in `Plugs.swift`**

Build the table from today's `CppCodeGenerator.viewCallback(for:)` and `generateBindingWiring`.

Sends parameters, by view type:

| View type | Sends parameters |
|---|---|
| button | none |
| textField | `std::string text` (fires on Return) |
| checkbox | `bool checked` |
| textEditor | `std::string text` |
| popupMenu | `int index`, `std::string title` |
| list | `int index`, `std::string item` |
| columnListView | `std::string row` |
| outlineView | `std::string id` |
| tabView | `int index`, `std::string title` |
| datePicker | `int year`, `int month`, `int day` |

Value binding types: `text` → `[.text]`; textField and textEditor → `[.text]`; checkbox → `[.boolean]`. For list, columnListView and outlineView, use the binding types `generateBindingWiring` handles, with `isManual = true` wherever it emits a manual-wiring comment.

Edits send: textField, checkbox and textEditor only, with the same parameters as their Sends.

`accepts` must match exactly when the generator writes real code instead of a `// TODO`:
- a button or menu item accepts anything;
- a textField or textEditor needs a `std::string` field;
- a checkbox needs a `bool` field;
- a popup, list, column list or outline needs a `std::string` field;
- a tab bar needs an `int` or a `std::string` field;
- a date picker needs three `int` fields.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `cd Package/BeigeKit && swift test --filter PlugsTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Package/BeigeKit/Sources/BeigeModels/Plugs.swift Package/BeigeKit/Tests/BeigeKitTests/PlugsTests.swift
git commit -m "BeigeModels: plug table for connections"
```

---

### Task 2: Generator wires each connected view by name

**Files:**
- Modify: `Package/BeigeKit/Sources/CppGeneration/CppCodeGenerator.swift`: `generate(from:…)` wiring loop (around lines 60–150), `viewCallback(for:)`, `generateActionWiring`, `twoWayCallbackLine`, and `collectViewsWithActionId`/`collectViewsWithBindingId` (around lines 740–775).
- Test: `Package/BeigeKit/Tests/BeigeKitTests/CppCodeGeneratorTests.swift`
- Regenerate: `Samples/*/Generated/Wiring.cpp`

**Interfaces:**
- Consumes: `Plugs.accepts`, `PlugKind` (Task 1).
- Produces:
  - a generated helper `inline ViewPtr findByViewId(ViewPtr root, const std::string& id)`, the same shape as `findByActionId` but using `root->viewId()`;
  - every wiring block now starts `if (auto* v = viewAs<…>(findByViewId(content, "<view.name>").get(), "<Type>"))`.

- [ ] **Step 1: Write the failing tests** (add to `CppCodeGeneratorTests`)

```swift
@Test func manySendersShareOneAction() {
  // Two buttons named "Save" and "Save 2" plus a menu item, all sending "save".
  let cpp = CppCodeGenerator.generate(from: projectWithTwoSaveButtonsAndSaveMenuItem())
  #expect(cpp.contains(#"findByViewId(content, "Save").get(), "Button")"#))
  #expect(cpp.contains(#"findByViewId(content, "Save 2").get(), "Button")"#))
  #expect(cpp.contains(#"{"save", [&store]() { store.send(Save{}); }}"#))
}
@Test func aTextFieldSendsOnReturnAndEditsOnChange() {
  // Field "Name": actionId "submitName" (SubmitName{std::string text}),
  // binding "name" with changeActionId "nameChanged" (NameChanged{std::string text}).
  let cpp = CppCodeGenerator.generate(from: projectWithTwoWayTextFieldAndSubmit())
  #expect(cpp.contains("v->onSubmit([&store](const std::string& text) { store.send(SubmitName{text}); });"))
  #expect(cpp.contains("v->onChange([&store](const std::string& text) { store.send(NameChanged{text}); });"))
}
@Test func aTwoWayCheckboxIgnoresItsSends() {
  let cpp = CppCodeGenerator.generate(from: projectWithTwoWayCheckboxThatAlsoSends())
  #expect(cpp.components(separatedBy: "setOnChange").count == 2)  // exactly one handler
  #expect(cpp.contains("// Sends is covered by the binding's change action"))
}
@Test func theOldFindHelpersAreStillEmitted() {
  let cpp = CppCodeGenerator.generate(from: projectWithTwoSaveButtonsAndSaveMenuItem())
  #expect(cpp.contains("inline ViewPtr findByActionId("))
  #expect(cpp.contains("inline ViewPtr findByBindingId("))
  #expect(cpp.contains("inline ViewPtr findByViewId("))
}
@Test func everyAcceptedActionGeneratesRealWiring() {
  // For each ViewType and each action Plugs.accepts on its Sends plug:
  // generating a one-view project with that connection contains no "// TODO".
}
```

Write the three fixture builders in the test file. Update existing tests that assert `findByActionId(content, …)` inside `wireBindings` to the new `findByViewId(content, "<name>")` form.

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `cd Package/BeigeKit && swift test --filter CppCodeGeneratorTests`
Expected: FAIL. The new tests don't find `findByViewId` or `onSubmit`.

- [ ] **Step 3: Implement**

- Replace the two collect functions with `collectConnectedViews(from:) -> [ViewDefinition]`. It walks every window in document order and returns each view that has an `actionId` or a `bindingId`.
- Emit one block per view, all inside one `if (auto* v = …findByViewId…) { … }`:
  - the action wiring, if the view has an `actionId`;
  - the binding's initial set and subscribe;
  - the binding's change-action callback.
- For textField Sends, use `v->onSubmit` instead of `v->onChange`.
- For a checkbox or textEditor whose binding has a `changeActionId`, skip the Sends wiring and emit the comment `// <name>: Sends is covered by the binding's change action`.
- Keep `wireMenuBar` unchanged: it already allows one action per item.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `cd Package/BeigeKit && swift test --filter CppCodeGeneratorTests`
Expected: PASS

- [ ] **Step 5: Regenerate the samples and compile Gallery**

- Build Code Beige: `xcodebuild -workspace CodeBeige.xcworkspace -scheme CodeBeige -destination 'platform=macOS' build`.
- Open each `Samples/*/*.beige` in it. Opening writes `Generated/`.
- Run `Classic/bin/retro68.sh build Samples/Gallery`.

Expected: the build succeeds, and `git diff Samples/*/Generated/Wiring.cpp` shows only the `findByViewId` changes.

- [ ] **Step 6: Commit**

```bash
git add Package/BeigeKit/Sources/CppGeneration Package/BeigeKit/Tests/BeigeKitTests/CppCodeGeneratorTests.swift Samples/*/Generated/Wiring.cpp
git commit -m "Wiring finds each connected view by name; text fields send on Return"
```

---

### Task 3: Unique names, lint and rescan fixes

**Files:**
- Modify: `Package/BeigeKit/Sources/BeigeKit/BeigeFeature.swift`: `addRootView`, `insertChild`, `addPrototypeView`, `duplicateSelected`, `syncBindingsFromCpp`.
- Modify: `Package/BeigeKit/Sources/BeigeKit/TreeHelpers.swift`: add the name helper.
- Modify: `Package/BeigeKit/Sources/BeigeKit/ProjectIssues.swift`
- Test: `Package/BeigeKit/Tests/BeigeKitTests/DocumentLintTests.swift`, plus a new `@Suite struct ViewNamingTests` in the same folder.

**Interfaces:**
- Produces:
  - `func uniqueViewName(_ base: String, in windows: [WindowDefinition], prototypes: [ViewDefinition]) -> String`, which returns `base` if unused, else `"base 2"`, `"base 3"`, and so on;
  - `extension BeigeFeature.State { var allViewNames: [String] }`.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func addingTwoButtonsGivesUniqueNames()  // reduce .addRootView twice → "Button", "Button 2"
@Test func duplicatingAViewGivesItAUniqueName()  // .duplicateSelected on "Save" → "Save 2"
@Test func rescanKeepsChangeActionIds() {
  // state.bindings = [name: cppStateField "name", changeActionId "nameChanged"];
  // discoveredCpp has state field "name" → after .syncBindingsFromCpp,
  // state.bindings[0].changeActionId == "nameChanged"
}
// DocumentLintTests:
@Test func renamingAConnectedViewToATakenNameIsAnError() {
  // two connected views both named "Save" (one in each of two windows)
  // → issue .error "2 connected views are named 'Save'"
}
@Test func unconnectedDuplicateNamesAreFine()
@Test func manyViewsMaySendOneAction()  // no "views use action" warning any more
@Test func aTwoWayCheckboxThatAlsoSendsIsAWarning() {
  // → .warning "Sends never fires: its click already sends 'nameChanged'"
}
```

Drive the reducer tests with `BeigeFeature().reduce(into: &state, action:)`, ignoring the returned effect. If the effect type makes that awkward, use a `TestStore` with `exhaustivity = .off`.

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `cd Package/BeigeKit && swift test --filter "DocumentLintTests|ViewNamingTests"`
Expected: FAIL

- [ ] **Step 3: Implement**

- Name new and duplicated views (including the descendants a deep copy duplicates) with `uniqueViewName`.
- In `syncBindingsFromCpp`, copy `changeActionId` from the old binding that has the same `cppStateField`.
- In `ProjectIssues.documentIssues`:
  - remove both `reportDuplicates` calls;
  - add the duplicate-connected-name error (group "Views", detail = the name, target `.document(.app)`) and the two-way checkbox/text editor warning.
- Update the existing lint tests that pinned the removed duplicate-id warnings.

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `cd Package/BeigeKit && swift test --filter "DocumentLintTests|ViewNamingTests"`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git commit -am "Unique view names, rescans keep two-way bindings, lint for connected names"
```

---

### Task 4: Connection model and Store mutations

**Files:**
- Create: `Package/BeigeKit/Sources/BeigeKit/Connections.swift`
- Modify: `Package/BeigeKit/Sources/BeigeKit/BeigeFeature.swift`: `Action` cases and their reducer cases.
- Test: `Package/BeigeKit/Tests/BeigeKitTests/ConnectionsTests.swift`

**Interfaces:**
- Consumes: `Plugs` (Task 1), `uniqueViewName` (Task 3).
- Produces (in `Connections.swift`):
  ```swift
  enum ConnectionSource: Hashable, Sendable { case view(windowId: String, viewId: String); case menuItem(menuId: String, itemId: String) }
  enum ConnectionTarget: Hashable, Sendable { case action(id: String); case builtin(BuiltinAction); case stateField(bindingId: String) }
  enum SchemaOwner: Equatable { case document; case cpp(stateTypeName: String) }
  struct Connection: Equatable { let source: ConnectionSource; let plug: PlugKind; let target: ConnectionTarget?; let isManual: Bool; let isDisabled: Bool }
  extension BeigeFeature.State {
    var schemaOwner: SchemaOwner
    func plugs(of source: ConnectionSource) -> [PlugSpec]
    func connections(of source: ConnectionSource) -> [Connection]       // one per plug; target nil when empty
    func compatibleTargets(for source: ConnectionSource, plug: PlugKind) -> [ConnectionTarget]
    func referencingSources(of target: ConnectionTarget) -> [(source: ConnectionSource, plug: PlugKind)]
    mutating func connect(_ source: ConnectionSource, _ plug: PlugKind, to target: ConnectionTarget)
    mutating func connectTwoWay(_ source: ConnectionSource, bindingId: String)
    mutating func disconnect(_ source: ConnectionSource, _ plug: PlugKind)
    @discardableResult mutating func declareStateField(named: String, type: BindingDefinition.BindingType) -> String?
    @discardableResult mutating func declareAction(named: String, fields: [CppField]) -> String?
    @discardableResult mutating func newAction(for source: ConnectionSource, _ plug: PlugKind) -> String?
    mutating func renameAction(id: String, to name: String)
    mutating func renameStateField(id: String, to name: String)
    mutating func updateActionFields(id: String, fields: [CppField])
    mutating func updateStateFieldType(id: String, type: BindingDefinition.BindingType)
    mutating func deleteAction(id: String)
    mutating func deleteStateField(id: String)
  }
  ```
- `DocumentSelection` cases `.store`, `.storeGroup(StoreGroup)`, `.storeStateField(id: String)`, `.storeAction(id: String)` and `.storeBuiltin(BuiltinAction)`, with `enum StoreGroup: String, CaseIterable, Sendable { case state, actions, builtins }`. They are declared here so `newActionFromPlug` can select the new action. Task 5 gives them outline rows and inspectors; until then, any `switch` that must stay exhaustive handles them by showing nothing.
- `BeigeFeature.State.renamingStoreItem: Bool`. `newActionFromPlug` sets it; Task 5's outline starts an inline rename of the selected row when it's true, then clears it.
- New `BeigeFeature.Action` cases, each calling the matching mutation and then `.send(.projectDidChange)`:
  - `connect(ConnectionSource, PlugKind, ConnectionTarget)`, `connectTwoWay(ConnectionSource, bindingId: String)`, `disconnect(ConnectionSource, PlugKind)`;
  - `newActionFromPlug(ConnectionSource, PlugKind)`, which also sets `selection = .storeAction(id:)` and `state.renamingStoreItem = true`;
  - `declareStateField`, `declareAction` (default names "value" and "Action", type `.text`, no fields);
  - `renameAction(id:name:)`, `renameStateField(id:name:)`, `updateActionFields(id:fields:)`, `updateStateFieldType(id:type:)`, `deleteAction(id:)`, `deleteStateField(id:)`.
- Remove `updateActionId` and `updateBindingId` once nothing sends them. MCP tools edit views through `update_view`; check with `grep -rn "updateActionId\|updateBindingId" Package/BeigeKit/Sources`.

Where each connection is stored:

| Plug | Stored in |
|---|---|
| Sends | `view.actionId`, or the menu item's `actionId` in `state.menuEditor.menus` |
| Value | `view.bindingId` |
| Edits send | the bound binding's `changeActionId`, which is shared by every view bound to that field |

Built-in targets are stored as their raw value (`"quit"`). `connect` on a view whose name another view in the document already uses first renames it with `uniqueViewName`.

Naming rules: an action's `cppTypeName` is `SourceIdentifier.pascalCase(name)` and its `id` is that with the first letter lowercased; a state field's binding `id` and `cppStateField` are the lowerCamel form. Every result must be a valid C++ identifier: not empty, not starting with a digit, not a C++ keyword (prefix "A" or "a" when needed). It must also be unique among existing actions or state fields (suffix 2, 3, …).

`newAction` names the action `<ViewName><Event>`: Event is "Changed" for value-carrying controls and editsSend, otherwise "Clicked" for buttons and menu items and "Chosen" for the rest. Its fields are the plug's `parameters`, and it is connected.

`connectTwoWay` connects the Value, then reuses `<Field>Changed` or declares it with one field of the plug's parameter type, and sets `changeActionId`.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ConnectionsTests {
  @Test func connectingAButtonSetsItsActionId()
  @Test func connectingAMenuItemToQuitStoresTheBuiltin()   // menu item actionId == "quit"
  @Test func editsSendLivesOnTheBinding()                  // connect .editsSend → binding.changeActionId
  @Test func connectingRenamesAViewWhoseNameIsTaken()      // two "Button"s; connect second → "Button 2"
  @Test func compatibleTargetsFollowThePlugTable() {
    // popup Sends: only actions with a std::string field, plus both built-ins
    // textField Value: only .text state fields
  }
  @Test func aTwoWayCheckboxsSendsIsDisabled()             // connections(of:) marks .sends isDisabled
  @Test func newActionFromADatePickerHasYearMonthDay()     // fields == [int year, int month, int day], connected
  @Test func connectTwoWayCreatesFieldChanged()            // "NameChanged{std::string text}", changeActionId set
  @Test func declaredNamesBecomeValidUniqueIdentifiers() {
    // "Save File"→ SaveFile/saveFile; "2go" → A2go; "class" → AClass; "" → Action; second "Save File" → SaveFile2
  }
  @Test func renamingAnActionRemapsEverySender()           // views + menu items + changeActionId
  @Test func deletingAnActionDisconnectsEverySender()
  @Test func deletingAStateFieldUnbindsItsViews()
  @Test func aCppOwnedSchemaIsReadOnlyButConnectable() {
    // state.discoveredCpp = some result → declare/rename/delete leave actions & bindings unchanged;
    // connect still sets view.actionId
  }
  @Test func referencingSourcesListsViewsAndMenuItems()
}
```

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `cd Package/BeigeKit && swift test --filter ConnectionsTests`
Expected: FAIL to compile.

- [ ] **Step 3: Implement `Connections.swift` and the reducer cases**

- [ ] **Step 4: Run the tests to make sure they pass**

Run: `cd Package/BeigeKit && swift test --filter "ConnectionsTests|DocumentLintTests|CppCodeGeneratorTests"`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Package/BeigeKit/Sources/BeigeKit/Connections.swift Package/BeigeKit/Sources/BeigeKit/BeigeFeature.swift Package/BeigeKit/Tests/BeigeKitTests/ConnectionsTests.swift
git commit -m "Connections: connect, disconnect and declare state and actions"
```

---

### Task 5: Store in the outline and its inspectors

**Files:**
- Modify: `Package/BeigeKit/Sources/BeigeKit/BeigeFeature.swift` (`DocumentSelection`)
- Modify: `Package/BeigeKit/Sources/BeigeKit/DocumentOutlineSidebar.swift`: `OutlineItem`, `buildOutlineTree`, icons, context menus, rename, and `selectionToNodeId`.
- Create: `Package/BeigeKit/Sources/BeigeKit/ConnectionsInspector.swift`: `StoreInspector`, `StoreStateFieldInspector`, `StoreActionInspector` and `ReferencedBySection`.
- Modify: `Package/BeigeKit/Sources/BeigeKit/Inspectors.swift` (`InspectorPanel` routes the new selections)
- Test: extend `Package/BeigeKit/Tests/BeigeKitTests/OutlineCollapseMemoryTests.swift`, or a new `StoreOutlineTests` in the same folder.

**Interfaces:**
- Consumes: Task 4's mutations and actions, `referencingSources(of:)`, the `DocumentSelection` Store cases, `StoreGroup` and `renamingStoreItem`.
- Produces:
  - the matching `OutlineItem` cases `.store`, `.storeGroup(StoreGroup)`, `.storeStateField(BindingDefinition)`, `.storeAction(ActionDefinition)` and `.storeBuiltin(BuiltinAction)`, with ids `##store`, `##store.<group>`, `state:<id>`, `action:<id>` and `builtin:<raw>`;
  - `buildOutlineTree(…, bindings: [BindingDefinition] = [], actions: [ActionDefinition] = [], stateTypeName: String? = nil)`.

The Store node comes after API and before Icons, and only when `generatesResources` is true. Its title is "Store", with `stateTypeName` (e.g. `GalleryState`) as a secondary label. Its children are the State, Actions and Built-in groups, and Built-in always lists Quit and Close Window.

- [ ] **Step 1: Write the failing test**

```swift
@Test func theStoreListsStateActionsAndBuiltins() {
  let nodes = buildOutlineTree(from: [], bindings: [.init(id: "status", cppStateField: "statusText")],
                               actions: [.init(id: "save", cppTypeName: "Save")], stateTypeName: "GalleryState")
  let store = try #require(nodes.first { if case .store = $0.item { true } else { false } })
  #expect(store.children.map(\.item.id) == ["##store.state", "##store.actions", "##store.builtins"])
  #expect(store.children[2].children.count == 2)
}
```

- [ ] **Step 2: Run the test to make sure it fails**

Run: `cd Package/BeigeKit && swift test --filter StoreOutlineTests`
Expected: FAIL

- [ ] **Step 3: Implement**

- **Outline nodes and selection.** Add the outline nodes, update every exhaustive `switch` over `OutlineItem`, and replace Task 4's show-nothing `DocumentSelection` handling. The compiler lists them. Start an inline rename when `renamingStoreItem` is set.
- **Context menus.** "New State Field" on State and "New Action" on Actions send `declareStateField` / `declareAction`. "Delete" on a field or action sends the delete actions.
- **Renaming.** Inline rename on field and action rows uses the outline's existing inline editing and sends `renameStateField` / `renameAction`.
- **Read-only C++ schema.** When `schemaOwner` is `.cpp`, disable those menu items and the rename.
- **Inspectors** (sections, matching the existing `InspectorSection` style):
  - The Store shows the state type and either "Defined in this document" or "Defined in your C++ (`<StateType>`); edit it there".
  - A state field has Name (text), Type (picker over `BindingType.allCases`) and C++ field (read-only), then Referenced by.
  - An action has Name, C++ type (read-only), and a Fields list with + and − rows (name text field plus a type picker: `std::string`, `bool`, `int`, `float`), then Referenced by.
  - A built-in shows its description, then Referenced by.
  - Referenced by: one row per `referencingSources` result, showing the view or menu item name and the plug. Clicking a row selects that view or menu item.

- [ ] **Step 4: Run the tests and build**

Run: `cd Package/BeigeKit && swift test --filter StoreOutlineTests && cd ../.. && xcodebuild -workspace CodeBeige.xcworkspace -scheme CodeBeige -destination 'platform=macOS' build`
Expected: the tests pass and the build succeeds.

- [ ] **Step 5: Check it by hand in the app**

Open `Samples/Gallery/Gallery.beige`. The Store shows `statusText` and the four actions. Selecting `tabChanged` lists the tab bar under Referenced by. A new action named "Save File" shows up as `saveFile`, and `Generated/GalleryTCA.h` gains `struct SaveFile {};`.

- [ ] **Step 6: Commit**

```bash
git commit -am "Store object in the outline with state, actions and built-ins"
```

---

### Task 6: Connections inspector

**Files:**
- Modify: `Package/BeigeKit/Sources/BeigeKit/ConnectionsInspector.swift`: add `ConnectionsSection`.
- Create: `Package/BeigeKit/Sources/ViewEditor/ConnectionDrag.swift`: `ConnectionDragPayload`, `NSPasteboard.PasteboardType.codeBeigeConnection` and `PlugCircle`.
- Modify: `Package/BeigeKit/Sources/BeigeKit/Inspectors.swift`
  - Delete `connections(onBindingChanged:onActionChanged:)` and the menu item's Action picker. Drop the `onBindingChanged` and `onActionChanged` parameters from `ViewPropertyInspector`, and update its preview.
  - Show `ConnectionsSection` for `.view` and `.menuItem` selections.
- Modify: `Package/BeigeKit/Sources/BeigeKit/BeigeFeature.swift`: add `connectionHighlight`.
- Modify: `Package/BeigeKit/Sources/ViewEditor/ClassicCanvasView.swift`: add `highlightedViewId`.
- Test: `Package/BeigeKit/Tests/BeigeKitTests/ConnectionChoiceTests.swift`, for the menu-choice logic shared with Task 7.

**Interfaces:**
- Consumes: Task 4 (`connections(of:)`, `compatibleTargets`, `.connect`, `.disconnect`, `.newActionFromPlug`).
- Produces:
  ```swift
  // ViewEditor/ConnectionDrag.swift
  public struct ConnectionDragPayload: Codable, Equatable, Sendable {
    public var windowId: String?; public var viewId: String?
    public var menuId: String?; public var itemId: String?
    public var plug: PlugKind?          // nil = canvas drag; the drop target decides
  }
  extension NSPasteboard.PasteboardType { public static let codeBeigeConnection = Self("com.codebeige.connection") }
  public struct PlugCircle: NSViewRepresentable {   // filled when connected; drags a ConnectionDragPayload
    public init(isConnected: Bool, isManual: Bool, isDisabled: Bool, payload: ConnectionDragPayload)
  }
  // BeigeKit
  struct ConnectionChoice: Equatable { let title: String; let kind: Kind
    enum Kind: Equatable { case connect(ConnectionSource, PlugKind, ConnectionTarget)
                           case twoWay(ConnectionSource, bindingId: String)
                           case newAction(ConnectionSource, PlugKind) } }
  extension BeigeFeature.State {
    func connectionChoices(for payload: ConnectionDragPayload, droppedOn: DocumentSelection) -> [ConnectionChoice]
    var connectionHighlight: ConnectionHighlight?   // stored
  }
  struct ConnectionHighlight: Equatable { var viewId: String?; var outlineNodeId: String? }
  // Action
  case connectionHighlightChanged(ConnectionHighlight?)
  ```

`connectionChoices` rules (Task 7's drops use them too):
- Dropped on a state field or action row: offer only the choices for that target.
- A canvas payload (`plug == nil`): a state-field target means Value, and an action or built-in target means Sends.
- An editable control dropped on a state field, when the document owns the schema: offer `connect … value` ("Value ← name") and `twoWay` ("Value ↔ name (two-way)").
- Dropped on the Store or a group: offer every compatible target for every plug the payload allows, then "New Action…" (`newAction`) when the source has a Sends plug and the document owns the schema.
- An incompatible drop: return no choices.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ConnectionChoiceTests {
  @Test func aButtonDroppedOnAnActionRowConnectsSends()       // one choice, .connect(_, .sends, .action("save"))
  @Test func aTextFieldDroppedOnAStateRowOffersTwoWay()       // ["Value ← name", "Value ↔ name (two-way)"]
  @Test func droppingOnTheStoreListsCompatibleTargetsAndNewAction()  // last title "New Action…"
  @Test func anIncompatibleDropHasNoChoices()                 // checkbox onto a .text field → []
  @Test func aCppOwnedSchemaOffersNoNewActionOrTwoWay()
  @Test func aPlugCircleDragOnlyOffersItsPlug()               // payload.plug = .editsSend → only action targets
}
```

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `cd Package/BeigeKit && swift test --filter ConnectionChoiceTests`
Expected: FAIL

- [ ] **Step 3: Implement**

- **`connectionChoices` and `connectionHighlight`.**
- **`ConnectionsSection`.** One row per `connections(of:)` entry, laid out as plug label ("Sends", "Value", "Edits send") · `PlugCircle` · target name or "—" · ×, where × sends `.disconnect`.
  - Manual rows show a note: "Wired by hand: call the controller's bind in main.cpp".
  - Disabled rows are greyed, with the note "Its click already sends `<x>`".
  - Hovering a row sends `.connectionHighlightChanged`. The canvas strokes `highlightedViewId` in the selection blue (`NSColor.systemBlue`, 2 pt), and the outline tints the row for `outlineNodeId`.
- **Clicking an empty circle** (no drag) pops up the same `connectionChoices` menu, as if the drag had been dropped on the Store.
- **`PlugCircle`** is an `NSView` that starts an `NSDraggingSession` on `mouseDragged`, with the payload JSON-encoded under `.codeBeigeConnection`. The noodle drawing arrives in Task 7. Until then, the drag shows only the system drag image.

- [ ] **Step 4: Run the tests and build**

Run: `cd Package/BeigeKit && swift test --filter ConnectionChoiceTests && cd ../.. && xcodebuild -workspace CodeBeige.xcworkspace -scheme CodeBeige -destination 'platform=macOS' build`
Expected: the tests pass and the build succeeds.

- [ ] **Step 5: Check it by hand**

In Gallery, select the date picker: Sends shows `dateChanged` with a filled circle. × clears it, and the issues list does not complain. Clicking the empty circle and choosing `dateChanged` restores it. Hovering the row outlines the date picker on the canvas.

- [ ] **Step 6: Commit**

```bash
git commit -am "Connections inspector with plug circles replaces the binding and action pickers"
```

---

### Task 7: Noodles from the canvas and plug circles

**Files:**
- Create: `Package/BeigeKit/Sources/ViewEditor/NoodleOverlay.swift`
- Modify: `Package/BeigeKit/Sources/ViewEditor/ClassicCanvasView.swift`: `mouseDown`/`mouseDragged`, `rightMouseDown`/`rightMouseDragged`, `NSDraggingSource`, and a new `windowId` property on `ClassicCanvasView` and `ClassicCanvasNSView`.
- Modify: `Package/BeigeKit/Sources/ViewEditor/ConnectionDrag.swift` (`PlugCircle` uses the overlay)
- Modify: `Package/BeigeKit/Sources/BeigeKit/BeigeView.swift`: pass `windowId` to both `ClassicCanvasView(` call sites.
- Modify: `Package/BeigeKit/Sources/BeigeKit/DocumentOutlineSidebar.swift`
  - `registerForDraggedTypes([.string, .codeBeigeConnection])`.
  - `validateDrop` and `acceptDrop` handle `.codeBeigeConnection` on Store nodes.
  - A new closure `connectionChoices: (ConnectionDragPayload, DocumentSelection) -> [ConnectionChoice]` and an `onConnectionChoice: (ConnectionChoice) -> Void` callback.

**Interfaces:**
- Consumes: `ConnectionDragPayload`, `.codeBeigeConnection` and `connectionChoices` (Task 6), and the Task 4 actions.
- Produces:
  ```swift
  @MainActor public final class NoodleOverlay {
    public static let shared: NoodleOverlay
    public func begin(from screenPoint: NSPoint, over window: NSWindow)
    public func update(to screenPoint: NSPoint, highlighted: Bool)
    public func end()
  }
  ```

**Behaviour:**
- **Starting a drag.** A Control-drag or right-drag on a canvas view starts a dragging session with payload `{windowId, viewId, plug: nil}`. A plain click or drag still selects and moves as today. A drag on empty canvas does nothing.
- **The overlay.** It is a borderless, transparent, `ignoresMouseEvents` child window covering the document window. While dragging, it draws a 3 pt `NSColor.systemBlue` curve from the start point to the mouse, with a 5 pt filled circle at the start. The line is solid over a valid target and 50% alpha elsewhere. `draggingSession(_:movedTo:)` drives `update`, and `draggingSession(_:endedAt:operation:)` calls `end()`.
- **Over the outline.**
  - `validateDrop` returns `.link` only when `connectionChoices(payload, node.selection)` isn't empty, and retargets the drop onto the row itself with `setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)`.
  - On `acceptDrop`, one choice applies directly. Two or more pop up an `NSMenu` at the mouse with one item per choice, which sends `onConnectionChoice`.
  - `onConnectionChoice` maps `.connect` / `.twoWay` / `.newAction` to the Task 4 actions.

- [ ] **Step 1: Build**

Run: `xcodebuild -workspace CodeBeige.xcworkspace -scheme CodeBeige -destination 'platform=macOS' build`
Expected: BUILD SUCCEEDED. This task is UI-only, so its logic is already tested by Tasks 4 and 6.

- [ ] **Step 2: Check it by hand** (screenshot each)

1. In Gallery, Control-drag from the pop-up menu to the Store's `popupChosen` row. A blue noodle follows the mouse, the row highlights, and the drop connects it (the Connections inspector shows `popupChosen`).
2. Control-drag from the Push Button onto the Store row itself. A menu lists the compatible actions, Quit, Close Window and "New Action…". Choose "New Action…": `pushButtonClicked` appears selected, ready to rename, and `GalleryTCA.h` gains it.
3. Drag the text field onto a new `name` state field. The menu offers one-way and two-way. Choose two-way: `NameChanged` exists, and Edits send shows it.
4. Drag from the checkbox's Value circle in the inspector to a `.text` field. The row doesn't highlight, and the drop is refused.
5. Plain drags still move the window and resize it from the corner.

- [ ] **Step 3: Compile what the noodles made**

Run `Classic/bin/retro68.sh build Samples/Gallery`, then run Gallery from Code Beige. The pop-up and Push Button connections update the status line once you add `ON(...)` cases to `GalleryReducer.h` for the new actions. Revert those sample edits afterwards (`git checkout Samples/Gallery`) unless they're kept on purpose.

- [ ] **Step 4: Commit**

```bash
git commit -am "Noodles: Control-drag from the canvas or a plug circle to the Store"
```

---

### Task 8: Documentation and agent reference

**Files:**
- Modify: `Package/BeigeKit/CLAUDE.md`:
  - "C++ Generation": wiring by view name, connected names unique, text fields send on Return;
  - add a "Connections" section on the Store, noodles and the inspector, plus the schema-owner rule;
  - remove "Data binding follow-ups" items this finishes, if any.
- Modify: `Package/BeigeKit/Sources/BeigeKit/MCP/MCPReference.swift`: the actions/bindings paragraph.
  - Several views may share an action id.
  - Connected views need unique names.
  - A text field's action fires on Return, and `changeActionId` fires on each edit.

- [ ] **Step 1: Update both files**

- [ ] **Step 2: Run the whole suite and build**

Run: `cd Package/BeigeKit && swift test 2>&1 | grep -E "Test run with|Executed"`
Expected: Swift Testing passes. The XCTest failures are only the 21 known `ClassicRenderingTests` snapshots.

- [ ] **Step 3: Commit**

```bash
git commit -am "Docs: connections, wiring by name, Return for text fields"
```
