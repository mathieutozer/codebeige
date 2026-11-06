import Foundation

/// Stable PascalCase identifiers for generated build targets and C++ types.
/// User-facing names remain unchanged in the document and Classic window title.
public enum SourceIdentifier {
  public static func pascalCase(_ name: String) -> String {
    let words = name.unicodeScalars.split { scalar in
      !((65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        || (48...57).contains(scalar.value))
    }
    let identifier = words.map { word in
      let text = String(word)
      return text.prefix(1).uppercased() + text.dropFirst()
    }.joined()
    guard let first = identifier.first else { return "App" }
    return first.isNumber ? "App" + identifier : identifier
  }
}
