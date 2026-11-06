import Foundation

/// A GraphQL token, located in UTF-16 units so it maps straight onto
/// `NSString` and `NSTextView` ranges.
struct GraphQLToken: Equatable {
  enum Kind: Equatable {
    case name
    case punctuator  // ! $ & ( ) : = @ [ ] { } | and ...
    case string
    case number
    case comment
  }

  let kind: Kind
  let text: String
  let range: NSRange

  var end: Int { range.location + range.length }
}

/// Splits GraphQL source into tokens. It never fails: an unterminated string
/// runs to the end of its line and unknown characters are skipped, so it
/// works on half-typed documents.
enum GraphQLLexer {
  static func tokenize(_ source: String) -> [GraphQLToken] {
    tokenize(Array(source.utf16))
  }

  static func tokenize(_ units: [UInt16]) -> [GraphQLToken] {
    var tokens: [GraphQLToken] = []
    var index = 0
    let count = units.count

    func text(_ start: Int, _ end: Int) -> String {
      String(utf16CodeUnits: Array(units[start..<end]), count: end - start)
    }
    func add(_ kind: GraphQLToken.Kind, _ start: Int, _ end: Int) {
      tokens.append(GraphQLToken(kind: kind, text: text(start, end), range: NSRange(location: start, length: end - start)))
    }

    while index < count {
      let unit = units[index]
      switch unit {
      case 0x20, 0x09, 0x0A, 0x0D, 0x2C, 0xFEFF:  // whitespace, commas, BOM
        index += 1

      case 0x23:  // # comment
        let start = index
        while index < count, units[index] != 0x0A, units[index] != 0x0D { index += 1 }
        add(.comment, start, index)

      case 0x22:  // " string or """ block string
        let start = index
        if index + 2 < count, units[index + 1] == 0x22, units[index + 2] == 0x22 {
          index += 3
          while index < count {
            if units[index] == 0x5C, index + 3 < count, units[index + 1] == 0x22, units[index + 2] == 0x22,
              units[index + 3] == 0x22
            {
              index += 4
            } else if index + 2 < count, units[index] == 0x22, units[index + 1] == 0x22, units[index + 2] == 0x22 {
              index += 3
              break
            } else {
              index += 1
            }
          }
          add(.string, start, min(index, count))
        } else {
          index += 1
          while index < count, units[index] != 0x22, units[index] != 0x0A, units[index] != 0x0D {
            index += units[index] == 0x5C ? 2 : 1
          }
          if index < count, units[index] == 0x22 { index += 1 }
          add(.string, start, min(index, count))
        }

      case 0x2E:  // ...
        if index + 2 < count, units[index + 1] == 0x2E, units[index + 2] == 0x2E {
          add(.punctuator, index, index + 3)
          index += 3
        } else {
          add(.punctuator, index, index + 1)
          index += 1
        }

      case 0x21, 0x24, 0x26, 0x28, 0x29, 0x3A, 0x3D, 0x40, 0x5B, 0x5D, 0x7B, 0x7C, 0x7D:
        add(.punctuator, index, index + 1)
        index += 1

      default:
        if isNameStart(unit) {
          let start = index
          while index < count, isNameContinue(units[index]) { index += 1 }
          add(.name, start, index)
        } else if isDigit(unit) || unit == 0x2D {
          let start = index
          index += 1
          while index < count, isDigit(units[index]) || units[index] == 0x2E || units[index] == 0x65
            || units[index] == 0x45 || units[index] == 0x2B || units[index] == 0x2D
          {
            index += 1
          }
          add(.number, start, index)
        } else {
          index += 1
        }
      }
    }
    return tokens
  }

  static func isNameStart(_ unit: UInt16) -> Bool {
    (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) || unit == 0x5F
  }

  static func isNameContinue(_ unit: UInt16) -> Bool {
    isNameStart(unit) || isDigit(unit)
  }

  static func isDigit(_ unit: UInt16) -> Bool {
    unit >= 0x30 && unit <= 0x39
  }
}
