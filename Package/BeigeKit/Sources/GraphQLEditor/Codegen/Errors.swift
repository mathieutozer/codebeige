import Foundation

enum CodegenError: Error, CustomStringConvertible {
  case fileNotFound(String)
  case invalidSchema(String)
  case parseError(String)
  case generationError(String)
  case unknownType(String)
  case fragmentNotFound(String)

  var description: String {
    switch self {
    case .fileNotFound(let path):
      return "File not found: \(path)"
    case .invalidSchema(let message):
      return "Invalid schema: \(message)"
    case .parseError(let message):
      return "Parse error: \(message)"
    case .generationError(let message):
      return "Generation error: \(message)"
    case .unknownType(let name):
      return "Unknown type: \(name)"
    case .fragmentNotFound(let name):
      return "Fragment not found: \(name)"
    }
  }
}
