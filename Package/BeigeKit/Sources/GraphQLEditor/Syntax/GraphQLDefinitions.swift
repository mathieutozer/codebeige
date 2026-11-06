import BeigeModels
import Foundation

/// A top-level definition in a GraphQL document, found from tokens so
/// braces in strings and comments, or several definitions on one line, don't
/// confuse it.
struct GraphQLDefinition: Equatable {
  let operationType: GraphQLOperation.OperationType
  let name: String
  /// For fragments, the type after `on`.
  let typeCondition: String?
  /// The definition's text, including comments directly above it.
  let source: String
}

enum GraphQLDefinitions {
  static func split(_ text: String) -> [GraphQLDefinition] {
    let tokens = GraphQLLexer.tokenize(text)
    let string = text as NSString
    var definitions: [GraphQLDefinition] = []
    var index = 0
    var pendingCommentStart: Int?

    while index < tokens.count {
      let token = tokens[index]
      if token.kind == .comment {
        if pendingCommentStart == nil { pendingCommentStart = token.range.location }
        index += 1
        continue
      }
      let type: GraphQLOperation.OperationType?
      switch token.text {
      case "query": type = .query
      case "mutation": type = .mutation
      case "subscription": type = .subscription
      case "fragment": type = .fragment
      case "{": type = .query  // shorthand query
      default: type = nil
      }
      guard let type else {
        pendingCommentStart = nil
        index += 1
        continue
      }
      let start = pendingCommentStart ?? token.range.location
      pendingCommentStart = nil

      var name = ""
      var typeCondition: String?
      if token.text != "{", index + 1 < tokens.count, tokens[index + 1].kind == .name {
        name = tokens[index + 1].text
      }
      // Find the end of the definition's selection set.
      var cursor = index
      var depth = 0
      var parenDepth = 0
      var end = token.end
      scan: while cursor < tokens.count {
        let current = tokens[cursor]
        if type == .fragment, typeCondition == nil, current.text == "on", cursor + 1 < tokens.count {
          typeCondition = tokens[cursor + 1].text
        }
        end = current.end
        cursor += 1
        switch current.text {
        case "(": parenDepth += 1
        case ")": parenDepth -= 1
        case "{": depth += 1
        case "}":
          depth -= 1
          if depth <= 0, parenDepth <= 0 { break scan }
        default: break
        }
      }
      definitions.append(
        GraphQLDefinition(
          operationType: type, name: name, typeCondition: typeCondition,
          source: string.substring(with: NSRange(location: start, length: end - start))))
      index = max(cursor, index + 1)
    }
    return definitions
  }
}
