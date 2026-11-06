import Foundation

/// Pretty-prints GraphQL: one selection per line, two-space indents, and a
/// blank line between definitions. Arguments, variables and values stay on
/// their line. Comments are kept.
enum GraphQLFormatter {
  static func format(_ source: String) -> String {
    let tokens = GraphQLLexer.tokenize(source)
    let units = Array(source.utf16)
    var out = ""
    var indent = 0
    var pendingNewlines = 0
    // Open braces: true for a selection set, false for an object value.
    var braces: [Bool] = []
    var parenDepth = 0
    var bracketDepth = 0
    var previous: GraphQLToken?
    var afterSpreadOn = false

    func emit(_ text: String, space: Bool) {
      if pendingNewlines > 0, !out.isEmpty {
        while out.hasSuffix(" ") { out.removeLast() }
        out += String(repeating: "\n", count: pendingNewlines) + String(repeating: "  ", count: indent)
      } else if space, !out.isEmpty, !out.hasSuffix(" "), !out.hasSuffix("\n") {
        out += " "
      }
      pendingNewlines = 0
      out += text
    }
    func newline(_ count: Int = 1) { pendingNewlines = max(pendingNewlines, count) }

    for (index, token) in tokens.enumerated() {
      let next = index + 1 < tokens.count ? tokens[index + 1] : nil
      let previousText = previous?.text
      let inValue = parenDepth > 0 || bracketDepth > 0 || braces.last == false
      let inSelection = !inValue && braces.last == true
      // A value or argument already ended, so the next one needs a comma.
      let separate = inValue && previous.map(endsValue) == true

      if token.kind == .comment {
        let ownLine = previous.map { units[$0.end..<token.range.location].contains(0x0A) } ?? true
        if ownLine, braces.isEmpty, !out.isEmpty { newline(2) } else if ownLine { newline() }
        emit(token.text, space: true)
        newline()
        continue
      }

      // A new top-level definition.
      if braces.isEmpty, parenDepth == 0, previousText == "}" { newline(2) }

      switch token.text {
      case "{":
        if inValue {
          if separate, bracketDepth > 0 { emit(",", space: false) }
          emit("{", space: previousText != "(" && previousText != "[")
          braces.append(false)
        } else {
          emit("{", space: true)
          braces.append(true)
          indent += 1
          newline()
        }
      case "}":
        if braces.popLast() ?? true {
          indent = max(0, indent - 1)
          newline()
          emit("}", space: false)
        } else {
          emit("}", space: true)
        }
      case "(":
        emit("(", space: false)
        parenDepth += 1
      case ")":
        emit(")", space: false)
        parenDepth = max(0, parenDepth - 1)
      case "[":
        if separate, bracketDepth > 0 { emit(",", space: false) }
        emit("[", space: previousText != "(" && previousText != "[")
        bracketDepth += 1
      case "]":
        emit("]", space: false)
        bracketDepth = max(0, bracketDepth - 1)
      case ":", "!":
        emit(token.text, space: false)
      case "...":
        if inSelection { newline() }
        emit("...", space: true)
      case "@":
        emit("@", space: true)
      case "$":
        if separate { emit(",", space: false) }
        emit("$", space: previousText != "(" && previousText != "[")
      default:
        if inValue {
          let startsArgument = token.kind == .name && next?.text == ":"
          let startsElement = bracketDepth > 0 && previousText != ":"
          if separate, startsArgument || startsElement { emit(",", space: false) }
          emit(token.text, space: !["(", "[", "$", "@"].contains(previousText ?? ""))
        } else if inSelection {
          let continues = [":", "...", "@"].contains(previousText ?? "") || afterSpreadOn
          if !continues { newline() }
          emit(token.text, space: previousText != "@" && (previousText != "..." || token.text == "on"))
        } else {
          emit(token.text, space: previousText != "@" && previousText != "$")
        }
      }
      afterSpreadOn = token.text == "on" && previousText == "..."
      previous = token
    }
    while out.hasSuffix(" ") || out.hasSuffix("\n") { out.removeLast() }
    return out
  }

  private static func endsValue(_ token: GraphQLToken) -> Bool {
    switch token.kind {
    case .name, .string, .number: return true
    case .punctuator: return ["]", "}", "!"].contains(token.text)
    case .comment: return false
    }
  }
}
