import Foundation

/// JSON text helpers that keep the server's key order, which follows the
/// query's selections. `JSONSerialization` would reorder the keys.
enum JSONText {
  /// Re-indents JSON with two spaces, leaving strings untouched.
  static func prettyPrinted(_ data: Data) -> String {
    let text = String(decoding: data, as: UTF8.self)
    var out = ""
    out.reserveCapacity(text.utf8.count * 2)
    var indent = 0
    var inString = false
    var escaped = false
    var pendingNewline = false

    func newline() { out += "\n" + String(repeating: "  ", count: indent) }

    for character in text {
      if inString {
        out.append(character)
        if escaped {
          escaped = false
        } else if character == "\\" {
          escaped = true
        } else if character == "\"" {
          inString = false
        }
        continue
      }
      if character.isWhitespace { continue }
      if pendingNewline {
        pendingNewline = false
        if character == "}" || character == "]" {
          // An empty object or array stays on one line.
          indent -= 1
          out.append(character)
          continue
        }
        newline()
      }
      switch character {
      case "{", "[":
        out.append(character)
        indent += 1
        pendingNewline = true
      case "}", "]":
        indent -= 1
        newline()
        out.append(character)
      case ",":
        out.append(",")
        newline()
      case ":":
        out += ": "
      case "\"":
        inString = true
        out.append(character)
      default:
        out.append(character)
      }
    }
    return out
  }

  /// Token ranges for colouring JSON: keys, strings, numbers and literals.
  enum Kind { case key, string, number, literal }

  static func tokens(_ text: String) -> [(Kind, NSRange)] {
    let units = Array(text.utf16)
    var result: [(Kind, NSRange)] = []
    var index = 0
    while index < units.count {
      let unit = units[index]
      if unit == 0x22 {
        let start = index
        index += 1
        while index < units.count, units[index] != 0x22 {
          index += units[index] == 0x5C ? 2 : 1
        }
        index = min(index + 1, units.count)
        // A string followed by a colon is a key.
        var look = index
        while look < units.count, units[look] == 0x20 || units[look] == 0x0A || units[look] == 0x09 { look += 1 }
        let isKey = look < units.count && units[look] == 0x3A
        result.append((isKey ? .key : .string, NSRange(location: start, length: index - start)))
      } else if (unit >= 0x30 && unit <= 0x39) || unit == 0x2D {
        let start = index
        while index < units.count, (units[index] >= 0x30 && units[index] <= 0x39) || [0x2D, 0x2E, 0x65, 0x45, 0x2B].contains(units[index]) {
          index += 1
        }
        result.append((.number, NSRange(location: start, length: index - start)))
      } else if unit == 0x74 || unit == 0x66 || unit == 0x6E {  // true, false, null
        let start = index
        while index < units.count, units[index] >= 0x61 && units[index] <= 0x7A { index += 1 }
        result.append((.literal, NSRange(location: start, length: index - start)))
      } else {
        index += 1
      }
    }
    return result
  }
}
