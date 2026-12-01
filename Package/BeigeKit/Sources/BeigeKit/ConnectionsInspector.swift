import BeigeModels
import ComposableArchitecture
import DesignSystem
import InspectorKit
import SwiftUI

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
              TextFieldRow(
                label: "Name",
                value: Binding(
                  get: { field.name },
                  set: { name in update(index) { $0.name = name } }
                )
              )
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
