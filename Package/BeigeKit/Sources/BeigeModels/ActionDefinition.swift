import Foundation

/// A field in a C++ action struct (e.g. `std::string text` in `struct NotesChanged`).
public struct CppField: Codable, Equatable, Sendable {
  public var name: String
  public var cppType: String

  public init(name: String, cppType: String) {
    self.name = name
    self.cppType = cppType
  }
}

/// An action that a view component can trigger.
///
/// When linked to a C++ source file, `cppTypeName` holds the struct name
/// (e.g. "Increment") and `cppFields` holds any payload fields.
public struct ActionDefinition: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var description: String
  public var cppTypeName: String
  public var cppFields: [CppField]

  /// When set (e.g. `"Lists"`), the action belongs to a child reducer namespace.
  /// Generated code will use `makeAppAction(Namespace::ActionType{})`.
  public var reducerNamespace: String?

  public init(
    id: String = UUID().uuidString,
    description: String = "",
    cppTypeName: String = "",
    cppFields: [CppField] = [],
    reducerNamespace: String? = nil
  ) {
    self.id = id
    self.description = description
    self.cppTypeName = cppTypeName
    self.cppFields = cppFields
    self.reducerNamespace = reducerNamespace
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try container.decode(String.self, forKey: .id)
    self.description = try container.decode(String.self, forKey: .description)
    self.cppTypeName = try container.decodeIfPresent(String.self, forKey: .cppTypeName) ?? ""
    self.cppFields = try container.decodeIfPresent([CppField].self, forKey: .cppFields) ?? []
    self.reducerNamespace =
      try container.decodeIfPresent(String.self, forKey: .reducerNamespace)
  }
}
