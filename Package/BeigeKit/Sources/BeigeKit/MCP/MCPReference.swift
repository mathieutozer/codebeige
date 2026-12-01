import BeigeModels
import Foundation

/// Guidance the MCP server hands to agents.
enum MCPReference {
  static let instructions = """
    \(AppBrand.name) builds Classic Mac OS apps (System 7 – Mac OS 9) in C++ with Retro68. A project is a .beige \
    JSON document (menus, windows and their view trees, actions, bindings) plus main.cpp. \(AppBrand.name) turns the \
    document into Mac resources and C++ wiring, builds with Retro68, and runs the app in an emulator. \
    Call codebeige_status first; it lists open projects and the workflow.

    Classic Mac rules for app code (get_source_context lists GOTCHAS.md, with the reasons):
    \(classicRules.map { "- " + $0 }.joined(separator: "\n"))
    """

  /// The gotchas that bite app code, short enough to send every agent.
  static let classicRules = [
    "Call MaxApplZone() before anything allocates.",
    "Don't give std::vector members brace-initialized defaults; fill them in code. The app hangs at launch.",
    "Find views with ClassicUI::FindView or viewAs, never dynamic_cast: the SDK builds without RTTI, which keeps apps about 18 KB smaller.",
    "Don't include <iostream> (it hangs the app at launch) or format with vsnprintf (it can crash); snprintf into a buffer instead.",
    "Text is Mac OS Roman and TextEdit breaks lines at \\r: convert \\n before showing text (JSON::parse already converts encoding).",
    "Networking blocks the app until a response arrives. Keep requests short, and poll for slow work instead of waiting.",
    "Keep main.cpp small; put new logic in other .cpp files. Code added to a large translation unit can hang the 68k app.",
    "If the build reports a 68k binary error, fix it before running: the app will hang.",
  ]

  static let workflow = [
    "0. To start from a sample app: list_samples, open_sample, then run.",
    "1. codebeige_status, then create_project or open_project.",
    "2. get_reference for the document model. Build the UI with add_window / add_view / update_view (or update_project for big changes); show_in_editor shows the user what you made. You may also edit the .beige file directly: \(AppBrand.name) reloads it live.",
    "3. get_source_context for main.cpp, the generated wiring and the ClassicUI headers and docs (read CLASSICUI.md). Edit main.cpp and other sources with your own file tools; \(AppBrand.name) rescans main.cpp automatically. Never edit Generated/.",
    "4. Optional data: graphql_configure → graphql_fetch_schema → graphql_execute to explore → graphql_save_operation → graphql_codegen. Each operation becomes Generated::Operations::<Name> with typed Variables, a typed Data (nested structs and fragment types), send(variables, completionAction) and read(cache, variables), which reads what it returned back from the cache, in order. Mark a string field @utf8 to keep it UTF-8 (for emoji). To show the last session's data at launch, save cache.toJSON() with Preferences::writeFile(\"Cache\", …) and load it with cache.loadJSON(Preferences::readFile(\"Cache\")).",
    "5. build and fix the reported errors until it succeeds, then run. The document's \"sdk\" pins the Classic SDK version it builds with; keep it unless you're moving the project to a newer SDK (Project › General › Classic SDK).",
    "6. emulator_screenshot to see the app; emulator_click / emulator_type / emulator_key to use it. Coordinates are screenshot pixels.",
  ]

  static let resourceIDs = [
    "MBAR 128 lists every menu.",
    "MENU 128, 129, … in menu order (the Apple menu is first, 128).",
    "Window N (0-based, in document order) becomes CUIw 128+N (window) and CUIv 128+N (its view tree). Load the tree with ClassicUI::LoadViewFromResource(128 + N). A window with several root views gets an implicit VStack.",
    "SIZE -1 comes from appInfo (memory sizes).",
  ]

  static var documentModel: String {
    let types = ViewType.allCases
      .map { "- \($0.rawValue): \($0.description)\($0.isContainer ? " — container, has children" : "")" }
      .joined(separator: "\n")
    let cases = { (values: [String]) in values.joined(separator: ", ") }

    return """
      # .beige document model

      Top level: version, appInfo, menus, windows, actions, bindings, prototypeViews (optional), graphql (optional), buildSettings (optional), packages (optional), libraries (optional).
      Every window, view, menu and menu item has a string `id`; omit it when adding things and one is generated.

      ## appInfo
      name, creator (4 characters), preferredMemory and minimumMemory (bytes).

      ## buildSettings
      How a Classic SDK project compiles; the SDK's CMake reads it at configure time. Omitted keys use defaults.
      { optimization: { debug?, release? } ("O0" | "O1" | "O2" | "O3" | "Os"; default: Debug unset, Release "Os"),
        cppExceptions: Bool (default true), cppRuntimeTypes: Bool (default true),
        debugLogging: { debug?: Bool, release?: Bool } (default false), checkLaunchLimits: Bool (default true) }
      Use get_build_settings / set_build_settings to read and change them with descriptions.

      ## packages
      Other people's Classic code: [{ name, url, revision (full commit hash), recipe?, products: ["Owner::Target"] }].
      The SDK fetches each into ~/\(AppFolders.workspaceName)/packages and links its products. Use list_packages / add_package.

      ## libraries
      Classic SDK libraries the app links, by name: ["AsyncGraphQL", "Emoji", "Preferences"] links ClassicSDK::AsyncGraphQL and so on.
      - AsyncGraphQL: GraphQL requests on a worker thread (AsyncGraphQLClient). Needed to send generated Operations.
      - Emoji: emoji icons from the Classic Emoji extension (ClassicEmoji.h).
      - Preferences: settings in "<app> Prefs" in the Preferences folder (Preferences.h).
      - Threading: Thread Manager threads (Thread.h); AsyncGraphQL includes it.

      ## Windows
      { id, title, width, height, views: [View] }

      ## Views
      { id, type, name, layout, properties, bindingId?, actionId?, children: [View] }
      `name` is for the outline; `bindingId` / `actionId` refer to a binding or action by id.

      ### Types
      \(types)

      ### properties (set only what applies to the type)
      - title: text of labels, buttons, checkboxes, radio buttons
      - bold, fontSize: text style
      - isDefault: default button (thick outline, Return activates it); buttonStyle: \(cases(ClassicButtonStyle.allCases.map(\.rawValue)))
      - isChecked: checkbox / radio state
      - placeholder: text field placeholder
      - progress (0–1), isIndeterminate: progress bar
      - options: [String] for popup menus
      - groupTitle: group box title
      - spacing: points between children of a stack
      - readOnly: text editor; showsBorder; isFocused
      - rowHeight, indentWidth: outline view
      - columns, selectionMode (0 none, 1 single, 2 multiple), isHierarchical, showsHeaders: column list view.
        A column is { id, title, width, alignment (0 left, 1 center, 2 right), cellType (\(cases(CellType.allCases.map(\.rawValue)))), isEditable, sampleText, prototypeViewId?, flexGrow? }

      ### layout (flexbox, via Yoga; every field optional)
      - flexDirection: \(cases(YogaLayout.FlexDirection.allCases.map(\.rawValue))) (stacks set this by their type)
      - justifyContent: \(cases(YogaLayout.JustifyContent.allCases.map(\.rawValue)))
      - alignItems: \(cases(YogaLayout.AlignItems.allCases.map(\.rawValue)))
      - alignSelf: \(cases(YogaLayout.AlignSelf.allCases.map(\.rawValue)))
      - flexGrow, flexShrink: numbers
      - width, height, minWidth, minHeight, maxWidth, maxHeight
      - marginTop/Bottom/Left/Right, paddingTop/Bottom/Left/Right
      - gap: number (points between children; defaults to the stack's spacing)
      - positionType: \(cases(YogaLayout.PositionType.allCases.map(\.rawValue))), with positionTop/Bottom/Left/Right
      Sizes, margins, paddings and positions are written {"points": 8}, {"percent": 50} or {"auto": true}.

      ## Menus
      { id, title, menuType ("apple" for the first menu, else "standard"), items: [MenuItem] }
      MenuItem: { id, title, shortcut? (one character, used with Command), actionId?, isSeparator, enabled, hasCheckMark }
      The Apple menu's title is drawn as the Apple logo. Menu items fire their action like buttons do.

      ## Actions and bindings (the C++ side)
      Action: { id, description, cppTypeName, cppFields: [{ name, cppType }], reducerNamespace? }
        A case of the app's C++ action variant, sent when a button or menu item with that actionId is used.
        Several views and menu items may send the same action. A text field's action fires on Return.
        Two ids are reserved and need no C++ at all: "quit" ends the event loop, "closeWindow" closes the view's window.
      Binding: { id, type (\(cases(BindingDefinition.BindingType.allCases.map(\.rawValue)))), description, cppStateField, changeActionId? }
        Connects a view (text field, checkbox, list…) to a field of the app's C++ state.
        Set changeActionId to an action id to make the binding two-way: the control sends that action with its new value on every edit.
        (A two-way checkbox's or text editor's own actionId then never fires: its one event sends the change action.)
      The generated wiring finds each connected view (one with an actionId or bindingId) by its name, so connected
      views need names no other view in the document has.
      \(AppBrand.name) also detects action and state types in main.cpp and generates Generated/Wiring.cpp that
      connects views to them; see get_source_context.

      ## Resource IDs
      \(resourceIDs.map { "- \($0)" }.joined(separator: "\n"))

      ## Example (a new project)
      \(exampleJSON)
      """
  }

  private static var exampleJSON: String {
    let project = ProjectTemplateGenerator.templateProject(name: "Example", creatorCode: "EXMP")
    guard let data = try? JSONEncoder.pretty.encode(project) else { return "" }
    return String(decoding: data, as: UTF8.self)
  }
}
