import BeigeBrand
import ClassicIcons
import Foundation

/// Writes icons into the library: a PNG per icon under the source's folder,
/// listed in catalog.json.
enum IconLibraryStore {
  static var directory: URL { IconLibraryLocation.directory }

  static func loadManifest() -> IconCatalogManifest {
    let url = directory.appendingPathComponent("catalog.json")
    guard let data = try? Data(contentsOf: url),
      let manifest = try? JSONDecoder().decode(IconCatalogManifest.self, from: data)
    else { return IconCatalogManifest(version: 1, generatedBy: AppBrand.name, totalIcons: 0, icons: []) }
    return manifest
  }

  static func save(_ icons: [IconCatalogEntry]) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let manifest = IconCatalogManifest(version: 1, generatedBy: AppBrand.name, totalIcons: icons.count, icons: icons)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(manifest).write(to: directory.appendingPathComponent("catalog.json"), options: .atomic)
  }

  /// Adds the icons of each file as its own source. Returns the new entries.
  static func add(_ files: [ExtractionResult.File], origin: String) throws -> [IconCatalogEntry] {
    var all = loadManifest().icons
    let now = Date()
    var added: [IconCatalogEntry] = []
    for file in files {
      let folder = "sources/\(slug(file.name))-\(UUID().uuidString.prefix(6))"
      let folderURL = directory.appendingPathComponent(folder)
      try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
      for icon in file.icons {
        guard let png = icon.bitmap.pngData() else { continue }
        let fileName = "\(slug(icon.type))_\(icon.id.split(separator: " ").last ?? "0").png"
        try png.write(to: folderURL.appendingPathComponent(fileName))
        let entry = IconCatalogEntry(
          id: "\(folder)/\(fileName)", name: icon.name.flatMap { $0.isEmpty ? nil : $0 } ?? "\(file.name) \(icon.resourceID)",
          resourceName: icon.name ?? "", resourceId: Int(icon.resourceID), source: file.name, sourceFile: origin,
          era: "classic", category: file.type == "APPL" ? "applications" : "files", resourceType: icon.type,
          size: [icon.bitmap.width, icon.bitmap.height], colorDepth: icon.depth, file: "\(folder)/\(fileName)",
          addedAt: now)
        added.append(entry)
      }
    }
    all.removeAll { entry in added.contains { $0.id == entry.id } }
    all += added
    try save(all)
    return added
  }

  /// Forgets a source and deletes its pictures.
  static func removeSource(_ source: String) throws {
    var all = loadManifest().icons
    let folders = Set(all.filter { $0.source == source }.map { ($0.file as NSString).deletingLastPathComponent })
    all.removeAll { $0.source == source }
    try save(all)
    for folder in folders where folder.hasPrefix("sources/") {
      try? FileManager.default.removeItem(at: directory.appendingPathComponent(folder))
    }
  }

  static func bitmap(for entry: IconCatalogEntry) -> IconBitmap? {
    guard let url = IconCatalogLoader.imageURL(for: entry), let data = try? Data(contentsOf: url) else { return nil }
    return IconBitmap(imageData: data)
  }

  /// The icon family the entry belongs to: same source, same resource ID.
  static func family(of entry: IconCatalogEntry, in icons: [IconCatalogEntry]) -> [IconCatalogEntry] {
    let order = ["icl8", "icl4", "ICN#", "ics8", "ics4", "ics#"]
    return icons
      .filter { $0.source == entry.source && $0.resourceId == entry.resourceId && order.contains($0.resourceType) }
      .sorted { (order.firstIndex(of: $0.resourceType) ?? 9) < (order.firstIndex(of: $1.resourceType) ?? 9) }
  }

  /// The best large and small pictures of the entry's family, for editing.
  static func editableFamily(of entry: IconCatalogEntry, in icons: [IconCatalogEntry]) -> (large: IconBitmap, small: IconBitmap?)? {
    let members = family(of: entry, in: icons)
    let large = members.first { $0.width == 32 }.flatMap(bitmap(for:))
      ?? bitmap(for: entry).map { $0.width == 32 ? $0 : $0.scaled(to: 32, 32) }
    guard let large else { return nil }
    let small = members.first { $0.width == 16 }.flatMap(bitmap(for:))
    return (large, small)
  }

  static func savePalette(_ palette: IconPalette) throws {
    var palettes = IconLibraryLocation.loadPalettes()
    palettes.removeAll { $0.name == palette.name }
    palettes.append(palette)
    try IconLibraryLocation.savePalettes(palettes)
  }

  static func deletePalette(id: String) throws {
    try IconLibraryLocation.savePalettes(IconLibraryLocation.loadPalettes().filter { $0.id != id })
  }

  private static func slug(_ name: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_.#"))
    let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
    return String(cleaned.replacingOccurrences(of: "#", with: "-hash").prefix(60))
  }
}
