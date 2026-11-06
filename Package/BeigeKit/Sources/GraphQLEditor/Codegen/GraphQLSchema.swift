import Foundation

// MARK: - Schema Types

/// Represents a GraphQL schema parsed from SDL or introspection JSON
struct GraphQLSchema: Equatable {
  var types: [String: GraphQLType]
  var queryType: String?
  var mutationType: String?
  var subscriptionType: String?

  init() {
    self.types = [:]
  }

  func type(named name: String) -> GraphQLType? {
    types[name]
  }
}

struct GraphQLType: Equatable {
  let name: String
  let kind: TypeKind
  var fields: [GraphQLField]
  var enumValues: [String]?
  var description: String? = nil

  enum TypeKind: String {
    case object = "OBJECT"
    case interface = "INTERFACE"
    case union = "UNION"
    case scalar = "SCALAR"
    case `enum` = "ENUM"
    case inputObject = "INPUT_OBJECT"
  }
}

struct GraphQLField: Equatable {
  let name: String
  let type: GraphQLTypeRef
  let arguments: [GraphQLArgument]
  var description: String? = nil
}

struct GraphQLArgument: Equatable {
  let name: String
  let type: GraphQLTypeRef
  var description: String? = nil
}

/// Type reference (handles nullability and lists)
indirect enum GraphQLTypeRef: Equatable {
  case named(String)
  case nonNull(GraphQLTypeRef)
  case list(GraphQLTypeRef)

  var namedType: String {
    switch self {
    case .named(let name): return name
    case .nonNull(let inner): return inner.namedType
    case .list(let inner): return inner.namedType
    }
  }

  var isNonNull: Bool {
    if case .nonNull = self { return true }
    return false
  }

  var isList: Bool {
    switch self {
    case .list: return true
    case .nonNull(let inner): return inner.isList
    default: return false
    }
  }

  /// As written in GraphQL, e.g. `[Film!]!`.
  var displayName: String {
    switch self {
    case .named(let name): return name
    case .nonNull(let inner): return inner.displayName + "!"
    case .list(let inner): return "[" + inner.displayName + "]"
    }
  }
}

// MARK: - Schema Parsing

extension GraphQLSchema {
  /// Parse from introspection JSON
  static func fromIntrospection(_ data: Data) throws -> GraphQLSchema {
    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    guard
      let schemaData = (json?["data"] as? [String: Any])?["__schema"] as? [String: Any]
        ?? json?["__schema"] as? [String: Any]
    else {
      throw CodegenError.invalidSchema("Missing __schema in introspection")
    }

    var schema = GraphQLSchema()

    // Parse types
    if let types = schemaData["types"] as? [[String: Any]] {
      for typeData in types {
        if let type = parseType(typeData) {
          schema.types[type.name] = type
        }
      }
    }

    // Get root type names
    if let queryType = schemaData["queryType"] as? [String: Any] {
      schema.queryType = queryType["name"] as? String
    }
    if let mutationType = schemaData["mutationType"] as? [String: Any] {
      schema.mutationType = mutationType["name"] as? String
    }
    if let subscriptionType = schemaData["subscriptionType"] as? [String: Any] {
      schema.subscriptionType = subscriptionType["name"] as? String
    }

    return schema
  }

  /// Parse from SDL (Schema Definition Language)
  static func fromSDL(_ source: String) throws -> GraphQLSchema {
    let parser = SDLParser(source: source)
    return try parser.parse()
  }

  private static func parseType(_ data: [String: Any]) -> GraphQLType? {
    guard let name = data["name"] as? String,
      let kindString = data["kind"] as? String,
      let kind = GraphQLType.TypeKind(rawValue: kindString)
    else {
      return nil
    }

    // Skip built-in types
    if name.hasPrefix("__") { return nil }

    var fields: [GraphQLField] = []
    if let fieldsData = data["fields"] as? [[String: Any]] {
      fields = fieldsData.compactMap { parseField($0) }
    } else if let inputData = data["inputFields"] as? [[String: Any]] {
      fields = inputData.compactMap { parseField($0) }
    }

    var enumValues: [String]?
    if let enumData = data["enumValues"] as? [[String: Any]] {
      enumValues = enumData.compactMap { $0["name"] as? String }
    }

    return GraphQLType(
      name: name, kind: kind, fields: fields, enumValues: enumValues,
      description: data["description"] as? String)
  }

  private static func parseField(_ data: [String: Any]) -> GraphQLField? {
    guard let name = data["name"] as? String,
      let typeData = data["type"] as? [String: Any],
      let type = parseTypeRef(typeData)
    else {
      return nil
    }

    var arguments: [GraphQLArgument] = []
    if let argsData = data["args"] as? [[String: Any]] {
      arguments = argsData.compactMap { argData in
        guard let argName = argData["name"] as? String,
          let argTypeData = argData["type"] as? [String: Any],
          let argType = parseTypeRef(argTypeData)
        else {
          return nil
        }
        return GraphQLArgument(name: argName, type: argType, description: argData["description"] as? String)
      }
    }

    return GraphQLField(name: name, type: type, arguments: arguments, description: data["description"] as? String)
  }

  private static func parseTypeRef(_ data: [String: Any]) -> GraphQLTypeRef? {
    guard let kind = data["kind"] as? String else { return nil }

    switch kind {
    case "NON_NULL":
      guard let ofType = data["ofType"] as? [String: Any],
        let inner = parseTypeRef(ofType)
      else { return nil }
      return .nonNull(inner)
    case "LIST":
      guard let ofType = data["ofType"] as? [String: Any],
        let inner = parseTypeRef(ofType)
      else { return nil }
      return .list(inner)
    default:
      guard let name = data["name"] as? String else { return nil }
      return .named(name)
    }
  }
}

// MARK: - Simple SDL Parser

class SDLParser {
  private let source: String
  private var index: String.Index

  init(source: String) {
    self.source = source
    self.index = source.startIndex
  }

  func parse() throws -> GraphQLSchema {
    var schema = GraphQLSchema()

    while !isAtEnd {
      skipWhitespaceAndComments()
      if isAtEnd { break }

      if check("type ") {
        let type = try parseObjectType()
        schema.types[type.name] = type
      } else if check("enum ") {
        let type = try parseEnumType()
        schema.types[type.name] = type
      } else if check("scalar ") {
        let type = try parseScalarType()
        schema.types[type.name] = type
      } else if check("input ") {
        let type = try parseInputType()
        schema.types[type.name] = type
      } else if check("schema ") {
        let (query, mutation) = try parseSchemaDefinition()
        schema.queryType = query
        schema.mutationType = mutation
      } else {
        // Skip unknown tokens
        advance()
      }
    }

    return schema
  }

  private var isAtEnd: Bool { index >= source.endIndex }
  private var current: Character { source[index] }

  private func advance() {
    if !isAtEnd { index = source.index(after: index) }
  }

  private func check(_ prefix: String) -> Bool {
    source[index...].hasPrefix(prefix)
  }

  private func skipWhitespaceAndComments() {
    while !isAtEnd {
      if current.isWhitespace {
        advance()
      } else if current == "#" {
        // Skip comment line
        while !isAtEnd && current != "\n" { advance() }
      } else {
        break
      }
    }
  }

  private func readIdentifier() -> String {
    var result = ""
    while !isAtEnd && (current.isLetter || current.isNumber || current == "_") {
      result.append(current)
      advance()
    }
    return result
  }

  private func expect(_ s: String) throws {
    for c in s {
      guard !isAtEnd && current == c else {
        throw CodegenError.parseError("Expected '\(s)'")
      }
      advance()
    }
  }

  private func parseObjectType() throws -> GraphQLType {
    try expect("type ")
    skipWhitespaceAndComments()
    let name = readIdentifier()
    skipWhitespaceAndComments()

    // Skip implements
    if check("implements ") {
      while !isAtEnd && current != "{" { advance() }
    }

    let fields = try parseFieldDefinitions()
    return GraphQLType(name: name, kind: .object, fields: fields, enumValues: nil)
  }

  private func parseEnumType() throws -> GraphQLType {
    try expect("enum ")
    skipWhitespaceAndComments()
    let name = readIdentifier()
    skipWhitespaceAndComments()
    try expect("{")

    var values: [String] = []
    while !isAtEnd && current != "}" {
      skipWhitespaceAndComments()
      if current == "}" { break }
      let value = readIdentifier()
      if value.isEmpty {
        advance()
        continue
      }
      values.append(value)
      skipWhitespaceAndComments()
    }
    try expect("}")

    return GraphQLType(name: name, kind: .enum, fields: [], enumValues: values)
  }

  private func parseScalarType() throws -> GraphQLType {
    try expect("scalar ")
    skipWhitespaceAndComments()
    let name = readIdentifier()
    return GraphQLType(name: name, kind: .scalar, fields: [], enumValues: nil)
  }

  private func parseInputType() throws -> GraphQLType {
    try expect("input ")
    skipWhitespaceAndComments()
    let name = readIdentifier()
    skipWhitespaceAndComments()
    let fields = try parseFieldDefinitions()
    return GraphQLType(name: name, kind: .inputObject, fields: fields, enumValues: nil)
  }

  private func parseFieldDefinitions() throws -> [GraphQLField] {
    try expect("{")
    var fields: [GraphQLField] = []

    while !isAtEnd && current != "}" {
      skipWhitespaceAndComments()
      if current == "}" { break }

      let fieldName = readIdentifier()
      if fieldName.isEmpty {
        // Skip unknown character to avoid infinite loop
        advance()
        continue
      }

      // Parse arguments if present
      var arguments: [GraphQLArgument] = []
      skipWhitespaceAndComments()
      if current == "(" {
        arguments = try parseArgumentDefinitions()
      }

      skipWhitespaceAndComments()
      try expect(":")
      skipWhitespaceAndComments()

      let type = try parseTypeRef()
      fields.append(GraphQLField(name: fieldName, type: type, arguments: arguments))
      skipWhitespaceAndComments()
    }

    try expect("}")
    return fields
  }

  private func parseArgumentDefinitions() throws -> [GraphQLArgument] {
    try expect("(")
    var args: [GraphQLArgument] = []

    while !isAtEnd && current != ")" {
      skipWhitespaceAndComments()
      if current == ")" { break }

      let argName = readIdentifier()
      skipWhitespaceAndComments()
      try expect(":")
      skipWhitespaceAndComments()
      let argType = try parseTypeRef()
      args.append(GraphQLArgument(name: argName, type: argType))

      skipWhitespaceAndComments()
      if current == "," { advance() }
    }

    try expect(")")
    return args
  }

  private func parseTypeRef() throws -> GraphQLTypeRef {
    skipWhitespaceAndComments()

    var type: GraphQLTypeRef

    if current == "[" {
      advance()
      let inner = try parseTypeRef()
      skipWhitespaceAndComments()
      try expect("]")
      type = .list(inner)
    } else {
      let name = readIdentifier()
      type = .named(name)
    }

    skipWhitespaceAndComments()
    if !isAtEnd && current == "!" {
      advance()
      type = .nonNull(type)
    }

    return type
  }

  private func parseSchemaDefinition() throws -> (query: String?, mutation: String?) {
    try expect("schema ")
    skipWhitespaceAndComments()
    try expect("{")

    var query: String?
    var mutation: String?

    while !isAtEnd && current != "}" {
      skipWhitespaceAndComments()
      if current == "}" { break }

      let key = readIdentifier()
      if key.isEmpty {
        advance()
        continue
      }

      skipWhitespaceAndComments()
      try expect(":")
      skipWhitespaceAndComments()
      let value = readIdentifier()

      if key == "query" { query = value }
      if key == "mutation" { mutation = value }
      skipWhitespaceAndComments()
    }

    try expect("}")
    return (query, mutation)
  }
}
