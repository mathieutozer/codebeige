import Foundation

/// A project's document on disk: `Name.beige`.
public enum DocumentFile {
  /// The documents' extension.
  public static let pathExtension = "beige"

  /// The file name for a new document called `name`.
  public static func name(_ name: String) -> String { "\(name).\(pathExtension)" }

  /// Whether a file name is a project document's.
  public static func isDocument(_ fileName: String) -> Bool {
    let ext = (fileName as NSString).pathExtension.lowercased()
    let base = (fileName as NSString).deletingPathExtension
    return !base.isEmpty && ext == pathExtension
  }

  public static func isDocument(_ url: URL) -> Bool { isDocument(url.lastPathComponent) }
}
