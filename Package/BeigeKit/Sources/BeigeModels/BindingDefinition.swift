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

  public init(
    id: String = UUID().uuidString,
    type: BindingType = .text,
    description: String = "",
    cppStateField: String = ""
  ) {
    self.id = id
    self.type = type
    self.description = description
    self.cppStateField = cppStateField
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try container.decode(String.self, forKey: .id)
    self.type = try container.decode(BindingType.self, forKey: .type)
    self.description = try container.decode(String.self, forKey: .description)
    self.cppStateField = try container.decodeIfPresent(String.self, forKey: .cppStateField) ?? ""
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
