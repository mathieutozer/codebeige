import Foundation

/// One end of a connection on a control, as Interface Builder's
/// Connections inspector showed them.
public enum PlugKind: String, Codable, CaseIterable, Sendable {
  /// The control's event (a click, Return in a text field, a pick) sends an
  /// action. Stored on the view's or menu item's `actionId`.
  case sends
  /// The control shows a state field. Stored on the view's `bindingId`.
  case value
  /// The control's edits send an action, making its Value two-way. Stored
  /// on the bound binding's `changeActionId`.
  case editsSend
}

/// Which actions a Sends or Edits send plug can fill from its callback.
public enum PlugAcceptance: Equatable, Sendable {
  /// Any action: the callback carries nothing (a button, a menu item).
  case anyAction
  /// An action with a field of this C++ type, filled from the callback.
  case fieldOfType(String)
  /// An action with an int field or a string field (a tab change).
  case intOrString
  /// An action with three int fields (a date's year, month and day).
  case threeInts
  /// Nothing: a Value plug connects to state, not to an action.
  case none
}

/// What one plug of a view type connects to.
public struct PlugSpec: Equatable, Sendable {
  public let kind: PlugKind
  /// The SDK callback's parameters, in order, for a Sends or Edits send
  /// plug: what a new action made from the plug carries. Empty for Value.
  public let parameters: [CppField]
  /// Which actions the plug can send, matching when the generator writes
  /// real wiring rather than a `// TODO`.
  public let acceptance: PlugAcceptance
  /// The binding types a Value plug can show. Empty for the others.
  public let bindingTypes: Set<BindingDefinition.BindingType>
  /// The generator writes a "wire this by hand" comment instead of code,
  /// so the editor shows the connection as manual.
  public let isManual: Bool

  public init(
    kind: PlugKind,
    parameters: [CppField] = [],
    acceptance: PlugAcceptance = .anyAction,
    bindingTypes: Set<BindingDefinition.BindingType> = [],
    isManual: Bool = false
  ) {
    self.kind = kind
    self.parameters = parameters
    self.acceptance = acceptance
    self.bindingTypes = bindingTypes
    self.isManual = isManual
  }
}

/// The plug table: which plugs each view type has. The C++ generator and the
/// editor's connection UI both read it, so a connection the editor allows is
/// one the generator wires.
public enum Plugs {
  private static func field(_ name: String, _ type: String) -> CppField {
    CppField(name: name, cppType: type)
  }

  /// A Sends plug whose callback's last value fills a field of its type.
  private static func sends(_ parameters: CppField...) -> PlugSpec {
    PlugSpec(
      kind: .sends, parameters: parameters,
      acceptance: parameters.last.map { .fieldOfType($0.cppType) } ?? .anyAction)
  }

  private static func value(_ types: Set<BindingDefinition.BindingType>, manual: Bool = false) -> PlugSpec {
    PlugSpec(kind: .value, acceptance: .none, bindingTypes: types, isManual: manual)
  }

  private static func editsSend(_ parameter: CppField) -> PlugSpec {
    PlugSpec(kind: .editsSend, parameters: [parameter], acceptance: .fieldOfType(parameter.cppType))
  }

  /// The plugs of a view type, in the order the inspector lists them.
  public static func plugs(for type: ViewType) -> [PlugSpec] {
    switch type {
    case .button:
      [sends()]
    case .textField:
      // Sends fires on Return (onSubmit); Edits send on every edit (onChange).
      [sends(field("text", "std::string")), value([.text]), editsSend(field("text", "std::string"))]
    case .textEditor:
      [sends(field("text", "std::string")), value([.text]), editsSend(field("text", "std::string"))]
    case .checkbox:
      [sends(field("checked", "bool")), value([.boolean]), editsSend(field("checked", "bool"))]
    case .text:
      [value([.text, .integer, .float, .boolean])]
    case .popupMenu:
      [sends(field("index", "int"), field("title", "std::string"))]
    case .list:
      [sends(field("index", "int"), field("item", "std::string")), value([.list, .arrayController], manual: true)]
    case .columnListView:
      [sends(field("row", "std::string")), value([.list, .arrayController], manual: true)]
    case .outlineView:
      [sends(field("id", "std::string")), value([.treeController], manual: true)]
    case .tabView:
      [
        PlugSpec(
          kind: .sends, parameters: [field("index", "int"), field("title", "std::string")],
          acceptance: .intOrString)
      ]
    case .datePicker:
      [
        PlugSpec(
          kind: .sends, parameters: [field("year", "int"), field("month", "int"), field("day", "int")],
          acceptance: .threeInts)
      ]
    default:
      []
    }
  }

  /// A menu item's plugs: it sends an action when chosen.
  public static let menuItem: [PlugSpec] = [PlugSpec(kind: .sends)]

  /// Whether the generator can fill the action from the plug's callback,
  /// writing real wiring rather than a `// TODO`.
  public static func accepts(_ action: ActionDefinition, on plug: PlugSpec) -> Bool {
    guard !action.cppTypeName.isEmpty else { return false }
    let types = action.cppFields.map(\.cppType)
    switch plug.acceptance {
    case .anyAction: return true
    case let .fieldOfType(type): return types.contains(type)
    case .intOrString: return types.contains("int") || types.contains("std::string")
    case .threeInts: return types.filter { $0 == "int" }.count >= 3
    case .none: return false
    }
  }
}
