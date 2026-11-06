import ClassicIcons
import Foundation

/// The icon library, for code outside the window: MCP tools add files and
/// read what's there. The window reloads when it changes.
public enum IconLibrary {
  public static let didChange = Notification.Name("CodeBeige.iconLibraryDidChange")
  /// Asks the app to open the Icon Library window.
  public static let showRequested = Notification.Name("CodeBeige.iconLibraryShowRequested")

  public struct Summary: Sendable {
    public var added: Int
    public var files: [String]
    public var skipped: [String]
  }

  /// Extracts every icon from the files and folders and adds each file as a
  /// source.
  public static func add(_ urls: [URL]) throws -> Summary {
    let result = IconExtractor.extract(from: urls)
    let title = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
    let added = try IconLibraryStore.add(result.files, origin: title)
    NotificationCenter.default.post(name: didChange, object: nil)
    return Summary(
      added: added.count, files: result.files.map(\.name), skipped: result.skipped.map { "\($0.name): \($0.reason)" })
  }

  /// Sources with their icon counts, and the palettes.
  public static func contents() -> (sources: [(name: String, count: Int)], palettes: [IconPalette]) {
    let icons = IconLibraryStore.loadManifest().icons
    let sources = Dictionary(grouping: icons, by: \.source).map { ($0.key, $0.value.count) }.sorted { $0.0 < $1.0 }
    return (sources, IconLibraryLocation.loadPalettes())
  }

  /// A palette of the colours in every icon of a source.
  public static func makePalette(fromSource source: String) throws -> IconPalette {
    let entries = IconLibraryStore.loadManifest().icons.filter { $0.source == source }
    guard !entries.isEmpty else { throw CocoaError(.fileNoSuchFile) }
    let bitmaps = entries.compactMap(IconLibraryStore.bitmap(for:))
    let palette = IconPalette.harvest(from: bitmaps, name: source, detail: "Colours from \(bitmaps.count) icons in \(source)")
    try IconLibraryStore.savePalette(palette)
    NotificationCenter.default.post(name: didChange, object: nil)
    return palette
  }
}
