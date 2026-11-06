import Foundation

/// Generates 68k-compatible C++ code from GraphQL schema and operations
class CppGenerator {
  let schema: GraphQLSchema
  let document: GraphQLDocument
  let namespace: String
  let useJSONCodable: Bool

  // Track which types we've generated to avoid duplicates
  private var generatedTypes: Set<String> = []

  // Fragment lookup
  private var fragmentsByName: [String: FragmentDefinition] = [:]

  // Connection fields found in operations for each GraphQL type
  // Key: GraphQL type name (e.g., "Film"), Value: array of ConnectionField
  private var connectionsByType: [String: [ConnectionField]] = [:]

  // Single object reference fields (e.g., homeworld on Person)
  // Key: GraphQL type name, Value: array of ObjectRefField
  private var objectRefsByType: [String: [ObjectRefField]] = [:]

  /// Represents a connection field like characterConnection.characters
  struct ConnectionField: Hashable {
    let connectionName: String  // e.g., "characterConnection"
    let innerFieldName: String  // e.g., "characters"
    let refFieldName: String  // e.g., "characterRefs" (generated C++ field name)
  }

  /// Represents a single object reference field like homeworld
  struct ObjectRefField: Hashable {
    let fieldName: String  // e.g., "homeworld"
    let refFieldName: String  // e.g., "homeworldRef" (generated C++ field name)
  }

  init(schema: GraphQLSchema, document: GraphQLDocument, namespace: String, useJSONCodable: Bool) {
    self.schema = schema
    self.document = document
    self.namespace = namespace
    self.useJSONCodable = useJSONCodable

    for fragment in document.fragments {
      fragmentsByName[fragment.name] = fragment
    }

    // Scan all operations to find connection patterns
    collectConnectionFields()
  }

  /// Scan all operations to find connection patterns for each type
  private func collectConnectionFields() {
    for operation in document.operations {
      // Operations start at the root type (use schema's actual root type names)
      let rootType: String?
      switch operation.operationType {
      case .query: rootType = schema.queryType
      case .mutation: rootType = schema.mutationType
      case .subscription: rootType = nil  // subscriptionType not tracked yet
      }
      scanSelectionsForConnections(operation.selections, onType: rootType)
    }
  }

  /// Recursively scan selections to find connection patterns and object references
  private func scanSelectionsForConnections(_ selections: [Selection], onType: String?) {
    for selection in selections {
      switch selection {
      case .field(let field):
        // Check if this is a connection field (ends with "Connection")
        if field.name.hasSuffix("Connection") {
          // Look for the inner field (e.g., "characters" inside "characterConnection")
          for innerSelection in field.selections {
            if case .field(let innerField) = innerSelection {
              // Skip edges/node pattern, look for direct array fields. Only
              // a list of objects becomes cache keys: a scalar such as
              // totalCount stays a field of the connection's own struct.
              if innerField.name != "edges" && innerField.name != "pageInfo" && !innerField.selections.isEmpty {
                // Found a connection pattern
                let refName = innerField.name + "Refs"
                let conn = ConnectionField(
                  connectionName: field.name,
                  innerFieldName: innerField.name,
                  refFieldName: refName
                )

                // Associate with the parent type if known
                if let typeName = onType {
                  if connectionsByType[typeName] == nil {
                    connectionsByType[typeName] = []
                  }
                  if !connectionsByType[typeName]!.contains(conn) {
                    connectionsByType[typeName]!.append(conn)
                  }
                }
              }
            }
          }
        } else if !field.selections.isEmpty && selectionsContainId(field.selections),
          findSchemaField(named: field.name, onType: onType)?.type.isList != true
        {
          // This is a single object reference (has nested selections with id)
          // e.g., homeworld { id name } on Person. A list of objects is
          // already a list of cache keys once normalized.
          if let typeName = onType {
            let refName = field.name + "Ref"
            let objRef = ObjectRefField(fieldName: field.name, refFieldName: refName)
            if objectRefsByType[typeName] == nil {
              objectRefsByType[typeName] = []
            }
            if !objectRefsByType[typeName]!.contains(objRef) {
              objectRefsByType[typeName]!.append(objRef)
            }
          }
        }

        // Determine the type for nested selections
        var nestedType: String? = nil
        if let schemaField = findSchemaField(named: field.name, onType: onType) {
          nestedType = schemaField.type.namedType
        }
        scanSelectionsForConnections(field.selections, onType: nestedType)

      case .fragmentSpread(let fragmentName):
        if let fragment = fragmentsByName[fragmentName] {
          // The fragment tells us the type
          scanSelectionsForConnections(fragment.selections, onType: fragment.onType)
        }

      case .inlineFragment(let typeName, let nestedSelections):
        scanSelectionsForConnections(nestedSelections, onType: typeName)
      }
    }
  }

  /// Find a field in the schema by name
  private func findSchemaField(named fieldName: String, onType typeName: String?) -> GraphQLField? {
    guard let typeName = typeName, let type = schema.type(named: typeName) else {
      return nil
    }
    return type.fields.first { $0.name == fieldName }
  }

  // MARK: - Main Generation

  struct GeneratedFiles {
    var headers: [(filename: String, content: String)] = []
    var implementations: [(filename: String, content: String)] = []
  }

  func generate() throws -> GeneratedFiles {
    var files = GeneratedFiles()

    // Generate types for each fragment
    for fragment in document.fragments {
      let (header, impl) = try generateFragment(fragment)
      files.headers.append((filename: "\(fragment.name).generated.h", content: header))
      files.implementations.append((filename: "\(fragment.name).generated.cpp", content: impl))
    }

    // Generate operation types and query strings
    let (opsHeader, opsImpl) = try generateOperations()
    if !opsHeader.isEmpty {
      files.headers.append((filename: "Operations.generated.h", content: opsHeader))
      // Only add impl file if it has content (header-only mode skips this)
      if !opsImpl.isEmpty {
        files.implementations.append((filename: "Operations.generated.cpp", content: opsImpl))
      }
    }

    // A typed wrapper per query and mutation: Variables, Data, send, read.
    for operation in document.operations {
      guard let wrapper = try generateOperationWrapper(operation), let name = operation.name else { continue }
      files.headers.append((filename: "\(name)Operation.generated.h", content: wrapper.header))
      files.implementations.append((filename: "\(name)Operation.generated.cpp", content: wrapper.impl))
    }

    // Generate a combined header that includes everything
    let combinedHeader = generateCombinedHeader(files.headers.map { $0.filename })
    files.headers.append((filename: "\(namespace).generated.h", content: combinedHeader))

    return files
  }

  // MARK: - Fragment Generation

  private func generateFragment(_ fragment: FragmentDefinition) throws -> (
    header: String, impl: String
  ) {
    guard let schemaType = schema.type(named: fragment.onType) else {
      throw CodegenError.unknownType(fragment.onType)
    }

    let structName = fragment.name
    let fields = try collectFields(fragment.selections, onType: schemaType)
    // Object fields become nested structs (or another fragment's type);
    // scalars are read as before.
    let objectFields = Set(fields.filter { if case .scalar = shape(of: $0) { return false } else { return true } }.map(\.name))
    let dependencyIncludes = try fragmentDependencies(fields).filter { $0 != structName }
      .map { "#include \"\($0).generated.h\"\n" }.joined()

    var header = """
      /*
       * \(structName).generated.h
       * Generated from \(fragment.sourceFile) - DO NOT EDIT
       */

      #pragma once

      #include "GraphQLCache.h"
      #include "GraphQLFragment.h"
      \(dependencyIncludes)#include <string>
      #include <vector>
      #include <optional>

      namespace \(namespace) {

      struct \(structName) {
          // GraphQL typename for cache keys
          static constexpr const char* __typename = "\(fragment.onType)";


      """

    let implIncludes = """
      /*
       * \(structName).generated.cpp
       * Generated from \(fragment.sourceFile) - DO NOT EDIT
       */

      #include "\(structName).generated.h"

      namespace \(namespace) {


      """

    // Generate field declarations
    var fieldNames: [String] = []
    var nestedImpls = ""
    for field in fields {
      if objectFields.contains(field.name) {
        let fieldShape = shape(of: field)
        if case .nested(let nestedName) = fieldShape {
          let nested = try nestedStruct(for: field, name: nestedName, qualified: "\(structName)::\(nestedName)", indent: "    ")
          header += nested.decl
          nestedImpls += nested.impl
        }
        header += "    \(memberType(field, shape: fieldShape)) \(cppFieldName(field.name));\n"
        fieldNames.append(field.name)
        continue
      }
      let cppType = cppType(for: field.type, nullable: !field.type.isNonNull)
      header += "    \(cppType) \(cppFieldName(field.name));\n"
      fieldNames.append(field.name)
    }

    // Get connection refs and object refs for this type
    let connections = connectionsByType[fragment.onType] ?? []
    let objectRefs = objectRefsByType[fragment.onType] ?? []

    // Generate connection ref fields
    if !connections.isEmpty {
      header += "\n    // Connection references (cache keys)\n"
      for conn in connections {
        header += "    std::vector<std::string> \(conn.refFieldName);\n"
      }
    }

    // Generate object ref fields
    if !objectRefs.isEmpty {
      header += "\n    // Object references (cache keys)\n"
      for objRef in objectRefs {
        header += "    std::optional<std::string> \(objRef.refFieldName);\n"
      }
    }

    header += "\n"

    // Generate fromCache static method declaration
    header += "    // Parse from cache\n"
    header += "    // With a cache, nested objects stored as cache keys are read too.\n"
    header += "    static std::optional<\(structName)> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);\n\n"

    // Generate toVariables for mutations
    header += "    // Convert to mutation variables\n"
    header += "    JSON::Value toVariables() const;\n\n"

    // Generate equality operators
    header += "    // Equality\n"
    header += "    bool operator==(const \(structName)& other) const;\n"
    header +=
      "    bool operator!=(const \(structName)& other) const { return !(*this == other); }\n"

    header += "};\n\n"
    header += "} // namespace \(namespace)\n"

    // Generate implementation
    var impl = implIncludes

    // fromCache implementation
    impl += nestedImpls
    impl += "std::optional<\(structName)> \(structName)::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {\n"
    impl += "    if (!json) return std::nullopt;\n\n"
    impl += "    using namespace GraphQL::JSONHelpers;\n"
    impl += "    (void)cache;\n\n"
    impl += "    \(structName) result;\n\n"

    for field in fields {
      if objectFields.contains(field.name) {
        impl += parseStatement(field, shape: shape(of: field), member: cppFieldName(field.name))
        continue
      }
      let getter = getterCall(for: field)
      if field.type.isNonNull && field.name == "id" {
        // Required id field - must exist
        impl += "    // Required: \(field.name)\n"
        impl += "    auto \(field.name)Field = \(getter);\n"
        impl += "    if (!\(field.name)Field.has_value()) return std::nullopt;\n"
        impl += "    result.\(cppFieldName(field.name)) = *\(field.name)Field;\n\n"
      } else if field.type.isList {
        // Array field - check for connection pattern
        impl += "    // Array: \(field.name)\n"
        impl += "    result.\(cppFieldName(field.name)) = \(getter);\n\n"
      } else if field.type.isNonNull {
        // Required non-id field - use value_or with sensible default
        let defaultVal = defaultValueForType(field.type)
        impl += "    result.\(cppFieldName(field.name)) = \(getter).value_or(\(defaultVal));\n"
      } else {
        // Optional field - assign optional to optional
        impl += "    result.\(cppFieldName(field.name)) = \(getter);\n"
      }
    }

    // Generate connection ref parsing
    if !connections.isEmpty {
      impl += "\n    // Connection references\n"
      for conn in connections {
        impl += "    {\n"
        impl += "        const JSON::Value* conn = getObject(json, \"\(conn.connectionName)\");\n"
        impl += "        if (conn) {\n"
        impl +=
          "            result.\(conn.refFieldName) = getStringArray(conn, \"\(conn.innerFieldName)\");\n"
        impl += "        } else {\n"
        impl +=
          "            result.\(conn.refFieldName) = getStringArray(json, \"\(conn.innerFieldName)\");\n"
        impl += "        }\n"
        impl += "    }\n"
      }
    }

    // Generate object ref parsing
    if !objectRefs.isEmpty {
      impl += "\n    // Object references\n"
      for objRef in objectRefs {
        impl += "    {\n"
        impl += "        const JSON::Value* obj = json->get(\"\(objRef.fieldName)\");\n"
        impl += "        if (obj && obj->isString()) {\n"
        impl += "            result.\(objRef.refFieldName) = obj->stringValue;\n"
        impl += "        }\n"
        impl += "    }\n"
      }
    }

    impl += "\n    return result;\n"
    impl += "}\n\n"

    // toVariables implementation
    impl += "JSON::Value \(structName)::toVariables() const {\n"
    impl += "    JSON::Value vars = JSON::Value::object();\n"
    for field in fields where !objectFields.contains(field.name) {
      let fieldName = cppFieldName(field.name)
      if field.type.isList {
        // Lists are std::vector (never optional): strings, numbers, or the
        // cache keys of normalized objects.
        impl += "    {\n"
        impl += "        JSON::Value* list = new JSON::Value(JSON::Value::array());\n"
        impl += "        for (const auto& item : \(fieldName)) list->push(\(jsonElementExpr(for: field.type.namedType)));\n"
        impl += "        vars.set(\"\(field.name)\", list);\n"
        impl += "    }\n"
        continue
      }
      let valueExpr = jsonValueExpr(
        for: field, accessor: fieldName, isOptional: !field.type.isNonNull)
      if field.type.isNonNull {
        impl += "    vars.set(\"\(field.name)\", \(valueExpr));\n"
      } else {
        impl += "    if (\(fieldName).has_value()) {\n"
        impl += "        vars.set(\"\(field.name)\", \(valueExpr));\n"
        impl += "    }\n"
      }
    }
    impl += "    return vars;\n"
    impl += "}\n\n"

    // Equality implementation
    impl += "bool \(structName)::operator==(const \(structName)& other) const {\n"
    impl += "    return "
    var equalityFields = fieldNames.map { "\(cppFieldName($0)) == other.\(cppFieldName($0))" }
    // Add connection ref comparisons
    for conn in connections {
      equalityFields.append("\(conn.refFieldName) == other.\(conn.refFieldName)")
    }
    // Add object ref comparisons
    for objRef in objectRefs {
      equalityFields.append("\(objRef.refFieldName) == other.\(objRef.refFieldName)")
    }
    impl += equalityFields.joined(separator: " &&\n           ")
    impl += ";\n"
    impl += "}\n\n"

    impl += "} // namespace \(namespace)\n"

    return (header, impl)
  }

  // MARK: - Operations Generation

  private func generateOperations() throws -> (header: String, impl: String) {
    guard !document.operations.isEmpty else {
      return ("", "")
    }

    // Separate operations by type
    let queries = document.operations.filter { $0.operationType == .query }
    let mutations = document.operations.filter { $0.operationType == .mutation }
    let subscriptions = document.operations.filter { $0.operationType == .subscription }

    // Generate header-only (inline) definitions like the hand-written Queries.h
    // This avoids extern linkage issues with 68k GCC
    var header = """
      /*
       * Operations.generated.h
       * Generated query and mutation strings - DO NOT EDIT
       */

      #pragma once

      namespace \(namespace) {
      namespace Queries {


      """

    for operation in queries {
      guard let name = operation.name else { continue }

      // Convert to camelCase (e.g., AllFilms -> allFilms)
      let varName = camelCase(name)

      // Build the query string with fragments INLINED (not as separate definitions)
      // This avoids issues with long strings / fragment syntax on 68k
      let opString = reconstructOperationInlined(operation)

      // Use const char* const (internal linkage) to match hand-written Queries.h pattern
      header += "const char* const \(varName) = R\"(\n\(opString))\";\n\n"
    }

    for operation in mutations {
      guard let name = operation.name else { continue }
      let varName = camelCase(name)
      let opString = reconstructOperationInlined(operation)
      header += "const char* const \(varName) = R\"(\n\(opString))\";\n\n"
    }

    header += "} // namespace Queries\n\n"

    // Generate subscriptions as polling queries
    if !subscriptions.isEmpty {
      header += "namespace Subscriptions {\n\n"

      for operation in subscriptions {
        guard let name = operation.name else { continue }
        let varName = camelCase(name)

        // Transform subscription to polling query
        // subscription ListsUpdated { listsUpdated { ... } }
        // becomes:
        // query ListsUpdatedPoll($since: Date!) { listsUpdatedSince(since: $since) { ... } }
        let pollingQuery = transformSubscriptionToPollingQuery(operation)

        header += "// Polling query for subscription: \(name)\n"
        header += "const char* const \(varName)Query = R\"(\n\(pollingQuery))\";\n"
        header += "const unsigned long \(varName)PollInterval = 5000; // 5 seconds\n\n"
      }

      header += "} // namespace Subscriptions\n"
    }

    header += "} // namespace \(namespace)\n"

    // No separate .cpp file needed - everything is inline in header
    return (header, "")
  }

  /// Transform a subscription operation into a polling query
  /// subscription ListsUpdated { listsUpdated { ... } }
  /// becomes:
  /// query ListsUpdatedPoll($since: Date!) { listsUpdatedSince(since: $since) { ... } }
  private func transformSubscriptionToPollingQuery(_ operation: OperationDefinition) -> String {
    guard let name = operation.name else {
      return reconstructOperationInlined(operation)
    }

    var result = "query \(name)Poll"

    // Add $since: Date! as first variable
    var newVariables = operation.variables
    newVariables.insert(
      VariableDefinition(name: "since", type: .nonNull(.named("Date")), defaultValue: nil),
      at: 0
    )

    if !newVariables.isEmpty {
      let vars = newVariables.map { v in
        var def = "$\(v.name): \(typeRefString(v.type))"
        if let defaultValue = v.defaultValue {
          def += " = \(defaultValue)"
        }
        for directive in v.serverDirectives { def += " \(directive)" }
        return def
      }
      result += "(\(vars.joined(separator: ", ")))"
    }

    result += " "

    // Transform selections: change field names from "listsUpdated" to "listsUpdatedSince"
    // and add since argument
    let transformedSelections = transformSubscriptionSelections(operation.selections)
    result += reconstructSelectionSetInlined(transformedSelections, indent: "    ")

    return result
  }

  /// Transform subscription field selections to polling query selections
  /// listsUpdated { ... } -> listsUpdatedSince(since: $since) { ... }
  private func transformSubscriptionSelections(_ selections: [Selection]) -> [Selection] {
    return selections.map { selection in
      switch selection {
      case .field(let field):
        // Transform the field name and add since argument
        let newName = field.name + "Since"
        var newArgs = field.arguments
        newArgs.insert(Argument(name: "since", value: .variable("since")), at: 0)

        let newField = FieldSelection(
          name: newName,
          alias: field.alias,
          arguments: newArgs,
          selections: field.selections
        )
        return .field(newField)

      case .fragmentSpread(let name):
        return .fragmentSpread(name)

      case .inlineFragment(let onType, let nestedSelections):
        return .inlineFragment(
          onType: onType, selections: transformSubscriptionSelections(nestedSelections))
      }
    }
  }

  /// Reconstruct operation with all fragment spreads inlined as actual fields
  private func reconstructOperationInlined(_ operation: OperationDefinition) -> String {
    var result = operation.operationType.rawValue

    if let name = operation.name {
      result += " \(name)"
    }

    if !operation.variables.isEmpty {
      let vars = operation.variables.map { v in
        var def = "$\(v.name): \(typeRefString(v.type))"
        if let defaultValue = v.defaultValue {
          def += " = \(defaultValue)"
        }
        for directive in v.serverDirectives { def += " \(directive)" }
        return def
      }
      result += "(\(vars.joined(separator: ", ")))"
    }

    result += " "
    result += reconstructSelectionSetInlined(operation.selections, indent: "    ")

    return result
  }

  /// Reconstruct selection set with fragment spreads replaced by their actual fields
  private func reconstructSelectionSetInlined(_ selections: [Selection], indent: String) -> String {
    var result = "{\n"

    // Check if selections contain an "id" field - that indicates a cacheable entity
    let hasIdField = selectionsContainId(selections)

    if hasIdField {
      result += indent + "__typename\n"
    }

    for selection in selections {
      switch selection {
      case .field(let field):
        result += indent
        if let alias = field.alias {
          result += "\(alias): "
        }
        result += field.name

        if !field.arguments.isEmpty {
          let args = field.arguments.map { "\($0.name): \(argumentValueString($0.value))" }
          result += "(\(args.joined(separator: ", ")))"
        }

        if !field.selections.isEmpty {
          result += " " + reconstructSelectionSetInlined(field.selections, indent: indent + "    ")
        }
        result += "\n"

      case .fragmentSpread(let fragmentName):
        // INLINE the fragment fields instead of using ...FragmentName
        if let fragment = fragmentsByName[fragmentName] {
          for fragmentSelection in fragment.selections {
            result += reconstructSelectionInlined(fragmentSelection, indent: indent)
          }
        }

      case .inlineFragment(let onType, let nestedSelections):
        result += indent + "..."
        if let typeName = onType {
          result += " on \(typeName)"
        }
        result +=
          " " + reconstructSelectionSetInlined(nestedSelections, indent: indent + "    ") + "\n"
      }
    }

    result += String(indent.dropLast(4)) + "}"
    return result
  }

  /// Reconstruct a single selection (used when inlining fragments)
  private func reconstructSelectionInlined(_ selection: Selection, indent: String) -> String {
    switch selection {
    case .field(let field):
      var result = indent
      if let alias = field.alias {
        result += "\(alias): "
      }
      result += field.name

      if !field.arguments.isEmpty {
        let args = field.arguments.map { "\($0.name): \(argumentValueString($0.value))" }
        result += "(\(args.joined(separator: ", ")))"
      }

      for directive in field.serverDirectives { result += " " + directive }

      if !field.selections.isEmpty {
        result += " " + reconstructSelectionSetInlined(field.selections, indent: indent + "    ")
      }
      result += "\n"
      return result

    case .fragmentSpread(let fragmentName):
      // Recursively inline nested fragments
      if let fragment = fragmentsByName[fragmentName] {
        var result = ""
        for fragmentSelection in fragment.selections {
          result += reconstructSelectionInlined(fragmentSelection, indent: indent)
        }
        return result
      }
      return ""

    case .inlineFragment(let onType, let nestedSelections):
      var result = indent + "..."
      if let typeName = onType {
        result += " on \(typeName)"
      }
      result +=
        " " + reconstructSelectionSetInlined(nestedSelections, indent: indent + "    ") + "\n"
      return result
    }
  }

  /// Check if selections (including fragment spreads) contain an id field
  private func selectionsContainId(_ selections: [Selection]) -> Bool {
    for selection in selections {
      switch selection {
      case .field(let field):
        if field.name == "id" { return true }
      case .fragmentSpread(let fragmentName):
        if let fragment = fragmentsByName[fragmentName] {
          if selectionsContainId(fragment.selections) { return true }
        }
      case .inlineFragment(_, let nestedSelections):
        if selectionsContainId(nestedSelections) { return true }
      }
    }
    return false
  }

  /// Convert PascalCase to camelCase
  private func camelCase(_ name: String) -> String {
    guard let first = name.first else { return name }
    return first.lowercased() + String(name.dropFirst())
  }

  private func collectFragmentSpreads(_ selections: [Selection]) -> [String] {
    var fragments: [String] = []
    var seen: Set<String> = []

    func collect(_ selections: [Selection]) {
      for selection in selections {
        switch selection {
        case .field(let field):
          collect(field.selections)
        case .fragmentSpread(let name):
          if !seen.contains(name) {
            seen.insert(name)
            fragments.append(name)
            // Also collect fragments used by this fragment
            if let fragment = fragmentsByName[name] {
              collect(fragment.selections)
            }
          }
        case .inlineFragment(_, let nestedSelections):
          collect(nestedSelections)
        }
      }
    }

    collect(selections)
    return fragments
  }

  private func reconstructFragment(_ fragment: FragmentDefinition) -> String {
    var result = "fragment \(fragment.name) on \(fragment.onType) "
    result += reconstructSelectionSet(fragment.selections, indent: "  ")
    return result
  }

  private func reconstructOperation(_ operation: OperationDefinition) -> String {
    var result = operation.operationType.rawValue

    if let name = operation.name {
      result += " \(name)"
    }

    if !operation.variables.isEmpty {
      let vars = operation.variables.map { v in
        var def = "$\(v.name): \(typeRefString(v.type))"
        if let defaultValue = v.defaultValue {
          def += " = \(defaultValue)"
        }
        for directive in v.serverDirectives { def += " \(directive)" }
        return def
      }
      result += "(\(vars.joined(separator: ", ")))"
    }

    result += " "
    result += reconstructSelectionSet(operation.selections, indent: "  ")

    return result
  }

  private func reconstructSelectionSet(
    _ selections: [Selection], indent: String, includeTypename: Bool = true
  ) -> String {
    var result = "{\n"

    // Add __typename for cache normalization (only if this looks like an object selection)
    // Check if selections contain an "id" field - that indicates a cacheable entity
    let hasIdField = selections.contains { selection in
      if case .field(let field) = selection, field.name == "id" {
        return true
      }
      return false
    }

    if includeTypename && hasIdField {
      result += indent + "__typename\n"
    }

    for selection in selections {
      switch selection {
      case .field(let field):
        result += indent
        if let alias = field.alias {
          result += "\(alias): "
        }
        result += field.name

        if !field.arguments.isEmpty {
          let args = field.arguments.map { "\($0.name): \(argumentValueString($0.value))" }
          result += "(\(args.joined(separator: ", ")))"
        }
        for directive in field.serverDirectives { result += " " + directive }

        if !field.selections.isEmpty {
          result +=
            " "
            + reconstructSelectionSet(
              field.selections, indent: indent + "  ", includeTypename: true)
        }
        result += "\n"

      case .fragmentSpread(let name):
        result += indent + "...\(name)\n"

      case .inlineFragment(let onType, let selections):
        result += indent + "..."
        if let typeName = onType {
          result += " on \(typeName)"
        }
        result +=
          " " + reconstructSelectionSet(selections, indent: indent + "  ", includeTypename: true)
          + "\n"
      }
    }

    result += String(indent.dropLast(2)) + "}"
    return result
  }

  private func argumentValueString(_ value: ArgumentValue) -> String {
    switch value {
    case .variable(let name): return "$\(name)"
    case .intValue(let v): return String(v)
    case .floatValue(let v): return String(v)
    case .stringValue(let v): return "\"\(v)\""
    case .boolValue(let v): return v ? "true" : "false"
    case .nullValue: return "null"
    case .enumValue(let v): return v
    case .listValue(let items):
      return "[\(items.map { argumentValueString($0) }.joined(separator: ", "))]"
    case .objectValue(let fields):
      let pairs = fields.map { "\($0.0): \(argumentValueString($0.1))" }
      return "{\(pairs.joined(separator: ", "))}"
    }
  }

  // MARK: - Combined Header

  private func generateCombinedHeader(_ headers: [String]) -> String {
    var result = """
      /*
       * \(namespace).generated.h
       * Combined header for all generated types - DO NOT EDIT
       */

      #pragma once


      """

    for header in headers where header != "\(namespace).generated.h" {
      result += "#include \"\(header)\"\n"
    }

    return result
  }

  // MARK: - Field Collection

  private struct CollectedField {
    let name: String
    let type: GraphQLTypeRef
    let selections: [Selection]
    var isUTF8 = false
  }

  private func collectFields(_ selections: [Selection], onType: GraphQLType) throws
    -> [CollectedField]
  {
    var fields: [CollectedField] = []
    var seenNames: Set<String> = []

    for selection in selections {
      switch selection {
      case .field(let field):
        if seenNames.contains(field.responseName) { continue }
        seenNames.insert(field.responseName)

        // Find the field in the schema
        if let schemaField = onType.fields.first(where: { $0.name == field.name }) {
          fields.append(
            CollectedField(
              name: field.responseName,
              type: schemaField.type,
              selections: field.selections,
              isUTF8: field.isUTF8
            ))
        }

      case .fragmentSpread(let fragmentName):
        guard let fragment = fragmentsByName[fragmentName] else {
          throw CodegenError.fragmentNotFound(fragmentName)
        }
        let fragmentFields = try collectFields(fragment.selections, onType: onType)
        for f in fragmentFields {
          if !seenNames.contains(f.name) {
            seenNames.insert(f.name)
            fields.append(f)
          }
        }

      case .inlineFragment(let typeName, let nestedSelections):
        // For inline fragments, if the type matches, include the fields
        if typeName == nil || typeName == onType.name {
          let inlineFields = try collectFields(nestedSelections, onType: onType)
          for f in inlineFields {
            if !seenNames.contains(f.name) {
              seenNames.insert(f.name)
              fields.append(f)
            }
          }
        }
      }
    }

    return fields
  }

  // MARK: - Type Mapping

  private func cppType(for typeRef: GraphQLTypeRef, nullable: Bool) -> String {
    switch typeRef {
    case .nonNull(let inner):
      return cppType(for: inner, nullable: false)

    case .list(let inner):
      // Elements are values: a null in a list is skipped when it's read
      // (getStringArray and the like), so std::optional would only get in
      // the way of what the parser returns.
      let elementType = cppType(for: inner, nullable: false)
      return "std::vector<\(elementType)>"

    case .named(let name):
      let baseType = scalarToCpp(name)
      if nullable {
        return "std::optional<\(baseType)>"
      }
      return baseType
    }
  }

  private func scalarToCpp(_ name: String) -> String {
    switch name {
    case "ID", "String": return "std::string"
    case "Int": return "int"
    case "Float": return "double"
    case "Boolean": return "bool"
    default:
      // Could be an object type - use cache key reference
      if schema.type(named: name) != nil {
        return "std::string"  // Cache key reference
      }
      return "std::string"
    }
  }

  private func cppFieldName(_ graphqlName: String) -> String {
    // Handle reserved words and naming conventions
    let reserved = [
      "class", "struct", "enum", "union", "template", "typename", "operator", "new", "delete",
    ]
    if reserved.contains(graphqlName) {
      return graphqlName + "_"
    }
    return graphqlName
  }

  private func typeRefString(_ typeRef: GraphQLTypeRef) -> String {
    switch typeRef {
    case .named(let name): return name
    case .nonNull(let inner): return typeRefString(inner) + "!"
    case .list(let inner): return "[\(typeRefString(inner))]"
    }
  }

  /// Generate JSON::Value construction for a field value
  /// Returns expression like: new JSON::Value(JSON::Value::string(...))
  private func jsonValueExpr(for field: CollectedField, accessor: String, isOptional: Bool)
    -> String
  {
    let namedType = field.type.namedType
    let valueAccess = isOptional ? "*\(accessor)" : accessor

    let valueExpr: String
    switch namedType {
    case "ID", "String":
      valueExpr = "JSON::Value::string(\(valueAccess))"
    case "Int":
      valueExpr = "JSON::Value::number(\(valueAccess))"
    case "Float":
      valueExpr = "JSON::Value::number(\(valueAccess))"
    case "Boolean":
      valueExpr = "JSON::Value::boolean(\(valueAccess))"
    default:
      // Object reference - treated as string (cache key)
      valueExpr = "JSON::Value::string(\(valueAccess))"
    }
    // Wrap in new JSON::Value(...) to match the API
    return "new JSON::Value(\(valueExpr))"
  }

  /// JSON::Value construction for one element of a list field, named `item`.
  private func jsonElementExpr(for namedType: String) -> String {
    switch namedType {
    case "Int", "Float": return "new JSON::Value(JSON::Value::number(item))"
    case "Boolean": return "new JSON::Value(JSON::Value::boolean(item))"
    default: return "new JSON::Value(JSON::Value::string(item))"
    }
  }

  /// Get a sensible default value for a required type
  private func defaultValueForType(_ typeRef: GraphQLTypeRef) -> String {
    let namedType = typeRef.namedType
    switch namedType {
    case "ID", "String":
      return "\"\""
    case "Int":
      return "0"
    case "Float":
      return "0.0"
    case "Boolean":
      return "false"
    default:
      return "\"\""
    }
  }

  private func getterCall(for field: CollectedField) -> String {
    let namedType = field.type.namedType

    if field.type.isList {
      return "getStringArray(json, \"\(field.name)\")"
    }

    switch namedType {
    case "String" where field.isUTF8:
      return "getUTF8String(json, \"\(field.name)\")"
    case "ID", "String":
      return "getString(json, \"\(field.name)\")"
    case "Int":
      return "getInt(json, \"\(field.name)\")"
    case "Float":
      return "getDouble(json, \"\(field.name)\")"
    case "Boolean":
      return "getBool(json, \"\(field.name)\")"
    default:
      // Object reference - returns cache key string
      return "getString(json, \"\(field.name)\")"
    }
  }

  // MARK: - Selection Structs

  /// How a field of a selection set appears in C++.
  private enum FieldShape {
    case scalar
    /// The field's selection is a single fragment spread: that fragment's type.
    case fragment(String)
    /// A struct of its own, generated for its selections.
    case nested(String)
  }

  private func shape(of field: CollectedField) -> FieldShape {
    guard !field.selections.isEmpty, let type = schema.type(named: field.type.namedType),
      [.object, .interface, .union].contains(type.kind)
    else { return .scalar }
    let meaningful = field.selections.filter {
      if case .field(let f) = $0 { return f.name != "__typename" }
      return true
    }
    if meaningful.count == 1, case .fragmentSpread(let name) = meaningful[0] { return .fragment(name) }
    return .nested(field.name.prefix(1).uppercased() + field.name.dropFirst())
  }

  private func memberType(_ field: CollectedField, shape: FieldShape) -> String {
    switch shape {
    case .scalar: return cppType(for: field.type, nullable: !field.type.isNonNull)
    case .fragment(let type), .nested(let type): return field.type.isList ? "std::vector<\(type)>" : "std::optional<\(type)>"
    }
  }

  /// The fields of an object field's own selection set.
  private func nestedFields(of field: CollectedField) throws -> [CollectedField] {
    guard let type = schema.type(named: field.type.namedType) else { throw CodegenError.unknownType(field.type.namedType) }
    return try collectFields(field.selections, onType: type).filter { $0.name != "__typename" }
  }

  private func nestedStruct(for field: CollectedField, name: String, qualified: String, indent: String) throws
    -> (decl: String, impl: String)
  {
    try selectionStruct(name: name, qualified: qualified, fields: try nestedFields(of: field), indent: indent)
  }

  /// A struct for a selection set: scalar members, a nested struct per
  /// object field, and fragment types for fields that are one spread.
  /// Nested objects normalized into the cache are read through it.
  /// `qualified` names the struct from the namespace, for its definitions.
  private func selectionStruct(name: String, qualified: String, fields: [CollectedField], indent: String) throws
    -> (decl: String, impl: String)
  {
    var decl = "\(indent)struct \(name) {\n"
    var impl = ""
    var parse = ""
    var equal: [String] = []
    for field in fields {
      let member = cppFieldName(field.name)
      let fieldShape = shape(of: field)
      if case .nested(let nestedName) = fieldShape {
        let nested = try nestedStruct(for: field, name: nestedName, qualified: qualified + "::" + nestedName, indent: indent + "    ")
        decl += nested.decl
        impl += nested.impl
      }
      decl += "\(indent)    \(memberType(field, shape: fieldShape)) \(member);\n"
      equal.append("\(member) == other.\(member)")
      parse += parseStatement(field, shape: fieldShape, member: member)
    }
    decl += "\n\(indent)    static std::optional<\(name)> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);\n"
    decl += "\(indent)    bool operator==(const \(name)& other) const;\n"
    decl += "\(indent)    bool operator!=(const \(name)& other) const { return !(*this == other); }\n"
    decl += "\(indent)};\n\n"
    impl += "std::optional<\(qualified)> \(qualified)::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {\n"
    impl += "    if (!json || !json->isObject()) return std::nullopt;\n"
    impl += "    using namespace GraphQL::JSONHelpers;\n"
    impl += "    (void)cache;\n"
    impl += "    \(qualified) result;\n"
    impl += parse
    impl += "    return result;\n}\n\n"
    impl += "bool \(qualified)::operator==(const \(qualified)& other) const {\n"
    impl += "    return \(equal.isEmpty ? "true" : equal.joined(separator: "\n        && "));\n}\n\n"
    return (decl, impl)
  }

  /// Reads one field of `json` into `result.<member>`.
  private func parseStatement(_ field: CollectedField, shape: FieldShape, member: String) -> String {
    switch shape {
    case .scalar:
      if field.type.isList || !field.type.isNonNull { return "    result.\(member) = \(getterCall(for: field));\n" }
      return "    result.\(member) = \(getterCall(for: field)).value_or(\(defaultValueForType(field.type)));\n"
    case .fragment(let type), .nested(let type):
      if field.type.isList {
        return """
              if (const JSON::Value* list = json->get("\(field.name)"); list && list->isArray()) {
                  for (size_t i = 0; i < list->size(); ++i) {
                      if (auto item = \(type)::fromCache(GraphQL::resolve(list->at(i), cache), cache)) result.\(member).push_back(*item);
                  }
              }

          """
      }
      return "    result.\(member) = \(type)::fromCache(GraphQL::resolve(json->get(\"\(field.name)\"), cache), cache);\n"
    }
  }

  /// Fragments whose types a selection uses, for #includes.
  private func fragmentDependencies(_ fields: [CollectedField]) throws -> [String] {
    var names: [String] = []
    for field in fields {
      switch shape(of: field) {
      case .scalar: break
      case .fragment(let name): if !names.contains(name) { names.append(name) }
      case .nested:
        for name in try fragmentDependencies(try nestedFields(of: field)) where !names.contains(name) { names.append(name) }
      }
    }
    return names
  }

  // MARK: - Operation Wrappers

  /// A struct per query or mutation: its Variables (typed, encoded as JSON),
  /// its Data (the selection, with fragment types), `send` to queue it, and
  /// `read` to get what it returned back out of the cache.
  private func generateOperationWrapper(_ operation: OperationDefinition) throws -> (header: String, impl: String)? {
    guard let name = operation.name, operation.operationType != .subscription else { return nil }
    let isMutation = operation.operationType == .mutation
    let rootName = isMutation ? (schema.mutationType ?? "Mutation") : (schema.queryType ?? "Query")
    guard let rootType = schema.type(named: rootName) else { throw CodegenError.unknownType(rootName) }
    let fields = try collectFields(operation.selections, onType: rootType).filter { $0.name != "__typename" }
    let qualified = "Operations::\(name)"
    let data = try selectionStruct(name: "Data", qualified: "\(qualified)::Data", fields: fields, indent: "    ")
    let includes = try fragmentDependencies(fields).map { "#include \"\($0).generated.h\"\n" }.joined()

    var variables = "    struct Variables {\n"
    var encode = ""
    for variable in operation.variables {
      let member = cppFieldName(variable.name)
      let optional = !variable.type.isNonNull
      let access = optional ? "*\(member)" : member
      let named = variable.type.namedType
      let kind = schema.type(named: named)?.kind
      if variable.type.isList || kind == .inputObject {
        variables += "        // \(variable.type.displayName), as JSON text.\n"
        variables += "        \(optional ? "std::optional<std::string>" : "std::string") \(member);\n"
        let body = "{ auto parsed = JSON::parse(\(access)); if (!parsed.hasError()) vars.set(\"\(variable.name)\", new JSON::Value(std::move(parsed.value))); }"
        encode += optional ? "    if (\(member)) \(body)\n" : "    \(body)\n"
        continue
      }
      if variable.isUTF8 { variables += "        // UTF-8 (@utf8), sent as it is.\n" }
      variables += "        \(cppType(for: variable.type, nullable: optional)) \(member);\n"
      let value: String
      switch named {
      case "Int", "Float": value = "JSON::Value::number(\(access))"
      case "Boolean": value = "JSON::Value::boolean(\(access))"
      default:
        // A UTF-8 string goes out as it is: the serializer writes a
        // string's UTF-8 copy when it has one.
        let text = optional ? "(*\(member))" : member
        value = variable.isUTF8
          ? "JSON::Value::string(\(text).data(), \(text).size(), \(text).data(), \(text).size())"
          : "JSON::Value::string(\(access))"
      }
      let set = "vars.set(\"\(variable.name)\", new JSON::Value(\(value)));"
      encode += optional ? "    if (\(member)) \(set)\n" : "    \(set)\n"
    }
    variables += "\n        std::string toJSON() const;\n"
    variables += "        // Where the response is kept in the cache: the operation and its variables.\n"
    variables += "        std::string cacheKey() const { return std::string(\"\(name)\") + toJSON(); }\n"
    variables += "    };\n\n"

    let header = """
      /*
       * \(name)Operation.generated.h
       * Generated from \(operation.sourceFile) - DO NOT EDIT
       */

      #pragma once

      #include "GraphQLCache.h"
      #include "GraphQLFragment.h"
      #include "Operations.generated.h"
      \(includes)#include <optional>
      #include <string>
      #include <vector>

      namespace \(namespace) {
      namespace Operations {

      struct \(name) {
      \(variables)\(data.decl)    // Queues the \(operation.operationType.rawValue). Its response lands in the cache, under the
          // variables' cacheKey, and completionAction is sent to the store.
          static void send(const Variables& variables, int completionAction);
          // What it returned, from the cache: after send completes, or from a saved cache.
          static std::optional<Data> read(const GraphQL::GraphQLCache& cache, const Variables& variables);
      };

      } // namespace Operations
      } // namespace \(namespace)

      """
    let impl = """
      /*
       * \(name)Operation.generated.cpp
       * Generated from \(operation.sourceFile) - DO NOT EDIT
       */

      #include "\(name)Operation.generated.h"
      #include "AsyncGraphQLClient.h"

      namespace \(namespace) {

      std::string \(qualified)::Variables::toJSON() const {
          JSON::Value vars = JSON::Value::object();
      \(encode)    return JSON::serialize(vars);
      }

      \(data.impl)void \(qualified)::send(const Variables& variables, int completionAction) {
          GraphQL::AsyncGraphQLClient::sendAsync(GraphQL::GraphQLCommand::\(isMutation ? "Mutation" : "Query"), Queries::\(camelCase(name)),
                                                 variables.toJSON(), completionAction, variables.cacheKey());
      }

      std::optional<\(qualified)::Data> \(qualified)::read(const GraphQL::GraphQLCache& cache, const Variables& variables) {
          return Data::fromCache(cache.read("ROOT", variables.cacheKey()), &cache);
      }

      } // namespace \(namespace)

      """
    return (header, impl)
  }
}
