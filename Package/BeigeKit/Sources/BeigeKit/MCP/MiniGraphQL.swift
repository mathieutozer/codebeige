import Foundation

/// Just enough GraphQL to serve Code Beige's sample APIs to Classic apps and to
/// Code Beige's own GraphiQL, schema fetching and codegen: queries and mutations
/// with variables, aliases, fragments, `__typename` and introspection.
///
/// Values are plain dictionaries, arrays and scalars. A dictionary's
/// `"__typename"` names its schema type; a field whose value is a
/// `MiniGraphQL.Resolver` is called with the field's arguments.
enum MiniGraphQL {
  typealias Resolver = ([String: Any]) -> Any?

  struct Failure: Error {
    let message: String
  }

  // MARK: - Schema

  struct Field {
    let name: String
    let type: String
    let arguments: [(name: String, type: String)]
    let description: String?

    init(_ name: String, _ type: String, arguments: [(name: String, type: String)] = [], _ description: String? = nil) {
      self.name = name
      self.type = type
      self.arguments = arguments
      self.description = description
    }
  }

  enum TypeDefinition {
    case object(String, [Field], description: String? = nil)
    case enumeration(String, [String], description: String? = nil)

    var name: String {
      switch self {
      case .object(let name, _, _), .enumeration(let name, _, _): name
      }
    }
  }

  struct Schema {
    let query: String
    let mutation: String?
    let types: [TypeDefinition]

    private static let scalars = ["String", "Boolean", "ID", "Int", "Float"]

    func fields(of typeName: String) -> [Field]? {
      for case .object(let name, let fields, _) in types where name == typeName { return fields }
      return nil
    }

    /// The `__schema` value the standard introspection query selects from.
    var introspection: [String: Any] {
      var all = types.map(describe)
      all += Self.scalars.map { ["__typename": "__Type", "kind": "SCALAR", "name": $0, "description": NSNull(), "fields": NSNull(),
        "inputFields": NSNull(), "interfaces": NSNull(), "enumValues": NSNull(), "possibleTypes": NSNull(), "specifiedByURL": NSNull()] }
      return [
        "__typename": "__Schema",
        "description": NSNull(),
        "queryType": ["__typename": "__Type", "name": query, "kind": "OBJECT"],
        "mutationType": mutation.map { ["__typename": "__Type", "name": $0, "kind": "OBJECT"] as Any } ?? NSNull(),
        "subscriptionType": NSNull(),
        "types": all,
        "directives": [Any](),
      ]
    }

    func introspectType(named name: String) -> Any? {
      (introspection["types"] as? [[String: Any]])?.first { $0["name"] as? String == name }
    }

    private func describe(_ type: TypeDefinition) -> [String: Any] {
      var result: [String: Any] = ["__typename": "__Type", "name": type.name, "inputFields": NSNull(), "possibleTypes": NSNull(),
        "specifiedByURL": NSNull()]
      switch type {
      case .object(_, let fields, let description):
        result["kind"] = "OBJECT"
        result["description"] = description ?? NSNull()
        result["interfaces"] = [Any]()
        result["enumValues"] = NSNull()
        result["fields"] = fields.map { field -> [String: Any] in
          [
            "__typename": "__Field", "name": field.name, "description": field.description ?? NSNull(),
            "type": typeReference(field.type), "isDeprecated": false, "deprecationReason": NSNull(),
            "args": field.arguments.map { argument -> [String: Any] in
              ["__typename": "__InputValue", "name": argument.name, "description": NSNull(), "type": typeReference(argument.type),
               "defaultValue": NSNull(), "isDeprecated": false, "deprecationReason": NSNull()]
            },
          ]
        }
      case .enumeration(_, let values, let description):
        result["kind"] = "ENUM"
        result["description"] = description ?? NSNull()
        result["fields"] = NSNull()
        result["interfaces"] = NSNull()
        result["enumValues"] = values.map {
          ["__typename": "__EnumValue", "name": $0, "description": NSNull(), "isDeprecated": false, "deprecationReason": NSNull()]
        }
      }
      return result
    }

    /// `[Message!]!` → nested NON_NULL / LIST / named references.
    private func typeReference(_ notation: String) -> [String: Any] {
      if notation.hasSuffix("!") {
        return ["__typename": "__Type", "kind": "NON_NULL", "name": NSNull(), "ofType": typeReference(String(notation.dropLast()))]
      }
      if notation.hasPrefix("[") && notation.hasSuffix("]") {
        return ["__typename": "__Type", "kind": "LIST", "name": NSNull(), "ofType": typeReference(String(notation.dropFirst().dropLast()))]
      }
      let isEnum = types.contains { if case .enumeration(notation, _, _) = $0 { true } else { false } }
      let kind = Self.scalars.contains(notation) ? "SCALAR" : (isEnum ? "ENUM" : "OBJECT")
      return ["__typename": "__Type", "kind": kind, "name": notation, "ofType": NSNull()]
    }
  }

  // MARK: - Execution

  /// Executes a GraphQL request body (`query`, `variables`, `operationName`)
  /// and returns the response object.
  @MainActor
  static func execute(
    _ body: [String: Any],
    schema: Schema,
    resolve: @MainActor (_ operation: String, _ field: String, _ arguments: [String: Any]) async throws -> Any?
  ) async -> [String: Any] {
    guard let source = body["query"] as? String else { return ["errors": [["message": "Expected a GraphQL query."]]] }
    let variables = body["variables"] as? [String: Any] ?? [:]
    do {
      var parser = Parser(source)
      let document = try parser.document()
      let name = body["operationName"] as? String
      let candidates = document.operations.filter { name == nil || $0.name == name }
      guard candidates.count == 1, let operation = candidates.first else {
        throw Failure(message: name.map { "Unknown operation \($0)." } ?? "Name the operation to run.")
      }
      let rootType = operation.kind == "mutation" ? schema.mutation : schema.query
      guard let rootType else { throw Failure(message: "This API has no \(operation.kind)s.") }
      let executor = Executor(schema: schema, fragments: document.fragments, variables: variables)
      var data: [String: Any] = [:]
      // Mutations run in order; queries may too, the values are cheap.
      for field in try executor.collect(operation.selections, typeName: rootType) {
        let key = field.alias ?? field.name
        let arguments = try field.arguments.mapValues { try $0.resolved(variables) }
        let value: Any?
        switch field.name {
        case "__typename": value = rootType
        case "__schema": value = schema.introspection
        case "__type": value = (arguments["name"] as? String).flatMap(schema.introspectType)
        default:
          guard schema.fields(of: rootType)?.contains(where: { $0.name == field.name }) == true else {
            throw Failure(message: "Cannot query field \"\(field.name)\" on type \"\(rootType)\".")
          }
          value = try await resolve(operation.kind, field.name, arguments)
        }
        data[key] = try executor.complete(value, field.selections)
      }
      return ["data": data]
    } catch let failure as Failure {
      return ["data": NSNull(), "errors": [["message": failure.message]]]
    } catch {
      return ["data": NSNull(), "errors": [["message": error.localizedDescription]]]
    }
  }

  private struct Executor {
    let schema: Schema
    let fragments: [String: Fragment]
    let variables: [String: Any]

    /// Flattens fragment spreads and inline fragments into fields.
    func collect(_ selections: [Selection], typeName: String?) throws -> [FieldSelection] {
      var result: [FieldSelection] = []
      for selection in selections {
        switch selection {
        case .field(let field):
          result.append(field)
        case .fragmentSpread(let name):
          guard let fragment = fragments[name] else { throw Failure(message: "Unknown fragment \(name).") }
          if typeName == nil || fragment.typeCondition == typeName || fragment.typeCondition.hasPrefix("__") {
            result += try collect(fragment.selections, typeName: typeName)
          }
        case .inlineFragment(let condition, let inner):
          if condition == nil || typeName == nil || condition == typeName {
            result += try collect(inner, typeName: typeName)
          }
        }
      }
      return result
    }

    func complete(_ value: Any?, _ selections: [Selection]) throws -> Any {
      guard let value, !(value is NSNull) else { return NSNull() }
      if let list = value as? [Any] { return try list.map { try complete($0, selections) } }
      guard let object = value as? [String: Any] else { return value }
      if selections.isEmpty { return NSNull() }
      let typeName = object["__typename"] as? String
      let known = typeName.flatMap(schema.fields(of:))
      var result: [String: Any] = [:]
      for field in try collect(selections, typeName: typeName) {
        let key = field.alias ?? field.name
        if field.name == "__typename" {
          result[key] = typeName ?? NSNull()
          continue
        }
        if let known, !known.contains(where: { $0.name == field.name }) {
          throw Failure(message: "Cannot query field \"\(field.name)\" on type \"\(typeName ?? "")\".")
        }
        var fieldValue = object[field.name]
        if let resolver = fieldValue as? Resolver {
          fieldValue = resolver(try field.arguments.mapValues { try $0.resolved(variables) })
        }
        result[key] = try complete(fieldValue, field.selections)
      }
      return result
    }
  }

  // MARK: - Documents

  struct Document {
    var operations: [Operation] = []
    var fragments: [String: Fragment] = [:]
  }

  struct Operation {
    let kind: String
    let name: String?
    let selections: [Selection]
  }

  struct Fragment {
    let typeCondition: String
    let selections: [Selection]
  }

  struct FieldSelection {
    let alias: String?
    let name: String
    let arguments: [String: Value]
    let selections: [Selection]
  }

  indirect enum Selection {
    case field(FieldSelection)
    case fragmentSpread(String)
    case inlineFragment(String?, [Selection])
  }

  indirect enum Value {
    case variable(String)
    case literal(Any)
    case list([Value])
    case object([String: Value])

    func resolved(_ variables: [String: Any]) throws -> Any {
      switch self {
      case .variable(let name): return variables[name] ?? NSNull()
      case .literal(let value): return value
      case .list(let values): return try values.map { try $0.resolved(variables) }
      case .object(let fields): return try fields.mapValues { try $0.resolved(variables) }
      }
    }
  }

  // MARK: - Parser

  private struct Parser {
    private let characters: [Character]
    private var index = 0

    init(_ source: String) {
      characters = Array(source)
    }

    mutating func document() throws -> Document {
      var document = Document()
      while true {
        skipIgnored()
        guard index < characters.count else { break }
        if peek("{") {
          document.operations.append(Operation(kind: "query", name: nil, selections: try selectionSet()))
          continue
        }
        let keyword = try name()
        switch keyword {
        case "query", "mutation":
          skipIgnored()
          let operationName = isNameStart ? try name() : nil
          skipIgnored()
          if peek("(") { try skipBalanced("(", ")") }  // variable definitions; values come from `variables`
          try skipDirectives()
          document.operations.append(Operation(kind: keyword, name: operationName, selections: try selectionSet()))
        case "fragment":
          let fragmentName = try name()
          guard try name() == "on" else { throw Failure(message: "Expected \"on\" in fragment \(fragmentName).") }
          let condition = try name()
          try skipDirectives()
          document.fragments[fragmentName] = Fragment(typeCondition: condition, selections: try selectionSet())
        case "subscription":
          throw Failure(message: "This API has no subscriptions.")
        default:
          throw Failure(message: "Unexpected \"\(keyword)\".")
        }
      }
      return document
    }

    private mutating func selectionSet() throws -> [Selection] {
      try expect("{")
      var selections: [Selection] = []
      while true {
        skipIgnored()
        if peek("}") { index += 1; return selections }
        if peek("...") {
          index += 3
          skipIgnored()
          if isNameStart {
            let word = try name()
            if word == "on" {
              let condition = try name()
              try skipDirectives()
              selections.append(.inlineFragment(condition, try selectionSet()))
            } else {
              try skipDirectives()
              selections.append(.fragmentSpread(word))
            }
          } else {
            try skipDirectives()
            selections.append(.inlineFragment(nil, try selectionSet()))
          }
          continue
        }
        var fieldName = try name()
        var alias: String?
        skipIgnored()
        if peek(":") {
          index += 1
          alias = fieldName
          fieldName = try name()
        }
        var arguments: [String: Value] = [:]
        skipIgnored()
        if peek("(") {
          index += 1
          while true {
            skipIgnored()
            if peek(")") { index += 1; break }
            let argument = try name()
            try expect(":")
            arguments[argument] = try value()
          }
        }
        try skipDirectives()
        skipIgnored()
        let inner = peek("{") ? try selectionSet() : []
        selections.append(.field(FieldSelection(alias: alias, name: fieldName, arguments: arguments, selections: inner)))
      }
    }

    private mutating func value() throws -> Value {
      skipIgnored()
      guard index < characters.count else { throw Failure(message: "Expected a value.") }
      let character = characters[index]
      if character == "$" {
        index += 1
        return .variable(try name())
      }
      if character == "\"" { return .literal(try string()) }
      if character == "[" {
        index += 1
        var values: [Value] = []
        while true {
          skipIgnored()
          if peek("]") { index += 1; return .list(values) }
          values.append(try value())
        }
      }
      if character == "{" {
        index += 1
        var fields: [String: Value] = [:]
        while true {
          skipIgnored()
          if peek("}") { index += 1; return .object(fields) }
          let key = try name()
          try expect(":")
          fields[key] = try value()
        }
      }
      if character == "-" || character.isNumber {
        var text = ""
        while index < characters.count, characters[index].isNumber || "-+.eE".contains(characters[index]) {
          text.append(characters[index])
          index += 1
        }
        if let integer = Int(text) { return .literal(integer) }
        if let number = Double(text) { return .literal(number) }
        throw Failure(message: "Invalid number \(text).")
      }
      let word = try name()
      switch word {
      case "true": return .literal(true)
      case "false": return .literal(false)
      case "null": return .literal(NSNull())
      default: return .literal(word)  // enum value
      }
    }

    private mutating func string() throws -> String {
      if peek("\"\"\"") {
        index += 3
        var text = ""
        while index < characters.count, !peek("\"\"\"") {
          text.append(characters[index])
          index += 1
        }
        try expect("\"\"\"")
        return text
      }
      index += 1
      var text = ""
      while index < characters.count, characters[index] != "\"" {
        var character = characters[index]
        index += 1
        if character == "\\", index < characters.count {
          let escaped = characters[index]
          index += 1
          switch escaped {
          case "n": character = "\n"
          case "t": character = "\t"
          case "r": character = "\r"
          case "u":
            let hex = String(characters[index..<min(index + 4, characters.count)])
            index += 4
            character = Character(UnicodeScalar(UInt32(hex, radix: 16) ?? 0x3F) ?? "?")
          default: character = escaped
          }
        }
        text.append(character)
      }
      try expect("\"")
      return text
    }

    private mutating func skipDirectives() throws {
      skipIgnored()
      while peek("@") {
        index += 1
        _ = try name()
        skipIgnored()
        if peek("(") { try skipBalanced("(", ")") }
        skipIgnored()
      }
    }

    private mutating func skipBalanced(_ open: Character, _ close: Character) throws {
      var depth = 0
      repeat {
        guard index < characters.count else { throw Failure(message: "Expected \"\(close)\".") }
        if characters[index] == "\"" { _ = try string(); continue }
        if characters[index] == open { depth += 1 }
        if characters[index] == close { depth -= 1 }
        index += 1
      } while depth > 0
    }

    private var isNameStart: Bool {
      index < characters.count && (characters[index] == "_" || characters[index].isLetter)
    }

    private mutating func name() throws -> String {
      skipIgnored()
      guard isNameStart else {
        throw Failure(message: index < characters.count ? "Unexpected \"\(characters[index])\"." : "Unexpected end of query.")
      }
      var text = ""
      while index < characters.count, characters[index] == "_" || characters[index].isLetter || characters[index].isNumber {
        text.append(characters[index])
        index += 1
      }
      return text
    }

    private func peek(_ text: String) -> Bool {
      let token = Array(text)
      return index + token.count <= characters.count && Array(characters[index..<index + token.count]) == token
    }

    private mutating func expect(_ text: String) throws {
      skipIgnored()
      guard peek(text) else { throw Failure(message: "Expected \"\(text)\".") }
      index += text.count
    }

    /// Whitespace, commas and comments are insignificant in GraphQL.
    private mutating func skipIgnored() {
      while index < characters.count {
        let character = characters[index]
        if character == "#" {
          while index < characters.count, !characters[index].isNewline { index += 1 }
        } else if character.isWhitespace || character == "," || character == "\u{FEFF}" {
          index += 1
        } else {
          return
        }
      }
    }
  }
}
