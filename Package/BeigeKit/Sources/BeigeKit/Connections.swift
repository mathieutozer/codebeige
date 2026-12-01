import BeigeModels
import Foundation

// Connections, as Interface Builder drew them: a control's plugs (Sends,
// Value, Edits send; see `Plugs`) joined to the Store's state fields and
// actions. The document already stores each one — a view's or menu item's
// `actionId`, a view's `bindingId`, a binding's `changeActionId` — so this
// file reads and writes those, and never lets the editor make a connection
// the generated C++ can't wire.

/// The control end of a connection.
public enum ConnectionSource: Hashable, Sendable {
  case view(windowId: String, viewId: String)
  case menuItem(menuId: String, itemId: String)
}

/// The Store end of a connection.
public enum ConnectionTarget: Hashable, Sendable {
  case action(id: String)
  case builtin(BuiltinAction)
  case stateField(bindingId: String)
}

/// Who declares the app's state and actions: the document (the generated
/// TCA scaffold is the schema, editable in the Store), or the app's own C++
/// headers (the Store shows them read-only; connections still work).
enum SchemaOwner: Equatable, Sendable {
  case document
  case cpp(stateTypeName: String)
}

/// One plug of a control and what it's connected to, for the inspector.
struct Connection: Equatable, Sendable {
  let source: ConnectionSource
  let plug: PlugKind
  /// Nil when the plug is empty.
  let target: ConnectionTarget?
  /// The generator leaves this connection for the app to wire by hand.
  let isManual: Bool
  /// The plug can't be used: a two-way checkbox's or text editor's Sends
  /// (its one event already sends the change action), or an Edits send
  /// with no Value to edit.
  let isDisabled: Bool
}

extension BeigeFeature.State {
  // MARK: - Reading

  var schemaOwner: SchemaOwner {
    guard let discoveredCpp else { return .document }
    return .cpp(stateTypeName: discoveredCpp.stateTypeName ?? "AppState")
  }

  /// The C++ state type's name: the app's own, or the scaffold's.
  var storeStateTypeName: String {
    switch schemaOwner {
    case .cpp(let name): name
    case .document: SourceIdentifier.pascalCase(appInfo.name) + "State"
    }
  }

  func plugs(of source: ConnectionSource) -> [PlugSpec] {
    switch source {
    case .view:
      sourceView(source).map { Plugs.plugs(for: $0.type) } ?? []
    case .menuItem:
      sourceMenuItem(source) == nil ? [] : Plugs.menuItem
    }
  }

  /// One entry per plug of the control, connected or not.
  func connections(of source: ConnectionSource) -> [Connection] {
    plugs(of: source).map { plug in
      Connection(
        source: source, plug: plug.kind, target: target(of: source, plug.kind),
        isManual: plug.isManual, isDisabled: isDisabled(source, plug.kind))
    }
  }

  /// Every Store item the plug can connect to, in the Store's order: state
  /// fields, actions, then the built-ins.
  func compatibleTargets(for source: ConnectionSource, plug kind: PlugKind) -> [ConnectionTarget] {
    guard let plug = plugs(of: source).first(where: { $0.kind == kind }), !isDisabled(source, kind) else { return [] }
    switch kind {
    case .value:
      return bindings.filter { plug.bindingTypes.contains($0.type) }.map { .stateField(bindingId: $0.id) }
    case .sends, .editsSend:
      let accepted = actions.filter { Plugs.accepts($0, on: plug) }.map { ConnectionTarget.action(id: $0.id) }
      return kind == .sends ? accepted + BuiltinAction.allCases.map { .builtin($0) } : accepted
    }
  }

  /// Every control connected to a Store item, with the plug it uses.
  func referencingSources(of target: ConnectionTarget) -> [(source: ConnectionSource, plug: PlugKind)] {
    var results: [(source: ConnectionSource, plug: PlugKind)] = []
    forEachWindowView { windowId, view in
      let source = ConnectionSource.view(windowId: windowId, viewId: view.id)
      for plug in PlugKind.allCases where self.target(of: source, plug) == target {
        results.append((source, plug))
      }
    }
    for menu in menuEditor.menus {
      for item in menu.items where !item.isSeparator {
        let source = ConnectionSource.menuItem(menuId: menu.id, itemId: item.id)
        if self.target(of: source, .sends) == target { results.append((source, .sends)) }
      }
    }
    return results
  }

  // MARK: - Connecting

  /// Connect a plug to a Store item. A connection the plug can't make is
  /// refused; a view whose name another view has is renamed first, since
  /// the generated wiring finds a connected view by its name.
  mutating func connect(_ source: ConnectionSource, _ plug: PlugKind, to target: ConnectionTarget) {
    guard compatibleTargets(for: source, plug: plug).contains(target) else { return }
    giveUniqueName(source)
    switch (plug, target) {
    case let (.sends, .action(id)):
      setActionId(id, on: source)
    case let (.sends, .builtin(builtin)):
      setActionId(builtin.rawValue, on: source)
    case let (.value, .stateField(bindingId)):
      mutateSourceView(source) { $0.bindingId = bindingId }
    case let (.editsSend, .action(id)):
      guard let index = boundBindingIndex(source) else { return }
      bindings[index].changeActionId = id
    default:
      break
    }
  }

  /// Connect an editable control's Value to a state field and make it
  /// two-way: its edits send `<Field>Changed`, declared if need be.
  mutating func connectTwoWay(_ source: ConnectionSource, bindingId: String) {
    connect(source, .value, to: .stateField(bindingId: bindingId))
    guard boundBindingIndex(source) != nil,
      let binding = bindings.first(where: { $0.id == bindingId }),
      let edits = plugs(of: source).first(where: { $0.kind == .editsSend })
    else { return }
    let typeName = SourceIdentifier.pascalCase(binding.cppStateField) + "Changed"
    let existing = actions.first { $0.cppTypeName == typeName && Plugs.accepts($0, on: edits) }
    guard let actionId = existing?.id ?? declareAction(named: typeName, fields: edits.parameters) else { return }
    connect(source, .editsSend, to: .action(id: actionId))
  }

  mutating func disconnect(_ source: ConnectionSource, _ plug: PlugKind) {
    switch plug {
    case .sends:
      setActionId(nil, on: source)
    case .value:
      mutateSourceView(source) { $0.bindingId = nil }
    case .editsSend:
      if let index = boundBindingIndex(source) { bindings[index].changeActionId = nil }
    }
  }

  // MARK: - Declaring (only when the document owns the schema)

  /// Declare a state field. Returns its id, or nil when C++ owns the schema.
  @discardableResult
  mutating func declareStateField(named name: String, type: BindingDefinition.BindingType) -> String? {
    guard schemaOwner == .document else { return nil }
    let id = Self.uniqueIdentifier(name, fallback: "value", taken: Set(bindings.map(\.id)))
    bindings.append(BindingDefinition(id: id, type: type, cppStateField: id))
    return id
  }

  /// Declare an action. Returns its id, or nil when C++ owns the schema.
  @discardableResult
  mutating func declareAction(named name: String, fields: [CppField]) -> String? {
    guard schemaOwner == .document else { return nil }
    let typeName = uniqueActionTypeName(name, excluding: nil)
    let id = Self.lowerCamel(typeName)
    actions.append(ActionDefinition(id: id, cppTypeName: typeName, cppFields: fields))
    return id
  }

  /// Declare an action shaped for a plug — named for the control and its
  /// event, carrying the callback's values — and connect it.
  @discardableResult
  mutating func newAction(for source: ConnectionSource, _ plug: PlugKind) -> String? {
    guard plug != .value, schemaOwner == .document,
      let spec = plugs(of: source).first(where: { $0.kind == plug }), !isDisabled(source, plug)
    else { return nil }
    guard let id = declareAction(named: sourceName(source) + " " + eventName(source, plug), fields: spec.parameters)
    else { return nil }
    connect(source, plug, to: .action(id: id))
    return id
  }

  /// Rename an action, re-pointing every control that sends it. Returns
  /// its new id (nil when nothing was renamed).
  @discardableResult
  mutating func renameAction(id: String, to name: String) -> String? {
    guard schemaOwner == .document, let index = actions.firstIndex(where: { $0.id == id }) else { return nil }
    // The same name again (a rename committed unchanged) leaves the C++
    // type alone: it may differ from the id, and the reducer names it.
    if Self.lowerCamel(Self.pascalIdentifier(name, fallback: "Action")) == id { return id }
    let typeName = uniqueActionTypeName(name, excluding: id)
    let newId = Self.lowerCamel(typeName)
    actions[index].cppTypeName = typeName
    actions[index].id = newId
    if newId != id { replaceActionId(id, with: newId) }
    return newId
  }

  /// Rename a state field, rebinding its views. Returns its new id (nil
  /// when nothing was renamed).
  @discardableResult
  mutating func renameStateField(id: String, to name: String) -> String? {
    guard schemaOwner == .document, let index = bindings.firstIndex(where: { $0.id == id }) else { return nil }
    // The same name again leaves the C++ field alone (it may differ from
    // the id, and the reducer names it).
    if Self.lowerCamel(Self.pascalIdentifier(name, fallback: "value")) == id { return id }
    let newId = Self.uniqueIdentifier(
      name, fallback: "value", taken: Set(bindings.map(\.id)).subtracting([id]))
    bindings[index].id = newId
    bindings[index].cppStateField = newId
    mutateAllWindowViews { view in
      if let bound = view.bindingId, bound.caseInsensitiveCompare(id) == .orderedSame { view.bindingId = newId }
    }
    return newId
  }

  /// Change an action's payload; controls that can no longer fill it are
  /// disconnected rather than left generating a `// TODO`.
  mutating func updateActionFields(id: String, fields: [CppField]) {
    guard schemaOwner == .document, let index = actions.firstIndex(where: { $0.id == id }) else { return }
    // Each name a valid C++ member, unique in the struct. "store" is
    // reserved: the generated callbacks capture the store by that name.
    var taken: Set<String> = []
    actions[index].cppFields = fields.map { field in
      let reserved = Self.lowerCamel(Self.pascalIdentifier(field.name, fallback: "value")) == "store"
      let name = Self.uniqueIdentifier(reserved ? "aStore" : field.name, fallback: "value", taken: taken)
      taken.insert(name)
      return CppField(name: name, cppType: field.cppType)
    }
    disconnectIncompatible(from: .action(id: id))
  }

  /// Change a state field's type; views that can't show it are unbound.
  mutating func updateStateFieldType(id: String, type: BindingDefinition.BindingType) {
    guard schemaOwner == .document, let index = bindings.firstIndex(where: { $0.id == id }) else { return }
    bindings[index].type = type
    disconnectIncompatible(from: .stateField(bindingId: id))
  }

  mutating func deleteAction(id: String) {
    guard schemaOwner == .document, actions.contains(where: { $0.id == id }) else { return }
    actions.removeAll { $0.id == id }
    replaceActionId(id, with: nil)
  }

  mutating func deleteStateField(id: String) {
    guard schemaOwner == .document, bindings.contains(where: { $0.id == id }) else { return }
    bindings.removeAll { $0.id == id }
    mutateAllWindowViews { view in
      if let bound = view.bindingId, bound.caseInsensitiveCompare(id) == .orderedSame { view.bindingId = nil }
    }
  }

  // MARK: - Naming

  /// A C++ identifier from a name a person typed: PascalCase words, "A"
  /// before a leading digit, `fallback` when nothing is left.
  static func pascalIdentifier(_ name: String, fallback: String) -> String {
    let words = name.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
    let joined = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    guard let first = joined.first else { return fallback.prefix(1).uppercased() + fallback.dropFirst() }
    return first.isNumber ? "A" + joined : joined
  }

  /// lowerCamel for ids and state fields; a C++ keyword gets an "a" prefix.
  static func lowerCamel(_ pascal: String) -> String {
    let lower = pascal.prefix(1).lowercased() + pascal.dropFirst()
    return cppKeywords.contains(lower) ? "a" + pascal : lower
  }

  static func uniqueIdentifier(_ name: String, fallback: String, taken: Set<String>) -> String {
    let base = lowerCamel(pascalIdentifier(name, fallback: fallback))
    var candidate = base
    var number = 2
    while taken.contains(candidate) {
      candidate = "\(base)\(number)"
      number += 1
    }
    return candidate
  }

  private static let cppKeywords: Set<String> = [
    "alignas", "alignof", "and", "asm", "auto", "bool", "break", "case", "catch", "char", "class", "const",
    "constexpr", "continue", "decltype", "default", "delete", "do", "double", "else", "enum", "explicit",
    "export", "extern", "false", "float", "for", "friend", "goto", "if", "inline", "int", "long", "mutable",
    "namespace", "new", "noexcept", "not", "nullptr", "operator", "or", "private", "protected", "public",
    "register", "return", "short", "signed", "sizeof", "static", "struct", "switch", "template", "this",
    "throw", "true", "try", "typedef", "typeid", "typename", "union", "unsigned", "using", "virtual", "void",
    "volatile", "while", "xor",
  ]

  /// An action type name unique among the actions (by type and by id) and
  /// never an id a built-in uses, so it can't shadow Quit or Close Window.
  private func uniqueActionTypeName(_ name: String, excluding id: String?) -> String {
    let others = actions.filter { $0.id != id }
    let takenTypes = Set(others.map(\.cppTypeName))
    let takenIds = Set(others.map(\.id)).union(BuiltinAction.allCases.map(\.rawValue))
    let base = Self.pascalIdentifier(name, fallback: "Action")
    var candidate = base
    var number = 2
    while takenTypes.contains(candidate) || takenIds.contains(Self.lowerCamel(candidate)) {
      candidate = "\(base)\(number)"
      number += 1
    }
    return candidate
  }

  private func sourceName(_ source: ConnectionSource) -> String {
    switch source {
    case .view: sourceView(source)?.name ?? ""
    case .menuItem: sourceMenuItem(source)?.title ?? ""
    }
  }

  /// What a new action from this plug is called after: a button or menu
  /// item is Clicked, a text field Submitted (Return), an edit Changed, a
  /// pick Chosen.
  private func eventName(_ source: ConnectionSource, _ plug: PlugKind) -> String {
    if plug == .editsSend { return "Changed" }
    guard case .view = source, let view = sourceView(source) else { return "Clicked" }
    switch view.type {
    case .button: return "Clicked"
    case .textField: return "Submitted"
    case .checkbox, .textEditor: return "Changed"
    default: return "Chosen"
    }
  }

  // MARK: - Showing

  /// A control's name as the inspector lists it: a view's name, or a menu
  /// item's title with its menu ("File › Quit").
  func displayName(of source: ConnectionSource) -> String {
    switch source {
    case .view:
      return sourceView(source)?.name ?? "?"
    case let .menuItem(menuId, _):
      let menu = menuEditor.menus[id: menuId]
      let menuTitle = menu?.menuType == .apple ? "Apple" : (menu?.title ?? "?")
      return "\(menuTitle) › \(sourceMenuItem(source)?.title ?? "?")"
    }
  }

  /// The SF Symbol for a control: its view type's, or a menu item's.
  func systemImage(of source: ConnectionSource) -> String {
    switch source {
    case .view: sourceView(source)?.type.systemImage ?? "questionmark.square"
    case .menuItem: "filemenu.and.selection"
    }
  }

  /// What a Store item is called in the inspector.
  func displayName(of target: ConnectionTarget) -> String {
    switch target {
    case let .action(id): id
    case let .builtin(builtin): builtin.displayName
    case let .stateField(bindingId): bindingId
    }
  }

  /// The outline selection that shows a control.
  static func selection(for source: ConnectionSource) -> DocumentSelection {
    switch source {
    case let .view(windowId, viewId): .view(windowId: windowId, viewId: viewId)
    case let .menuItem(menuId, itemId): .menuItem(menuId: menuId, itemId: itemId)
    }
  }

  /// The outline row id of a Store item (see `OutlineItem.id`).
  static func outlineNodeId(for target: ConnectionTarget) -> String {
    switch target {
    case let .action(id): "action:\(id)"
    case let .builtin(builtin): "builtin:\(builtin.rawValue)"
    case let .stateField(bindingId): "state:\(bindingId)"
    }
  }

  /// The outline selection that shows a Store item.
  static func selection(for target: ConnectionTarget) -> DocumentSelection {
    switch target {
    case let .action(id): .storeAction(id: id)
    case let .builtin(builtin): .storeBuiltin(builtin)
    case let .stateField(bindingId): .storeStateField(id: bindingId)
    }
  }

  // MARK: - Plumbing

  private func target(of source: ConnectionSource, _ plug: PlugKind) -> ConnectionTarget? {
    switch plug {
    case .sends:
      let actionId: String? =
        switch source {
        case .view: sourceView(source)?.actionId
        case .menuItem: sourceMenuItem(source)?.actionId
        }
      guard let actionId, !actionId.isEmpty else { return nil }
      return BuiltinAction(rawValue: actionId).map { .builtin($0) } ?? .action(id: actionId)
    case .value:
      guard case .view = source, let bindingId = sourceView(source)?.bindingId, !bindingId.isEmpty else { return nil }
      let id = bindings.first { $0.id.caseInsensitiveCompare(bindingId) == .orderedSame }?.id ?? bindingId
      return .stateField(bindingId: id)
    case .editsSend:
      guard let index = boundBindingIndex(source), let change = bindings[index].changeActionId, !change.isEmpty
      else { return nil }
      return .action(id: change)
    }
  }

  /// Whether the plug can't be used right now (see `Connection.isDisabled`).
  func isPlugDisabled(_ source: ConnectionSource, _ plug: PlugKind) -> Bool {
    isDisabled(source, plug)
  }

  private func isDisabled(_ source: ConnectionSource, _ plug: PlugKind) -> Bool {
    guard case .view = source, let view = sourceView(source) else { return false }
    switch plug {
    case .sends:
      guard view.type == .checkbox || view.type == .textEditor, let index = boundBindingIndex(source) else {
        return false
      }
      return !(bindings[index].changeActionId ?? "").isEmpty
    case .editsSend:
      return boundBindingIndex(source) == nil
    case .value:
      return false
    }
  }

  private func boundBindingIndex(_ source: ConnectionSource) -> Int? {
    guard case .view = source, let bindingId = sourceView(source)?.bindingId, !bindingId.isEmpty else { return nil }
    return bindings.firstIndex { $0.id.caseInsensitiveCompare(bindingId) == .orderedSame }
  }

  private func sourceView(_ source: ConnectionSource) -> ViewDefinition? {
    guard case let .view(windowId, viewId) = source else { return nil }
    return findView(id: viewId, in: windows[id: windowId]?.views ?? [])
  }

  private func sourceMenuItem(_ source: ConnectionSource) -> MenuItem? {
    guard case let .menuItem(menuId, itemId) = source else { return nil }
    return menuEditor.menus[id: menuId]?.items.first { $0.id == itemId }
  }

  private mutating func mutateSourceView(_ source: ConnectionSource, _ body: (inout ViewDefinition) -> Void) {
    guard case let .view(windowId, viewId) = source, var views = windows[id: windowId]?.views else { return }
    mutateView(id: viewId, in: &views, transform: body)
    windows[id: windowId]?.views = views
  }

  private mutating func setActionId(_ actionId: String?, on source: ConnectionSource) {
    switch source {
    case .view:
      mutateSourceView(source) { $0.actionId = actionId }
    case let .menuItem(menuId, itemId):
      guard let index = menuEditor.menus[id: menuId]?.items.firstIndex(where: { $0.id == itemId }) else { return }
      menuEditor.menus[id: menuId]?.items[index].actionId = actionId
    }
  }

  /// Name a view that has no name, or rename one whose name another view
  /// in the document also has.
  private mutating func giveUniqueName(_ source: ConnectionSource) {
    guard let view = sourceView(source) else { return }
    if view.name.isEmpty {
      let name = uniqueViewName(view.type.displayName, in: Array(windows), prototypes: Array(prototypeViews))
      mutateSourceView(source) { $0.name = name }
      return
    }
    var count = 0
    forEachWindowView { _, other in if other.name == view.name { count += 1 } }
    for prototype in prototypeViews where prototype.name == view.name { count += 1 }
    guard count > 1 else { return }
    let name = uniqueViewName(view.name, in: Array(windows), prototypes: Array(prototypeViews))
    mutateSourceView(source) { $0.name = name }
  }

  /// Point every view, menu item and change action that used `id` at
  /// `newId`, or disconnect them when it's nil.
  private mutating func replaceActionId(_ id: String, with newId: String?) {
    mutateAllWindowViews { view in
      if view.actionId == id { view.actionId = newId }
    }
    for menu in menuEditor.menus {
      for index in menu.items.indices where menu.items[index].actionId == id {
        menuEditor.menus[id: menu.id]?.items[index].actionId = newId
      }
    }
    for index in bindings.indices where bindings[index].changeActionId == id {
      bindings[index].changeActionId = newId
    }
  }

  private mutating func disconnectIncompatible(from target: ConnectionTarget) {
    for (source, plug) in referencingSources(of: target)
    where !compatibleTargets(for: source, plug: plug).contains(target) {
      disconnect(source, plug)
    }
  }

  private func forEachWindowView(_ body: (String, ViewDefinition) -> Void) {
    func visit(_ windowId: String, _ view: ViewDefinition) {
      body(windowId, view)
      view.children.forEach { visit(windowId, $0) }
    }
    for window in windows { window.views.forEach { visit(window.id, $0) } }
  }

  private mutating func mutateAllWindowViews(_ body: (inout ViewDefinition) -> Void) {
    func visit(_ views: inout [ViewDefinition]) {
      for index in views.indices {
        body(&views[index])
        visit(&views[index].children)
      }
    }
    for window in windows {
      var views = window.views
      visit(&views)
      windows[id: window.id]?.views = views
    }
  }
}

extension PlugKind {
  /// The plug's label in the Connections inspector.
  var title: String {
    switch self {
    case .sends: "Sends"
    case .value: "Value"
    case .editsSend: "Edits send"
    }
  }
}
