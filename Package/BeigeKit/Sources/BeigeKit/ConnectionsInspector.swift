import BeigeModels
import ComposableArchitecture
import DesignSystem
import InspectorKit
import SwiftUI
import ViewEditor

// The Store's inspectors (the Store, a state field, an action, a built-in),
// each ending in the controls connected to it, as Interface Builder's
// Connections inspector listed an object's referencing outlets.

/// The Store itself, or one of its groups.
struct StoreInspector: View {
  let store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds

  var body: some View {
    InspectorSection("Store") {
      InspectorGroup {
        InspectorRow(label: "State", value: store.storeStateTypeName)
        InspectorRow(label: "Fields", value: "\(store.bindings.count)")
        InspectorRow(label: "Actions", value: "\(store.actions.count)")
      }
      Text(ownerNote)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var ownerNote: String {
    switch store.schemaOwner {
    case .document:
      "Defined in this document. Control-click State or Actions to add one; Control-drag from a control on the canvas to connect it."
    case .cpp(let name):
      "Defined in your C++ (\(name)); edit it there. You can still connect controls to it."
    }
  }
}

/// One state field: its type, and the views that show it.
struct StoreStateFieldInspector: View {
  let store: StoreOf<BeigeFeature>
  let binding: BindingDefinition

  var body: some View {
    InspectorSection("State Field: \(binding.id)") {
      InspectorGroup {
        InspectorRow(label: "Name", value: binding.id)
        if store.schemaOwner == .document {
          InspectorPickerRow(
            "Type",
            selection: binding.type,
            options: BindingDefinition.BindingType.allCases,
            title: \.rawValue,
            onChange: { store.send(.updateStateFieldType(id: binding.id, type: $0)) }
          )
        } else {
          InspectorRow(label: "Type", value: binding.type.rawValue)
        }
        InspectorRow(label: "C++ Field", value: binding.cppStateField)
      }
      RenameHint(editable: store.schemaOwner == .document)
    }
    ReferencedBySection(store: store, target: .stateField(bindingId: binding.id))
  }
}

/// One action: its C++ type and payload, and the controls that send it.
struct StoreActionInspector: View {
  let store: StoreOf<BeigeFeature>
  let action: ActionDefinition
  @Environment(\.design) var ds

  private static let fieldTypes = ["std::string", "bool", "int", "float"]
  private var editable: Bool { store.schemaOwner == .document }

  var body: some View {
    InspectorSection("Action: \(action.id)") {
      InspectorGroup {
        InspectorRow(label: "Name", value: action.id)
        InspectorRow(label: "C++ Type", value: qualifiedType)
      }
      RenameHint(editable: editable)

      SubsectionHeader("Fields (\(action.cppFields.count))") {
        if editable {
          InspectorPlusButton {
            var fields = action.cppFields
            fields.append(CppField(name: Self.freeFieldName(in: fields), cppType: "std::string"))
            store.send(.updateActionFields(id: action.id, fields: fields))
          }
        }
      }
      .padding(.top, 4)

      ForEach(Array(action.cppFields.enumerated()), id: \.offset) { index, field in
        if editable {
          InspectorGroup {
            HStack(spacing: 6) {
              CommitOnSubmitRow(label: "Name", value: field.name) { name in
                update(index) { $0.name = name }
              }
              Button {
                var fields = action.cppFields
                fields.remove(at: index)
                store.send(.updateActionFields(id: action.id, fields: fields))
              } label: {
                Image(systemName: "minus.circle")
              }
              .buttonStyle(.plain)
              .help("Remove this field")
            }
            InspectorPickerRow(
              "Type",
              selection: field.cppType,
              options: Self.fieldTypes.contains(field.cppType) ? Self.fieldTypes : Self.fieldTypes + [field.cppType],
              title: { $0 },
              onChange: { type in update(index) { $0.cppType = type } }
            )
          }
        } else {
          InspectorRow(label: field.name, value: field.cppType)
        }
      }
      if action.cppFields.isEmpty {
        Text("No payload: the action is sent as it is.")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textSecondary)
      }
    }
    ReferencedBySection(store: store, target: .action(id: action.id))
  }

  private var qualifiedType: String {
    action.reducerNamespace.map { "\($0)::\(action.cppTypeName)" } ?? action.cppTypeName
  }

  private func update(_ index: Int, _ change: (inout CppField) -> Void) {
    var fields = action.cppFields
    guard fields.indices.contains(index) else { return }
    change(&fields[index])
    store.send(.updateActionFields(id: action.id, fields: fields))
  }

  private static func freeFieldName(in fields: [CppField]) -> String {
    let taken = Set(fields.map(\.name))
    var name = "value"
    var number = 2
    while taken.contains(name) {
      name = "value\(number)"
      number += 1
    }
    return name
  }
}

/// A built-in action: what it does, and the controls that send it.
struct StoreBuiltinInspector: View {
  let store: StoreOf<BeigeFeature>
  let builtin: BuiltinAction
  @Environment(\.design) var ds

  var body: some View {
    InspectorSection("Built-in: \(builtin.displayName)") {
      Text("\(builtin.description). Needs no C++: Code Beige wires it for you.")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    ReferencedBySection(store: store, target: .builtin(builtin))
  }
}

/// Every control connected to a Store item; clicking one selects it.
struct ReferencedBySection: View {
  let store: StoreOf<BeigeFeature>
  let target: ConnectionTarget
  @Environment(\.design) var ds

  var body: some View {
    let references = store.state.referencingSources(of: target)
    InspectorSection("Referenced by (\(references.count))") {
      if references.isEmpty {
        Text("Nothing is connected yet. Control-drag from a control on the canvas to this row in the outline.")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      ForEach(Array(references.enumerated()), id: \.offset) { _, reference in
        Button {
          store.send(.selectionChanged(BeigeFeature.State.selection(for: reference.source)))
        } label: {
          HStack(spacing: 6) {
            Image(systemName: store.state.systemImage(of: reference.source))
              .frame(width: 16)
            Text(store.state.displayName(of: reference.source))
              .font(ds.typography.caption)
              .foregroundStyle(ds.colors.textPrimary)
            Spacer()
            Text(reference.plug.title)
              .font(ds.typography.caption)
              .foregroundStyle(ds.colors.textSecondary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
  }
}

/// A name field that applies its text on Return or when it loses focus,
/// not on every keystroke: each change regenerates the C++, and a name is
/// only made a valid identifier once it's finished.
private struct CommitOnSubmitRow: View {
  let label: String
  let value: String
  let onCommit: (String) -> Void
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    InspectorRow {
      InspectorLabel(label)
      Spacer(minLength: 0)
      TextField("", text: $draft)
        .textFieldStyle(.roundedBorder)
        .frame(width: 116)
        .focused($focused)
        .onSubmit(commit)
        .onChange(of: focused) { _, isFocused in
          if !isFocused { commit() }
        }
    }
    .onAppear { draft = value }
    .onChange(of: value) { _, newValue in
      if !focused { draft = newValue }
    }
  }

  private func commit() {
    if draft != value { onCommit(draft) }
  }
}

/// How to rename a Store item: in the outline, where the new name is
/// checked and every connection follows it.
private struct RenameHint: View {
  let editable: Bool
  @Environment(\.design) var ds

  var body: some View {
    if editable {
      Text("Double-click it in the outline to rename it; its connections follow.")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

// MARK: - Connections

/// The selected control's plugs, as Interface Builder's Connections
/// inspector listed them: each with its circle (drag it to the Store, or
/// click it to choose), what it's connected to, and an × to break it.
struct ConnectionsSection: View {
  let store: StoreOf<BeigeFeature>
  let source: ConnectionSource
  @Environment(\.design) var ds

  var body: some View {
    let connections = store.state.connections(of: source)
    if !connections.isEmpty {
      InspectorSection("Connections") {
        ForEach(connections, id: \.plug) { connection in
          row(connection)
        }
        Text("Drag from a circle (or Control-drag from the control on the canvas) to the Store in the outline.")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  @ViewBuilder
  private func row(_ connection: Connection) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Text(connection.plug.title)
          .font(ds.typography.caption)
          .foregroundStyle(connection.isDisabled ? ds.colors.textTertiary : ds.colors.textSecondary)
          .frame(width: 64, alignment: .leading)
        PlugCircle(
          isConnected: connection.target != nil,
          isManual: connection.isManual,
          isDisabled: connection.isDisabled,
          payload: payload(connection.plug),
          onClick: { view in
            let choices = store.state.connectionChoices(for: payload(connection.plug), droppedOn: .store)
            ConnectionMenu.popUp(choices, under: view) { store.send($0.action) }
          }
        )
        .frame(width: 14, height: 14)
        if let target = connection.target {
          Button {
            store.send(.selectionChanged(BeigeFeature.State.selection(for: target)))
          } label: {
            Text(store.state.displayName(of: target))
              .font(ds.typography.caption)
              .foregroundStyle(ds.colors.textPrimary)
          }
          .buttonStyle(.plain)
          .help("Show it in the Store")
          Spacer(minLength: 0)
          Button {
            store.send(.disconnect(source, connection.plug))
          } label: {
            Image(systemName: "xmark.circle.fill")
              .foregroundStyle(ds.colors.textTertiary)
          }
          .buttonStyle(.plain)
          .help("Disconnect")
        } else {
          Text("—")
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textTertiary)
          Spacer(minLength: 0)
        }
      }
      if let note = note(connection) {
        Text(note)
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.leading, 70)
      }
    }
    .contentShape(Rectangle())
    .onHover { inside in
      store.send(.connectionHighlightChanged(inside ? highlight(connection) : nil))
    }
  }

  private func payload(_ plug: PlugKind) -> ConnectionDragPayload {
    switch source {
    case let .view(windowId, viewId):
      ConnectionDragPayload(windowId: windowId, viewId: viewId, plug: plug)
    case let .menuItem(menuId, itemId):
      ConnectionDragPayload(menuId: menuId, itemId: itemId, plug: plug)
    }
  }

  private func note(_ connection: Connection) -> String? {
    if connection.isDisabled {
      switch connection.plug {
      case .sends:
        let target = store.state.connections(of: source).first { $0.plug == .editsSend }?.target
        let name = target.map { store.state.displayName(of: $0) } ?? "its change action"
        return "Its one event already sends \(name)."
      case .editsSend:
        return "Connect its Value first."
      case .value:
        return nil
      }
    }
    if connection.isManual, connection.target != nil {
      return "Wired by hand: fill the list from main.cpp (see Generated/Wiring.cpp)."
    }
    return nil
  }

  private func highlight(_ connection: Connection) -> ConnectionHighlight {
    var highlight = ConnectionHighlight()
    if case let .view(_, viewId) = source { highlight.viewId = viewId }
    if let target = connection.target {
      highlight.outlineNodeId = BeigeFeature.State.outlineNodeId(for: target)
    }
    return highlight
  }
}

/// One end of a connection to point out while the pointer is over it: the
/// view on the canvas, the row in the outline.
public struct ConnectionHighlight: Equatable, Sendable {
  public var viewId: String?
  public var outlineNodeId: String?
}

/// The pop-up menu of connection choices, shown at a click or a drop.
@MainActor
enum ConnectionMenu {
  /// Show the choices under a view; one choice applies straight away.
  static func popUp(
    _ choices: [ConnectionChoice], under view: NSView, apply: @escaping (ConnectionChoice) -> Void
  ) {
    popUp(choices, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY : 0), in: view, apply: apply)
  }

  static func popUp(
    _ choices: [ConnectionChoice], at point: NSPoint, in view: NSView,
    apply: @escaping (ConnectionChoice) -> Void
  ) {
    if choices.count == 1, let only = choices.first {
      apply(only)
      return
    }
    let menu = NSMenu()
    if choices.isEmpty {
      let item = NSMenuItem(title: "Nothing in the Store fits", action: nil, keyEquivalent: "")
      item.isEnabled = false
      menu.addItem(item)
    }
    for choice in choices {
      if choice.title == "New Action…", menu.items.count > 0 { menu.addItem(.separator()) }
      menu.addItem(ClosureMenuItem(title: choice.title) { apply(choice) })
    }
    menu.popUp(positioning: nil, at: point, in: view)
  }
}

/// A menu item that runs a closure.
private final class ClosureMenuItem: NSMenuItem {
  private let handler: () -> Void

  init(title: String, handler: @escaping () -> Void) {
    self.handler = handler
    super.init(title: title, action: #selector(run), keyEquivalent: "")
    target = self
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  @objc private func run() { handler() }
}
