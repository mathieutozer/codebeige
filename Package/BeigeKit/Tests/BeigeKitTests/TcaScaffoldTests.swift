import BeigeModels
import CppGeneration
import Foundation
import Testing

/// The TCA scaffold: document -> C++ state/action skeleton.
///
/// The acceptance property is the round-trip: `CppSourceParser.parse` on
/// the generated header must discover the same state fields and action
/// names the document declares, so discovery is idempotent on the scaffold.
@Suite struct TcaScaffoldTests {
  /// A project that exercises every binding type and both plain and
  /// namespaced actions.
  private var project: BeigeProject {
    var p = BeigeProject(
      appInfo: AppInfo(name: "Gallery"),
      bindings: [
        BindingDefinition(id: "status", type: .text, cppStateField: "statusText"),
        BindingDefinition(id: "count", type: .integer, cppStateField: "count"),
        BindingDefinition(id: "flag", type: .boolean, cppStateField: "flag"),
        BindingDefinition(id: "ratio", type: .float, cppStateField: "ratio"),
        BindingDefinition(id: "items", type: .list, cppStateField: "items"),
      ],
      actions: [
        ActionDefinition(
          id: "notesChanged",
          cppTypeName: "NotesChanged",
          cppFields: [CppField(name: "text", cppType: "std::string")]
        ),
        ActionDefinition(
          id: "tabChanged",
          cppTypeName: "TabChanged",
          cppFields: [
            CppField(name: "index", cppType: "int"),
            CppField(name: "title", cppType: "std::string"),
          ]
        ),
        ActionDefinition(id: "quitNote", cppTypeName: "Quit"),
        ActionDefinition(
          id: "listSelected",
          cppTypeName: "Selected",
          cppFields: [CppField(name: "id", cppType: "std::string")],
          reducerNamespace: "Lists"
        ),
      ]
    )
    p.windows = [.defaultWindow()]
    return p
  }

  @Test func noBindingsNoActionsMeansNoScaffold() {
    #expect(TcaScaffoldGenerator.generate(from: BeigeProject(appInfo: AppInfo(name: "X"))) == nil)
  }

  @Test func actionsAloneStillScaffoldAState() throws {
    var p = BeigeProject(appInfo: AppInfo(name: "X"))
    p.actions = [ActionDefinition(id: "a", cppTypeName: "A")]
    let scaffold = try #require(TcaScaffoldGenerator.generate(from: p))
    #expect(scaffold.contains("struct XState {"))
    #expect(scaffold.contains("struct A {"))
    #expect(scaffold.contains("using XAction = std::variant<A>;"))
  }

  @Test func scaffoldHasTheStateFieldsAndActionStructs() throws {
    let scaffold = try #require(TcaScaffoldGenerator.generate(from: project))
    #expect(scaffold.contains("struct GalleryState {"))
    #expect(scaffold.contains("std::string statusText;"))
    #expect(scaffold.contains("int count = 0;"))
    #expect(scaffold.contains("bool flag = false;"))
    #expect(scaffold.contains("float ratio = 0.0f;"))
    #expect(scaffold.contains("std::vector<std::string> items;"))
    #expect(scaffold.contains("the element type is a guess"))
    #expect(scaffold.contains("struct NotesChanged {"))
    #expect(scaffold.contains("struct TabChanged {"))
    #expect(scaffold.contains("struct Quit {"))
    #expect(scaffold.contains("using GalleryAction = std::variant<NotesChanged, TabChanged, Quit, Lists::ListsAction>;"))
    #expect(scaffold.contains("namespace Lists {"))
    #expect(scaffold.contains("using ListsAction = std::variant<Selected>;"))
    #expect(scaffold.contains("inline GalleryAction makeAppAction(Lists::Selected child) {"))
    #expect(TcaScaffoldGenerator.fileName(for: "Gallery") == "GalleryTCA.h")
  }

  @Test func theScaffoldHasNoReducerOrTodoContent() throws {
    // The scaffold is schema only: fully regenerable from the document,
    // so it carries no reducer block and no TODOs — the behavior is
    // hand-written app code next to main.cpp (GalleryReducer.h in the
    // Gallery sample).
    let scaffold = try #require(TcaScaffoldGenerator.generate(from: project))
    #expect(!scaffold.contains("TODO"))
    #expect(!scaffold.contains("REDUCE"))
    #expect(!scaffold.contains("TCA::Effect"))

    // The degenerate scaffolds (no bindings, actions without C++ types,
    // or bindings with no actions) are TODO-free too.
    var noTypes = BeigeProject(appInfo: AppInfo(name: "X"))
    noTypes.actions = [ActionDefinition(id: "a")]
    let noTypesScaffold = try #require(TcaScaffoldGenerator.generate(from: noTypes))
    #expect(!noTypesScaffold.contains("TODO"))
    #expect(!noTypesScaffold.contains("REDUCE"))
    var noActions = BeigeProject(appInfo: AppInfo(name: "X"))
    noActions.bindings = [BindingDefinition(id: "status", type: .text, cppStateField: "statusText")]
    let noActionsScaffold = try #require(TcaScaffoldGenerator.generate(from: noActions))
    #expect(!noActionsScaffold.contains("TODO"))
    #expect(!noActionsScaffold.contains("REDUCE"))
  }

  @Test func theScaffoldReParsesToTheSameStateAndActions() throws {
    let scaffold = try #require(TcaScaffoldGenerator.generate(from: project))
    let parsed = CppSourceParser.parse(scaffold)

    #expect(parsed.stateTypeName == "GalleryState")
    #expect(parsed.actionVariantName == "GalleryAction")

    // The same state fields, name and C++ type.
    let fields = Dictionary(
      parsed.stateFields.map { ($0.name, $0.cppType) },
      uniquingKeysWith: { first, _ in first }
    )
    #expect(
      fields == [
        "statusText": "std::string",
        "count": "int",
        "flag": "bool",
        "ratio": "float",
        "items": "std::vector<std::string>",
      ]
    )
    // The binding types come back mapped the same way the parser maps C++ types.
    let bindingTypes = Dictionary(
      parsed.stateFields.map { ($0.name, $0.bindingType) },
      uniquingKeysWith: { first, _ in first }
    )
    #expect(bindingTypes["statusText"] == .text)
    #expect(bindingTypes["count"] == .integer)
    #expect(bindingTypes["flag"] == .boolean)
    #expect(bindingTypes["ratio"] == .float)
    #expect(bindingTypes["items"] == .list)

    // The same actions, names, fields and namespaces (as "ns:Name").
    let actions = Dictionary(
      parsed.actions.map { action in
        (
          action.name,
          action.fields.map { field in "\(field.name):\(field.cppType)" }
            + (action.namespace.map { ["ns:\($0)"] } ?? [])
        )
      },
      uniquingKeysWith: { first, _ in first }
    )
    #expect(
      actions == [
        "NotesChanged": ["text:std::string"],
        "TabChanged": ["index:int", "title:std::string"],
        "Quit": [],
        "Selected": ["id:std::string", "ns:Lists"],
      ]
    )
  }
}
