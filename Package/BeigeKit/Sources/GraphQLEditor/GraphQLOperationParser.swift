import BeigeModels
import Foundation

/// Parses a `.graphql` file into individual named operations.
enum GraphQLOperationParser {
  /// Parse a raw `.graphql` source string into individual operations.
  static func parse(_ source: String) -> [GraphQLOperation] {
    var operations: [GraphQLOperation] = []
    let lines = source.components(separatedBy: .newlines)

    var currentType: GraphQLOperation.OperationType?
    var currentName: String?
    var currentLines: [String] = []
    var braceDepth = 0

    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)

      // Skip comments and empty lines when not in an operation
      if currentType == nil {
        if trimmed.hasPrefix("#") || trimmed.isEmpty {
          continue
        }

        // Try to match an operation start
        if let (type, name) = parseOperationHeader(trimmed) {
          currentType = type
          currentName = name
          currentLines = [line]
          braceDepth =
            trimmed.filter({ $0 == "{" }).count
            - trimmed.filter({ $0 == "}" }).count
          if braceDepth <= 0 {
            // Single-line operation (unlikely but handle it)
            let source = currentLines.joined(separator: "\n")
            operations.append(
              GraphQLOperation(
                name: name,
                operationType: type,
                source: source
              )
            )
            currentType = nil
            currentName = nil
            currentLines = []
            braceDepth = 0
          }
          continue
        }
      } else {
        // Inside an operation, track brace depth
        currentLines.append(line)
        braceDepth += trimmed.filter({ $0 == "{" }).count
        braceDepth -= trimmed.filter({ $0 == "}" }).count

        if braceDepth <= 0 {
          let source = currentLines.joined(separator: "\n")
          operations.append(
            GraphQLOperation(
              name: currentName ?? "Untitled",
              operationType: currentType ?? .query,
              source: source
            )
          )
          currentType = nil
          currentName = nil
          currentLines = []
          braceDepth = 0
        }
      }
    }

    return operations
  }

  /// Extract fragment spread names from a GraphQL source.
  /// Matches `...FragmentName` patterns (excluding inline fragments `... on Type`).
  static func parseFragmentReferences(_ source: String) -> Set<String> {
    let tokens = GraphQLLexer.tokenize(source)
    var names: Set<String> = []
    for (index, token) in tokens.enumerated().dropLast() where token.text == "..." {
      let next = tokens[index + 1]
      if next.kind == .name, next.text != "on" { names.insert(next.text) }
    }
    return names
  }

  /// Resolve all fragments transitively referenced by an operation (BFS).
  static func resolveReferencedFragments(
    for operation: GraphQLOperation,
    allOperations: [GraphQLOperation]
  ) -> [GraphQLOperation] {
    let fragmentsByName = Dictionary(
      allOperations
        .filter { $0.operationType == .fragment }
        .map { ($0.name, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    var resolved: [GraphQLOperation] = []
    var seen: Set<String> = []
    var queue = parseFragmentReferences(operation.source).sorted()

    while !queue.isEmpty {
      let name = queue.removeFirst()
      guard !seen.contains(name) else { continue }
      seen.insert(name)
      guard let fragment = fragmentsByName[name] else { continue }
      resolved.append(fragment)
      let transitive = parseFragmentReferences(fragment.source)
      for ref in transitive.sorted() where !seen.contains(ref) {
        queue.append(ref)
      }
    }

    return resolved
  }

  private static func parseOperationHeader(
    _ line: String
  ) -> (GraphQLOperation.OperationType, String)? {
    let keywords: [(String, GraphQLOperation.OperationType)] = [
      ("fragment ", .fragment),
      ("query ", .query),
      ("mutation ", .mutation),
      ("subscription ", .subscription),
    ]

    for (keyword, type) in keywords {
      if line.hasPrefix(keyword) {
        let rest = line.dropFirst(keyword.count)
        // Extract the name (everything before '(' or '{' or ' ')
        let name = rest.prefix { $0 != "(" && $0 != "{" && $0 != " " }
        if !name.isEmpty {
          return (type, String(name))
        }
      }
    }

    return nil
  }
}
