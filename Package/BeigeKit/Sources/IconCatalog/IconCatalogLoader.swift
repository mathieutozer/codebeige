import ClassicIcons
import Foundation

/// Loads the icon catalog from the user's icon library. Code Beige ships no
/// icons of its own: the library holds what the user has extracted.
enum IconCatalogLoader {
  /// ~/Library/Application Support/Code Beige/Icon Library, holding catalog.json
  /// and the PNGs it lists.
  static var libraryDirectory: URL { IconLibraryLocation.directory }

  /// All icon entries in the library; empty when there is none yet.
  static func loadCatalog() throws -> [IconCatalogEntry] {
    let url = libraryDirectory.appendingPathComponent("catalog.json")
    guard FileManager.default.fileExists(atPath: url.path) else { return [] }
    let data = try Data(contentsOf: url)
    let manifest = try JSONDecoder().decode(IconCatalogManifest.self, from: data)
    return manifest.icons
  }

  /// Resolve the URL for an icon's PNG file within the library.
  static func imageURL(for entry: IconCatalogEntry) -> URL? {
    // entry.file is a relative path like "system7/applications/SomeIcon_cicn_128.png"
    let url = libraryDirectory.appendingPathComponent(entry.file)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }
}
