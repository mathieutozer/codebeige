import Foundation

// MARK: - Operation Types

/// A parsed GraphQL document containing operations and fragments
struct GraphQLDocument {
  var fragments: [FragmentDefinition]
  var operations: [OperationDefinition]

  init() {
    fragments = []
    operations = []
  }
}

struct FragmentDefinition {
  let name: String
  let onType: String
  let selections: [Selection]
  let sourceFile: String
}

struct OperationDefinition {
  let name: String?
  let operationType: OperationType
  let variables: [VariableDefinition]
  let selections: [Selection]
  let sourceFile: String

  enum OperationType: String {
    case query
    case mutation
    case subscription
  }
}

struct VariableDefinition {
  let name: String
  let type: GraphQLTypeRef
  let defaultValue: String?
  /// Directives as written. `@utf8` on a String variable sends it as the
  /// UTF-8 it already is, e.g. text read from the cache with getUTF8String,
  /// rather than converting it from Mac OS Roman.
  var directives: [String] = []

  var isUTF8: Bool { directives.contains("@utf8") }
  var serverDirectives: [String] { directives.filter { !FieldSelection.clientDirectives.contains($0) } }
}

indirect enum Selection {
  case field(FieldSelection)
  case fragmentSpread(String)
  case inlineFragment(onType: String?, selections: [Selection])
}

struct FieldSelection {
  let name: String
  let alias: String?
  let arguments: [Argument]
  let selections: [Selection]
  /// Directives as written, e.g. "@include(if: $x)". Client ones (see
  /// `clientDirectives`) shape the generated C++ and never reach the server.
  var directives: [String] = []

  var responseName: String { alias ?? name }

  /// `@utf8`: read this string as UTF-8 rather than Mac OS Roman, for text the
  /// app passes on rather than shows in TextEdit, like an emoji.
  static let clientDirectives: Set<String> = ["@utf8"]
  var isUTF8: Bool { directives.contains("@utf8") }
  var serverDirectives: [String] { directives.filter { !Self.clientDirectives.contains($0) } }
}

struct Argument {
  let name: String
  let value: ArgumentValue
}

enum ArgumentValue {
  case variable(String)
  case intValue(Int)
  case floatValue(Double)
  case stringValue(String)
  case boolValue(Bool)
  case nullValue
  case enumValue(String)
  case listValue([ArgumentValue])
  case objectValue([(String, ArgumentValue)])
}

// MARK: - Operations Parser

class OperationsParser {
  private let source: String
  private var index: String.Index
  private let sourceFile: String

  init(source: String, sourceFile: String) {
    self.source = source
    self.sourceFile = sourceFile
    self.index = source.startIndex
  }

  func parse() throws -> GraphQLDocument {
    var document = GraphQLDocument()

    while !isAtEnd {
      skipWhitespaceAndComments()
      if isAtEnd { break }

      if check("fragment ") {
        let fragment = try parseFragment()
        document.fragments.append(fragment)
      } else if check("query") {
        let op = try parseOperation(.query)
        document.operations.append(op)
      } else if check("mutation") {
        let op = try parseOperation(.mutation)
        document.operations.append(op)
      } else if check("subscription") {
        let op = try parseOperation(.subscription)
        document.operations.append(op)
      } else if current == "{" {
        // Anonymous query
        let op = try parseOperation(.query, anonymous: true)
        document.operations.append(op)
      } else {
        advance()
      }
    }

    return document
  }

  // MARK: - Parser Helpers

  private var isAtEnd: Bool { index >= source.endIndex }
  private var current: Character { source[index] }

  private func peek(_ offset: Int = 1) -> Character? {
    let targetIndex = source.index(index, offsetBy: offset, limitedBy: source.endIndex)
    guard let idx = targetIndex, idx < source.endIndex else { return nil }
    return source[idx]
  }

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
    skipWhitespaceAndComments()
    for c in s {
      guard !isAtEnd && current == c else {
        throw CodegenError.parseError("Expected '\(s)' at position \(index)")
      }
      advance()
    }
  }

  // MARK: - Fragment Parsing

  private func parseFragment() throws -> FragmentDefinition {
    try expect("fragment ")
    skipWhitespaceAndComments()

    let name = readIdentifier()
    skipWhitespaceAndComments()

    try expect("on ")
    skipWhitespaceAndComments()

    let onType = readIdentifier()
    skipWhitespaceAndComments()

    let selections = try parseSelectionSet()

    return FragmentDefinition(
      name: name,
      onType: onType,
      selections: selections,
      sourceFile: sourceFile
    )
  }

  // MARK: - Operation Parsing

  private func parseOperation(_ type: OperationDefinition.OperationType, anonymous: Bool = false)
    throws -> OperationDefinition
  {
    var name: String?
    var variables: [VariableDefinition] = []

    if !anonymous {
      try expect(type.rawValue)
      skipWhitespaceAndComments()

      // Check for operation name
      if !isAtEnd && current != "(" && current != "{" {
        name = readIdentifier()
        skipWhitespaceAndComments()
      }

      // Check for variables
      if !isAtEnd && current == "(" {
        variables = try parseVariableDefinitions()
        skipWhitespaceAndComments()
      }
    }

    let selections = try parseSelectionSet()

    return OperationDefinition(
      name: name,
      operationType: type,
      variables: variables,
      selections: selections,
      sourceFile: sourceFile
    )
  }

  private func parseVariableDefinitions() throws -> [VariableDefinition] {
    try expect("(")
    var variables: [VariableDefinition] = []

    while !isAtEnd && current != ")" {
      skipWhitespaceAndComments()
      if current == ")" { break }

      try expect("$")
      let name = readIdentifier()
      skipWhitespaceAndComments()
      try expect(":")
      skipWhitespaceAndComments()

      let type = try parseTypeRef()

      var defaultValue: String?
      skipWhitespaceAndComments()
      if current == "=" {
        advance()
        skipWhitespaceAndComments()
        defaultValue = try parseValueAsString()
      }

      skipWhitespaceAndComments()
      let directives = parseDirectives()

      variables.append(VariableDefinition(name: name, type: type, defaultValue: defaultValue, directives: directives))
      skipWhitespaceAndComments()

      if current == "," { advance() }
    }

    try expect(")")
    return variables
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

  // MARK: - Selection Set Parsing

  private func parseSelectionSet() throws -> [Selection] {
    try expect("{")
    var selections: [Selection] = []

    while !isAtEnd && current != "}" {
      skipWhitespaceAndComments()
      if current == "}" { break }

      let selection = try parseSelection()
      selections.append(selection)
      skipWhitespaceAndComments()
    }

    try expect("}")
    return selections
  }

  private func parseSelection() throws -> Selection {
    skipWhitespaceAndComments()

    if check("...") {
      advance()
      advance()
      advance()
      skipWhitespaceAndComments()

      if check("on ") {
        // Inline fragment
        try expect("on ")
        skipWhitespaceAndComments()
        let onType = readIdentifier()
        skipWhitespaceAndComments()
        let selections = try parseSelectionSet()
        return .inlineFragment(onType: onType, selections: selections)
      } else if current == "{" {
        // Inline fragment without type condition
        let selections = try parseSelectionSet()
        return .inlineFragment(onType: nil, selections: selections)
      } else {
        // Fragment spread
        let fragmentName = readIdentifier()
        return .fragmentSpread(fragmentName)
      }
    }

    // Field
    return .field(try parseField())
  }

  private func parseField() throws -> FieldSelection {
    let firstIdent = readIdentifier()
    skipWhitespaceAndComments()

    var name: String
    var alias: String?

    if current == ":" {
      // This was an alias
      advance()
      skipWhitespaceAndComments()
      alias = firstIdent
      name = readIdentifier()
      skipWhitespaceAndComments()
    } else {
      name = firstIdent
    }

    // Arguments
    var arguments: [Argument] = []
    if current == "(" {
      arguments = try parseArguments()
      skipWhitespaceAndComments()
    }

    let directives = parseDirectives()

    // Nested selections
    var selections: [Selection] = []
    if current == "{" {
      selections = try parseSelectionSet()
    }

    return FieldSelection(name: name, alias: alias, arguments: arguments, selections: selections, directives: directives)
  }

  /// Directives: kept as written, arguments and all.
  private func parseDirectives() -> [String] {
    var directives: [String] = []
    while current == "@" {
      var directive = "@"
      advance()
      directive += readIdentifier()
      skipWhitespaceAndComments()
      if current == "(" {
        var depth = 0
        repeat {
          if current == "(" { depth += 1 }
          if current == ")" { depth -= 1 }
          directive.append(current)
          advance()
        } while !isAtEnd && depth > 0
        skipWhitespaceAndComments()
      }
      directives.append(directive)
    }
    return directives
  }

  private func parseArguments() throws -> [Argument] {
    try expect("(")
    var args: [Argument] = []

    while !isAtEnd && current != ")" {
      skipWhitespaceAndComments()
      if current == ")" { break }

      let name = readIdentifier()
      skipWhitespaceAndComments()
      try expect(":")
      skipWhitespaceAndComments()

      let value = try parseArgumentValue()
      args.append(Argument(name: name, value: value))

      skipWhitespaceAndComments()
      if current == "," { advance() }
    }

    try expect(")")
    return args
  }

  private func parseArgumentValue() throws -> ArgumentValue {
    skipWhitespaceAndComments()

    if current == "$" {
      advance()
      let name = readIdentifier()
      return .variable(name)
    }

    if current == "\"" {
      return .stringValue(try parseString())
    }

    if current == "[" {
      advance()
      var items: [ArgumentValue] = []
      while !isAtEnd && current != "]" {
        skipWhitespaceAndComments()
        if current == "]" { break }
        items.append(try parseArgumentValue())
        skipWhitespaceAndComments()
        if current == "," { advance() }
      }
      try expect("]")
      return .listValue(items)
    }

    if current == "{" {
      advance()
      var fields: [(String, ArgumentValue)] = []
      while !isAtEnd && current != "}" {
        skipWhitespaceAndComments()
        if current == "}" { break }
        let key = readIdentifier()
        skipWhitespaceAndComments()
        try expect(":")
        skipWhitespaceAndComments()
        let value = try parseArgumentValue()
        fields.append((key, value))
        skipWhitespaceAndComments()
        if current == "," { advance() }
      }
      try expect("}")
      return .objectValue(fields)
    }

    if current == "-" || current.isNumber {
      return try parseNumber()
    }

    // Identifier - could be boolean, null, or enum
    let ident = readIdentifier()
    switch ident {
    case "true": return .boolValue(true)
    case "false": return .boolValue(false)
    case "null": return .nullValue
    default: return .enumValue(ident)
    }
  }

  private func parseString() throws -> String {
    try expect("\"")
    var result = ""
    while !isAtEnd && current != "\"" {
      if current == "\\" {
        advance()
        if !isAtEnd {
          switch current {
          case "n": result.append("\n")
          case "t": result.append("\t")
          case "r": result.append("\r")
          case "\"": result.append("\"")
          case "\\": result.append("\\")
          default: result.append(current)
          }
          advance()
        }
      } else {
        result.append(current)
        advance()
      }
    }
    try expect("\"")
    return result
  }

  private func parseNumber() throws -> ArgumentValue {
    var numStr = ""
    if current == "-" {
      numStr.append(current)
      advance()
    }
    while !isAtEnd && (current.isNumber || current == ".") {
      numStr.append(current)
      advance()
    }
    if numStr.contains(".") {
      return .floatValue(Double(numStr) ?? 0)
    }
    return .intValue(Int(numStr) ?? 0)
  }

  private func parseValueAsString() throws -> String {
    let startIndex = index
    _ = try parseArgumentValue()
    return String(source[startIndex..<index])
  }
}

// MARK: - Document Loading

extension GraphQLDocument {
  /// Load all .graphql files from a directory
  static func load(from directory: URL) throws -> GraphQLDocument {
    var combined = GraphQLDocument()
    let fileManager = FileManager.default

    guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: nil)
    else {
      throw CodegenError.fileNotFound(directory.path)
    }

    let files = (enumerator.allObjects as? [URL] ?? [])
      .filter { $0.pathExtension == "graphql" }.sorted { $0.path < $1.path }
    let hasIndividualOperations = files.contains { file in
      [".query.graphql", ".mutation.graphql", ".fragment.graphql", ".subscription.graphql"].contains { suffix in
        file.lastPathComponent.hasSuffix(suffix)
      }
    }
    for fileURL in files {
      // Skip schema files - they should be loaded separately
      if fileURL.lastPathComponent.contains("schema") || (hasIndividualOperations && fileURL.lastPathComponent == "operations.graphql") { continue }

      fputs("  Parsing \(fileURL.lastPathComponent)...\n", stderr)
      let source = try String(contentsOf: fileURL, encoding: .utf8)
      let parser = OperationsParser(source: source, sourceFile: fileURL.lastPathComponent)
      let doc = try parser.parse()
      fputs(
        "    Found \(doc.fragments.count) fragments, \(doc.operations.count) operations\n", stderr)

      combined.fragments.append(contentsOf: doc.fragments)
      combined.operations.append(contentsOf: doc.operations)
    }

    return combined
  }
}
