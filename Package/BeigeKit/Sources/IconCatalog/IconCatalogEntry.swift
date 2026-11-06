import Foundation

/// A single icon entry from the catalog manifest.
public struct IconCatalogEntry: Codable, Identifiable, Equatable, Sendable {
  public let id: String
  public let name: String
  public let resourceName: String
  public let resourceId: Int
  public let source: String
  public let sourceFile: String
  public let era: String
  public let category: String
  public let resourceType: String
  public let size: [Int]
  public let colorDepth: Int
  public let file: String
  /// When it came into the library; nil for older catalogs.
  public var addedAt: Date?

  public var width: Int { size.first ?? 0 }
  public var height: Int { size.count > 1 ? size[1] : 0 }

  public var sizeLabel: String { "\(width)x\(height)" }

  public var colorLabel: String {
    switch colorDepth {
    case 1: "1-bit"
    case 4: "4-bit (16 colors)"
    case 8: "8-bit (256 colors)"
    default: "\(colorDepth)-bit"
    }
  }

  public var iconPurpose: IconPurpose {
    if resourceType == "CURS" || resourceType == "crsr" {
      return .cursor
    }
    let appIconTypes: Set<String> = ["ICN#", "icl4", "icl8", "ics#", "ics4", "ics8", "ICON"]
    if appIconTypes.contains(resourceType) && resourceId == 128 {
      return .appIcon
    }
    return .uiElement
  }
}

/// Classification of an icon's purpose.
public enum IconPurpose: String, CaseIterable, Sendable, Hashable {
  case appIcon = "App Icon"
  case cursor = "Cursor"
  case uiElement = "UI Element"
}

/// Top-level structure of catalog.json.
struct IconCatalogManifest: Codable {
  init(version: Int, generatedBy: String, totalIcons: Int, icons: [IconCatalogEntry]) {
    self.version = version
    self.generatedBy = generatedBy
    self.totalIcons = totalIcons
    self.icons = icons
  }

  let version: Int
  let generatedBy: String
  let totalIcons: Int
  let icons: [IconCatalogEntry]
}
