import BeigeBrand
import Foundation

/// A set of colours to draw with: one of Apple's tables, or colours taken
/// from icons in the library.
public struct IconPalette: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var colors: [RGBColor]
  /// Where the colours came from, for library palettes ("214 icons from ClarisWorks 4.0").
  public var detail: String?

  public init(id: String = UUID().uuidString, name: String, colors: [RGBColor], detail: String? = nil) {
    self.id = id
    self.name = name
    self.colors = colors
    self.detail = detail
  }

  public static let apple8 = IconPalette(id: "apple-8", name: "Apple 8-bit", colors: ApplePalette.eightBit)
  public static let apple4 = IconPalette(id: "apple-4", name: "Apple 4-bit", colors: ApplePalette.fourBit)
  public static let blackAndWhite = IconPalette(id: "apple-1", name: "Black & White", colors: ApplePalette.oneBit)
  public static let builtIn: [IconPalette] = [.apple8, .apple4, .blackAndWhite]

  public var isBuiltIn: Bool { id.hasPrefix("apple-") }

  /// The distinct colours of some icons, most common first, snapped to the
  /// 8-bit table so anything drawn with them survives in an icl8.
  public static func harvest(from bitmaps: [IconBitmap], name: String, detail: String? = nil, limit: Int = 64)
    -> IconPalette
  {
    var counts: [RGBColor: Int] = [:]
    for bitmap in bitmaps {
      for y in 0..<bitmap.height {
        for x in 0..<bitmap.width where bitmap[x, y].isOpaque {
          counts[ApplePalette.nearest(to: bitmap[x, y].color, in: ApplePalette.eightBit), default: 0] += 1
        }
      }
    }
    let common = counts.sorted { lhs, rhs in
      lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key.hex < rhs.key.hex
    }
    let colors = common.prefix(limit).map(\.key).sorted { $0.luminance > $1.luminance }
    return IconPalette(name: name, colors: colors, detail: detail)
  }
}

/// The icon library on this Mac: icons the user extracted, and palettes
/// taken from them. Code Beige ships none of its own.
public enum IconLibraryLocation {
  /// ~/Library/Application Support/Code Beige/Icon Library, or the folder the
  /// `CodeBeige.iconLibrary` default names (for trying things out).
  public static var directory: URL {
    if let path = UserDefaults.standard.string(forKey: "CodeBeige.iconLibrary"), path.hasPrefix("/") {
      return URL(fileURLWithPath: path, isDirectory: true)
    }
    return AppFolders.support.appendingPathComponent("Icon Library", isDirectory: true)
  }

  public static var palettesFile: URL { directory.appendingPathComponent("palettes.json") }

  public static func loadPalettes() -> [IconPalette] {
    guard let data = try? Data(contentsOf: palettesFile) else { return [] }
    return (try? JSONDecoder().decode([IconPalette].self, from: data)) ?? []
  }

  public static func savePalettes(_ palettes: [IconPalette]) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted]
    try encoder.encode(palettes).write(to: palettesFile, options: .atomic)
  }
}
