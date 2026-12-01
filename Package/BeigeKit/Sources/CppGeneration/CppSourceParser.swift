import BeigeModels
import Foundation

/// Parses C++ TCA source files to extract action types and state fields.
///
/// Looks for these patterns:
/// - `using XAction = std::variant<Type1, Type2, ...>;` → action type names
/// - `struct TypeName { type field; ... };` → action payload fields
/// - `struct XState { type field; ... };` → state field declarations
/// - `namespace X { ... }` → child reducer namespaces (resolved recursively)
public enum CppSourceParser {

  /// A discovered C++ action struct.
  public struct ActionInfo: Equatable, Sendable {
    public let name: String
    public let fields: [FieldInfo]
    /// When set, the action belongs to a child reducer namespace (e.g. `"Lists"`).
    public let namespace: String?

    public init(name: String, fields: [FieldInfo], namespace: String? = nil) {
      self.name = name
      self.fields = fields
      self.namespace = namespace
    }
  }

  /// A discovered state struct field.
  public struct StateFieldInfo: Equatable, Sendable {
    public let name: String
    public let cppType: String
    public let bindingType: BindingDefinition.BindingType
    /// Dotted path to this field (e.g. `"lists.selectedListId"`).
    /// Nil for root-level fields.
    public let statePath: String?

    public init(
      name: String,
      cppType: String,
      bindingType: BindingDefinition.BindingType,
      statePath: String? = nil
    ) {
      self.name = name
      self.cppType = cppType
      self.bindingType = bindingType
      self.statePath = statePath
    }
  }

  /// A field within a struct.
  public struct FieldInfo: Equatable, Sendable {
    public let name: String
    public let cppType: String
  }

  /// Complete parse result from a C++ source file.
  public struct ParseResult: Equatable, Sendable {
    public let actions: [ActionInfo]
    public let stateFields: [StateFieldInfo]
    public let stateTypeName: String?
    public let actionVariantName: String?
  }

  // MARK: - Public API

  /// Parse a C++ source string and extract TCA action types and state fields.
  ///
  /// Supports namespace-based child reducer composition. When the root action
  /// variant contains `Namespace::TypeName` references, the parser resolves them
  /// by looking up the variant definition in the corresponding namespace block.
  public static func parse(_ source: String) -> ParseResult {
    // Collect namespace blocks from source
    let namespaces = parseNamespaceBlocks(source)

    // Strip namespace content from root-level parsing to avoid false matches
    let rootSource = stripNamespaceBlocks(source)

    // Find the root action variant (e.g. `using AppAction = std::variant<...>`)
    let actionVariant = parseActionVariant(rootSource)
    let typeNames = actionVariant?.typeNames ?? []

    var actions: [ActionInfo] = []

    for typeName in typeNames {
      if typeName.contains("::") {
        // Namespaced child variant reference (e.g. "Lists::ListsAction")
        let parts = typeName.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count == 2,
          let nsContent = namespaces[String(parts[0])]
        else { continue }

        let childVariantName = String(parts[1])
        let childActions = resolveChildVariant(
          variantName: childVariantName,
          namespace: String(parts[0]),
          in: nsContent
        )
        actions.append(contentsOf: childActions)
      } else {
        // Root-level action (not namespaced)
        let info = ActionInfo(
          name: typeName,
          fields: parseStructFields(name: typeName, in: rootSource)
        )
        actions.append(info)
      }
    }

    // If no root variant found, fall back to simple flat parsing
    if actionVariant == nil {
      let flatVariant = parseActionVariant(source)
      let flatNames = flatVariant?.typeNames ?? []
      actions = flatNames.map { name in
        ActionInfo(name: name, fields: parseStructFields(name: name, in: source))
      }
    }

    // Parse state with namespace awareness
    let (stateTypeName, stateFields) = parseStateStructWithNamespaces(
      rootSource: rootSource,
      namespaces: namespaces
    )

    // Fall back to simple state parsing if namespace-aware found nothing
    let finalStateFields: [StateFieldInfo]
    let finalStateTypeName: String?
    if stateTypeName != nil {
      finalStateTypeName = stateTypeName
      finalStateFields = stateFields
    } else {
      let (simpleName, simpleFields) = parseStateStruct(source)
      finalStateTypeName = simpleName
      finalStateFields = simpleFields
    }

    return ParseResult(
      actions: actions,
      stateFields: finalStateFields,
      stateTypeName: finalStateTypeName,
      actionVariantName: actionVariant?.variantName
    )
  }

  // MARK: - Namespace Parsing

  /// Extract `namespace X { ... }` blocks, returning a dictionary of
  /// namespace name → content string. Handles nested braces.
  private static func parseNamespaceBlocks(_ source: String) -> [String: String] {
    var results: [String: String] = [:]

    let nsPattern = #"namespace\s+(\w+)\s*\{"#
    guard let regex = try? NSRegularExpression(pattern: nsPattern) else {
      return results
    }

    let matches = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
    for match in matches {
      guard let nameRange = Range(match.range(at: 1), in: source) else { continue }
      let nsName = String(source[nameRange])

      // Find the opening brace position
      let braceStart = source.index(source.startIndex, offsetBy: match.range.upperBound - 1)
      guard let content = extractBraceContent(source, from: braceStart) else { continue }
      results[nsName] = content
    }

    return results
  }

  /// Extract content between matching braces starting at `{`.
  private static func extractBraceContent(_ source: String, from start: String.Index) -> String? {
    guard start < source.endIndex, source[start] == "{" else { return nil }

    var depth = 0
    let contentStart = source.index(after: start)
    var idx = start

    while idx < source.endIndex {
      let ch = source[idx]
      if ch == "{" {
        depth += 1
      } else if ch == "}" {
        depth -= 1
        if depth == 0 {
          return String(source[contentStart..<idx])
        }
      }
      idx = source.index(after: idx)
    }

    return nil
  }

  /// Remove namespace blocks from source, leaving only root-level content.
  private static func stripNamespaceBlocks(_ source: String) -> String {
    let nsPattern = #"namespace\s+\w+\s*\{"#
    guard let regex = try? NSRegularExpression(pattern: nsPattern) else {
      return source
    }

    // Collect ranges to remove (namespace keyword through closing brace)
    var rangesToRemove: [Range<String.Index>] = []
    let matches = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
    for match in matches {
      guard let matchRange = Range(match.range, in: source) else { continue }
      let braceStart = source.index(matchRange.upperBound, offsetBy: -1)

      // Find matching closing brace
      var depth = 0
      var idx = braceStart
      while idx < source.endIndex {
        if source[idx] == "{" {
          depth += 1
        } else if source[idx] == "}" {
          depth -= 1
          if depth == 0 {
            let endIdx = source.index(after: idx)
            rangesToRemove.append(matchRange.lowerBound..<endIdx)
            break
          }
        }
        idx = source.index(after: idx)
      }
    }

    // Build result by copying segments between removed ranges
    guard !rangesToRemove.isEmpty else { return source }

    var result = ""
    var cursor = source.startIndex
    for range in rangesToRemove {
      result.append(contentsOf: source[cursor..<range.lowerBound])
      cursor = range.upperBound
    }
    result.append(contentsOf: source[cursor...])
    return result
  }

  /// Resolve a child action variant within a namespace's content.
  /// Returns actions tagged with the namespace.
  private static func resolveChildVariant(
    variantName: String,
    namespace: String,
    in nsContent: String
  ) -> [ActionInfo] {
    // Find the variant definition in the namespace content
    let pattern =
      "using\\s+\(NSRegularExpression.escapedPattern(for: variantName))\\s*=\\s*std::variant\\s*<([^>]+)>"
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(
        in: nsContent, range: NSRange(nsContent.startIndex..., in: nsContent)),
      let typesRange = Range(match.range(at: 1), in: nsContent)
    else {
      return []
    }

    let typeNames = String(nsContent[typesRange])
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }

    return typeNames.map { name in
      ActionInfo(
        name: name,
        fields: parseStructFields(name: name, in: nsContent),
        namespace: namespace
      )
    }
  }

  // MARK: - State Parsing with Namespaces

  /// Parse state struct with namespace awareness.
  /// When a field has a namespaced type (e.g. `Lists::ListsState lists`),
  /// follows into the namespace to parse child state fields with dotted paths.
  private static func parseStateStructWithNamespaces(
    rootSource: String,
    namespaces: [String: String]
  ) -> (String?, [StateFieldInfo]) {
    let pattern = #"struct\s+(\w+State)\s*\{([^}]+)\}"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(
        in: rootSource, range: NSRange(rootSource.startIndex..., in: rootSource)),
      let nameRange = Range(match.range(at: 1), in: rootSource),
      let bodyRange = Range(match.range(at: 2), in: rootSource)
    else {
      return (nil, [])
    }

    let typeName = String(rootSource[nameRange])
    let body = String(rootSource[bodyRange])
    var stateFields: [StateFieldInfo] = []

    let lines = body.split(separator: "\n", omittingEmptySubsequences: true)
    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") { continue }
      if trimmed.contains("operator") || trimmed.contains("(") { continue }

      // Check for namespaced type: `Namespace::TypeName fieldName;`
      let nsFieldPattern =
        #"^\s*(\w+)::(\w+(?:<[^>]+>)?)\s+(\w+)\s*(?:=\s*[^;]*)?\s*;"#
      if let nsRegex = try? NSRegularExpression(pattern: nsFieldPattern),
        let nsMatch = nsRegex.firstMatch(
          in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
        let nsNameRange = Range(nsMatch.range(at: 1), in: trimmed),
        let nsTypeRange = Range(nsMatch.range(at: 2), in: trimmed),
        let fieldNameRange = Range(nsMatch.range(at: 3), in: trimmed)
      {
        let ns = String(trimmed[nsNameRange])
        let nsType = String(trimmed[nsTypeRange])
        let fieldName = String(trimmed[fieldNameRange])

        // If this is a child state struct and we have the namespace content,
        // resolve its fields with dotted paths
        if nsType.hasSuffix("State"), let nsContent = namespaces[ns] {
          let childFields = parseChildStateFields(
            typeName: nsType,
            prefix: fieldName,
            in: nsContent
          )
          stateFields.append(contentsOf: childFields)
          continue
        }
        // Otherwise it's a regular field with a qualified type, such as
        // `std::string title;`: fall through to the regular pattern below.
      }

      // Regular root-level field
      let fieldPattern = #"^\s*([\w:]+(?:<[^>]+>)?)\s+(\w+)\s*(?:=\s*[^;]*)?\s*;"#
      guard let fieldRegex = try? NSRegularExpression(pattern: fieldPattern),
        let fieldMatch = fieldRegex.firstMatch(
          in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
        let typeRange = Range(fieldMatch.range(at: 1), in: trimmed),
        let fNameRange = Range(fieldMatch.range(at: 2), in: trimmed)
      else {
        continue
      }

      let cppType = String(trimmed[typeRange])
      let name = String(trimmed[fNameRange])
      stateFields.append(
        StateFieldInfo(
          name: name,
          cppType: cppType,
          bindingType: mapCppTypeToBindingType(cppType)
        )
      )
    }

    return (typeName, stateFields)
  }

  /// Parse fields from a child state struct within a namespace,
  /// prefixing each field name with the parent's field name.
  private static func parseChildStateFields(
    typeName: String,
    prefix: String,
    in nsContent: String
  ) -> [StateFieldInfo] {
    let pattern =
      "struct\\s+\(NSRegularExpression.escapedPattern(for: typeName))\\s*\\{([^}]+)\\}"
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(
        in: nsContent, range: NSRange(nsContent.startIndex..., in: nsContent)),
      let bodyRange = Range(match.range(at: 1), in: nsContent)
    else {
      return []
    }

    let fields = parseFieldDeclarations(String(nsContent[bodyRange]))
    return fields.map { field in
      StateFieldInfo(
        name: field.name,
        cppType: field.cppType,
        bindingType: mapCppTypeToBindingType(field.cppType),
        statePath: "\(prefix).\(field.name)"
      )
    }
  }

  // MARK: - Variant Parsing

  private struct VariantInfo {
    let variantName: String
    let typeNames: [String]
  }

  /// Find `using XAction = std::variant<Type1, Type2, ...>;`
  /// When multiple variant aliases exist (e.g. LocalAction, AppAction), prefer
  /// the one whose alternatives reference other variant aliases — that's the
  /// composed root action.
  private static func parseActionVariant(_ source: String) -> VariantInfo? {
    let pattern = #"using\s+(\w+)\s*=\s*std::variant\s*<([^>]+)>"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return nil
    }

    let matches = regex.matches(
      in: source, range: NSRange(source.startIndex..., in: source))

    var candidates: [VariantInfo] = []
    var variantNames: Set<String> = []

    for match in matches {
      guard let nameRange = Range(match.range(at: 1), in: source),
        let typesRange = Range(match.range(at: 2), in: source)
      else {
        continue
      }
      let name = String(source[nameRange])
      let typesStr = String(source[typesRange])
      let typeNames = typesStr.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      candidates.append(VariantInfo(variantName: name, typeNames: typeNames))
      variantNames.insert(name)
    }

    if candidates.isEmpty { return nil }

    // Prefer the variant that references other variant aliases (the composed root)
    for candidate in candidates {
      let refsOtherVariant = candidate.typeNames.contains { typeName in
        let baseName = typeName.components(separatedBy: "::").last ?? typeName
        return variantNames.contains(baseName) && baseName != candidate.variantName
      }
      if refsOtherVariant {
        return candidate
      }
    }

    // Fallback: return the last one (typically the root-level using)
    return candidates.last
  }

  // MARK: - Struct Field Parsing

  /// Find `struct Name { ... };` and extract fields.
  private static func parseStructFields(name: String, in source: String) -> [FieldInfo] {
    let pattern = "struct\\s+\(NSRegularExpression.escapedPattern(for: name))\\s*\\{([^}]*)\\}"
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(
        in: source, range: NSRange(source.startIndex..., in: source)),
      let bodyRange = Range(match.range(at: 1), in: source)
    else {
      return []
    }

    return parseFieldDeclarations(String(source[bodyRange]))
  }

  /// Parse state struct: `struct XState { ... };`
  private static func parseStateStruct(_ source: String) -> (
    String?, [StateFieldInfo]
  ) {
    let pattern = #"struct\s+(\w+State)\s*\{([^}]+)\}"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(
        in: source, range: NSRange(source.startIndex..., in: source)),
      let nameRange = Range(match.range(at: 1), in: source),
      let bodyRange = Range(match.range(at: 2), in: source)
    else {
      return (nil, [])
    }

    let typeName = String(source[nameRange])
    let fields = parseFieldDeclarations(String(source[bodyRange]))
    let stateFields = fields.map { field in
      StateFieldInfo(
        name: field.name,
        cppType: field.cppType,
        bindingType: mapCppTypeToBindingType(field.cppType)
      )
    }

    return (typeName, stateFields)
  }

  /// Parse field declarations from a struct body string.
  ///
  /// Handles: `type name;`, `type name = value;`, and ignores comments.
  private static func parseFieldDeclarations(_ body: String) -> [FieldInfo] {
    var fields: [FieldInfo] = []

    let lines = body.split(separator: "\n", omittingEmptySubsequences: true)
    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

      // Skip comments and empty lines
      if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") {
        continue
      }
      // Skip operator== and other function declarations
      if trimmed.contains("operator") || trimmed.contains("(") {
        continue
      }

      // Match: type name; or type name = value;
      // Handles std::string, std::optional<T>, etc.
      let fieldPattern = #"^\s*([\w:]+(?:<[^>]+>)?)\s+(\w+)\s*(?:=\s*[^;]*)?\s*;"#
      guard let fieldRegex = try? NSRegularExpression(pattern: fieldPattern),
        let fieldMatch = fieldRegex.firstMatch(
          in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
        let typeRange = Range(fieldMatch.range(at: 1), in: trimmed),
        let nameRange = Range(fieldMatch.range(at: 2), in: trimmed)
      else {
        continue
      }

      fields.append(
        FieldInfo(
          name: String(trimmed[nameRange]),
          cppType: String(trimmed[typeRange])
        ))
    }

    return fields
  }

  // MARK: - Type Mapping

  /// Map a C++ type string to a BindingType.
  private static func mapCppTypeToBindingType(_ cppType: String) -> BindingDefinition.BindingType {
    switch cppType {
    case "std::string": return .text
    case "bool": return .boolean
    case "int", "short", "long", "unsigned", "size_t": return .integer
    case "float", "double": return .float
    default:
      if cppType.hasPrefix("std::vector") { return .list }
      if cppType.contains("ArrayControllerState") { return .arrayController }
      return .text
    }
  }
}
