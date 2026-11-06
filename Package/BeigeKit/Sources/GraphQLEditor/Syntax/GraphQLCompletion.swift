import Foundation

struct GraphQLCompletionItem: Equatable, Identifiable {
  enum Kind: Equatable {
    case field, argument, type, fragment, keyword, variable, enumValue, directive
  }

  var id: String { "\(kind)-\(label)" }
  let label: String
  let kind: Kind
  /// The type shown on the right, e.g. `[Film!]!`.
  var detail: String?
  var documentation: String?
}

struct GraphQLCompletionResult: Equatable {
  /// The text the chosen item replaces: the word being typed.
  let replaceRange: NSRange
  let items: [GraphQLCompletionItem]
}

/// Schema-aware completions for a cursor position in a GraphQL document. It
/// reads the tokens before the cursor to find the enclosing selection set's
/// type, so it works while the rest of the document is still unfinished.
struct GraphQLCompletion {
  let schema: GraphQLSchema
  /// Fragments the document can spread: name and type condition.
  var fragments: [(name: String, typeCondition: String)] = []

  func complete(_ text: String, at cursor: Int) -> GraphQLCompletionResult? {
    let tokens = GraphQLLexer.tokenize(text)
    // The word being typed, if the cursor is in or just after a name.
    var replaceRange = NSRange(location: cursor, length: 0)
    var prefix = ""
    var before = tokens.filter { $0.end <= cursor }
    if let current = tokens.first(where: { $0.range.location < cursor && cursor <= $0.end }) {
      if current.kind == .comment || current.kind == .string { return nil }
      if current.kind == .name {
        replaceRange = current.range
        prefix = (current.text as NSString).substring(to: cursor - current.range.location)
        before = tokens.filter { $0.end <= current.range.location }
      }
    }

    let context = Context(tokens: before, schema: schema)
    let items = candidates(in: context, tokens: tokens)
    let filtered = filter(items, prefix: prefix)
    guard !filtered.isEmpty else { return nil }
    return GraphQLCompletionResult(replaceRange: replaceRange, items: filtered)
  }

  // MARK: - Candidates

  private func candidates(in context: Context, tokens: [GraphQLToken]) -> [GraphQLCompletionItem] {
    let previous = context.previous?.text
    if previous == "@" {
      return ["include", "skip"].map {
        GraphQLCompletionItem(label: $0, kind: .directive, detail: "if: Boolean!")
      }
    }
    if previous == "$" {
      return declaredVariables(tokens).map { GraphQLCompletionItem(label: $0.name, kind: .variable, detail: $0.type) }
    }

    switch context.frame {
    case .document:
      if previous == "on" { return typeItems { [.object, .interface, .union].contains($0.kind) } }
      if previous == nil || previous == "}" {
        return ["query", "mutation", "subscription", "fragment"].map {
          GraphQLCompletionItem(label: $0, kind: .keyword)
        }
      }
      return []

    case .variableDefinitions:
      if previous == ":" || previous == "[" {
        return typeItems { [.scalar, .enum, .inputObject].contains($0.kind) }
      }
      return []

    case .selection(let typeName):
      if previous == "...", let typeName {
        let spreadable = fragments.filter { $0.typeCondition == typeName || possible(typeName, $0.typeCondition) }
        return spreadable.map { GraphQLCompletionItem(label: $0.name, kind: .fragment, detail: "on \($0.typeCondition)") }
          + [GraphQLCompletionItem(label: "on", kind: .keyword)]
      }
      if previous == "on", context.beforePrevious?.text == "..." {
        return typeItems { [.object, .interface, .union].contains($0.kind) }
      }
      guard let typeName, let type = schema.type(named: typeName) else { return [] }
      return type.fields.map(fieldItem)
        + [GraphQLCompletionItem(label: "__typename", kind: .field, detail: "String!", documentation: "The name of this object's type.")]

    case .arguments(let field, let used):
      guard let field else { return [] }
      if previous == ":", let argument = context.argument.flatMap({ name in field.arguments.first { $0.name == name } }) {
        return valueItems(for: argument.type, tokens: tokens)
      }
      if previous == "(" || context.previous.map(Context.endsValue) == true {
        return field.arguments.filter { !used.contains($0.name) }.map {
          GraphQLCompletionItem(label: $0.name, kind: .argument, detail: $0.type.displayName, documentation: $0.description)
        }
      }
      return []

    case .value:
      return []
    }
  }

  private func fieldItem(_ field: GraphQLField) -> GraphQLCompletionItem {
    GraphQLCompletionItem(label: field.name, kind: .field, detail: field.type.displayName, documentation: field.description)
  }

  private func typeItems(_ include: (GraphQLType) -> Bool) -> [GraphQLCompletionItem] {
    schema.types.values.filter(include).sorted { $0.name < $1.name }.map {
      GraphQLCompletionItem(label: $0.name, kind: .type, detail: $0.kind.rawValue.lowercased(), documentation: $0.description)
    }
  }

  private func valueItems(for type: GraphQLTypeRef, tokens: [GraphQLToken]) -> [GraphQLCompletionItem] {
    var items = declaredVariables(tokens).filter { $0.type.trimmingCharacters(in: ["!"]) == type.displayName.trimmingCharacters(in: ["!"]) }
      .map { GraphQLCompletionItem(label: "$" + $0.name, kind: .variable, detail: $0.type) }
    if !type.isList, let named = schema.type(named: type.namedType) {
      items += (named.enumValues ?? []).map { GraphQLCompletionItem(label: $0, kind: .enumValue, detail: named.name) }
    }
    if type.namedType == "Boolean" {
      items += ["true", "false"].map { GraphQLCompletionItem(label: $0, kind: .keyword, detail: "Boolean") }
    }
    return items
  }

  /// Whether a fragment on `condition` can apply inside `typeName`: the same
  /// type, or an interface or union the type belongs to (approximated by
  /// the condition not being an object type).
  private func possible(_ typeName: String, _ condition: String) -> Bool {
    guard let conditionType = schema.type(named: condition) else { return false }
    return conditionType.kind == .interface || conditionType.kind == .union
  }

  /// `$name: Type` pairs from the document's variable definitions.
  private func declaredVariables(_ tokens: [GraphQLToken]) -> [(name: String, type: String)] {
    var result: [(String, String)] = []
    var depth = 0
    var braceDepth = 0
    var index = 0
    while index < tokens.count {
      let token = tokens[index]
      switch token.text {
      case "{": braceDepth += 1
      case "}": braceDepth -= 1
      case "(": depth += 1
      case ")": depth -= 1
      default: break
      }
      if braceDepth == 0, depth == 1, token.text == "$", index + 2 < tokens.count, tokens[index + 2].text == ":" {
        var type = ""
        var cursor = index + 3
        while cursor < tokens.count, ["[", "]", "!"].contains(tokens[cursor].text) || (tokens[cursor].kind == .name && (type.isEmpty || type.hasSuffix("["))) {
          type += tokens[cursor].text
          cursor += 1
        }
        result.append((tokens[index + 1].text, type))
      }
      index += 1
    }
    return result
  }

  private func filter(_ items: [GraphQLCompletionItem], prefix: String) -> [GraphQLCompletionItem] {
    guard !prefix.isEmpty else { return items }
    let lower = prefix.lowercased()
    let starts = items.filter { $0.label.lowercased().hasPrefix(lower) }
    let contains = items.filter { !$0.label.lowercased().hasPrefix(lower) && $0.label.lowercased().contains(lower) }
    // Nothing to offer once the word is complete.
    if starts.count == 1, contains.isEmpty, starts[0].label == prefix { return [] }
    return starts + contains
  }
}

// MARK: - Context

extension GraphQLCompletion {
  enum Frame {
    case document
    case variableDefinitions
    case selection(String?)
    /// A field's arguments, and the argument names already given.
    case arguments(GraphQLField?, Set<String>)
    case value
  }

  /// Where the cursor sits, worked out by replaying the tokens before it.
  struct Context {
    var frame: Frame = .document
    var previous: GraphQLToken?
    var beforePrevious: GraphQLToken?
    /// The argument whose value is being written.
    var argument: String?

    init(tokens: [GraphQLToken], schema: GraphQLSchema) {
      var stack: [Frame] = []
      var definitionKeyword: String?
      var typeCondition: String?
      var lastField: GraphQLField?
      var inlineType: String?
      let significant = tokens.filter { $0.kind != .comment }

      for (index, token) in significant.enumerated() {
        let next = index + 1 < significant.count ? significant[index + 1] : nil
        let prior = index > 0 ? significant[index - 1] : nil
        let top = stack.last ?? .document

        switch token.text {
        case "{":
          switch top {
          case .document:
            let root: String?
            switch definitionKeyword {
            case "fragment": root = typeCondition
            case "mutation": root = schema.mutationType
            case "subscription": root = schema.subscriptionType
            default: root = schema.queryType
            }
            stack.append(.selection(root))
          case .selection:
            stack.append(.selection(inlineType ?? lastField?.type.namedType))
            inlineType = nil
            lastField = nil
          default:
            stack.append(.value)
          }
        case "}":
          _ = stack.popLast()
          if stack.isEmpty {
            definitionKeyword = nil
            typeCondition = nil
          }
        case "(":
          switch top {
          case .document: stack.append(.variableDefinitions)
          case .selection: stack.append(.arguments(lastField, []))
          default: stack.append(.value)
          }
        case ")":
          _ = stack.popLast()
        case "[":
          if case .arguments = top { stack.append(.value) } else if case .value = top { stack.append(.value) }
        case "]":
          if case .value = top { _ = stack.popLast() }
        default:
          guard token.kind == .name else { break }
          switch top {
          case .document:
            if definitionKeyword == nil, prior == nil || prior?.text == "}" {
              definitionKeyword = token.text
            } else if prior?.text == "on" {
              typeCondition = token.text
            }
          case .selection(let typeName):
            if next?.text == ":" { break }  // an alias
            if prior?.text == "..." { break }  // a fragment spread or `on`
            if prior?.text == "@" { break }  // a directive
            if prior?.text == "on", index >= 2, significant[index - 2].text == "..." {
              inlineType = token.text
              break
            }
            lastField = typeName.flatMap { schema.type(named: $0) }?.fields.first { $0.name == token.text }
          case .arguments(let field, var used):
            if next?.text == ":", prior?.text != ":" {
              used.insert(token.text)
              stack[stack.count - 1] = .arguments(field, used)
            }
          default:
            break
          }
        }
      }

      frame = stack.last ?? .document
      previous = significant.last
      beforePrevious = significant.count > 1 ? significant[significant.count - 2] : nil
      if case .arguments = frame, previous?.text == ":", let beforePrevious, beforePrevious.kind == .name {
        argument = beforePrevious.text
      }
    }

    static func endsValue(_ token: GraphQLToken) -> Bool {
      switch token.kind {
      case .name, .string, .number: return true
      case .punctuator: return ["]", "}"].contains(token.text)
      case .comment: return false
      }
    }
  }
}
