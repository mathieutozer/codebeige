import Foundation

/// A data binding that connects view components to application state.
///
/// When linked to a C++ source file, `cppStateField` holds the state
/// struct field name (e.g. "count", "factText").
public struct BindingDefinition: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var type: BindingType
  public var description: String
  public var cppStateField: String
  /// The action sent when the user edits the bound control, by id.
  /// Nil keeps the binding one-way: the generated code sets the control
  /// from state but never reports edits back.
  public var changeActionId: String?

  public init(
    id: String = UUID().uuidString,
    type: BindingType = .text,
    description: String = "",
    cppStateField: String = "",
    changeActionId: String? = nil
  ) {
    self.id = id
    self.type = type
    self.description = description
    self.cppStateField = cppStateField
    self.changeActionId = changeActionId
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try container.decode(String.self, forKey: .id)
    self.type = try container.decode(BindingType.self, forKey: .type)
    self.description = try container.decode(String.self, forKey: .description)
    self.cppStateField = try container.decodeIfPresent(String.self, forKey: .cppStateField) ?? ""
    self.changeActionId = try container.decodeIfPresent(String.self, forKey: .changeActionId)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(type, forKey: .type)
    try container.encode(description, forKey: .description)
    try container.encode(cppStateField, forKey: .cppStateField)
    // Only a two-way binding carries the key, so older documents
    // round-trip unchanged.
    if let changeActionId { try container.encode(changeActionId, forKey: .changeActionId) }
  }

  private enum CodingKeys: String, CodingKey {
    case id, type, description, cppStateField, changeActionId
  }

  public enum BindingType: String, Codable, CaseIterable, Sendable {
    case text
    case boolean
    case integer
    case float
    case list
    case arrayController
    case treeController
  }
}

extension BindingDefinition.BindingType {
  /// The SF Symbol a state field of this type shows in the Store.
  public var systemImage: String {
    switch self {
    case .text: "textformat"
    case .boolean: "checkmark.square"
    case .integer, .float: "number"
    case .list: "list.bullet"
    case .arrayController: "list.bullet.rectangle"
    case .treeController: "list.bullet.indent"
    }
  }
}
