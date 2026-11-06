import ClassicIcons
import Foundation

/// An icon the app carries in its resources: a 32×32 and a 16×16, each in
/// layers. Builds turn it into ICN#, icl4, icl8, ics#, ics4 and ics8 with
/// this resource ID.
public struct IconDefinition: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var resourceID: Int
  public var large: IconLayerStack
  /// Nil until someone draws the small icon; builds shrink the large one.
  public var small: IconLayerStack?
  /// The Finder file type this icon stands for: "APPL" for the app itself,
  /// or a document type the app creates. Icons with one go in the bundle.
  public var fileType: String?

  public init(
    id: String = UUID().uuidString, name: String, resourceID: Int, large: IconLayerStack,
    small: IconLayerStack? = nil, fileType: String? = nil
  ) {
    self.id = id
    self.name = name
    self.resourceID = resourceID
    self.large = large
    self.small = small
    self.fileType = fileType
  }

  /// The pixels a build writes.
  public var family: IconFamily {
    IconFamily(large: large.flattened(), small: small?.flattened())
  }

  public static func fromTemplate(
    _ template: IconTemplate, options: IconTemplate.Options, name: String, resourceID: Int, fileType: String? = nil
  ) -> IconDefinition {
    IconDefinition(
      name: name, resourceID: resourceID,
      large: IconLayerStack(size: 32, bitmap: template.render(size: 32, options: options)),
      small: IconLayerStack(size: 16, bitmap: template.render(size: 16, options: options)),
      fileType: fileType)
  }

  public static func blank(name: String, resourceID: Int, fileType: String? = nil) -> IconDefinition {
    IconDefinition(name: name, resourceID: resourceID, large: IconLayerStack(size: 32), fileType: fileType)
  }
}

extension Array where Element == IconDefinition {
  /// The next free resource ID: 128 for the app icon, then upwards.
  public var nextResourceID: Int {
    (map(\.resourceID).max() ?? 127) + 1
  }
}

extension BeigeProject {
  /// The icon the Finder shows for the app: its APPL icon, else (an
  /// extension's or a control panel's) the first icon with a file type.
  public var finderIcon: IconDefinition? {
    icons.first { $0.fileType == "APPL" } ?? icons.first { !($0.fileType ?? "").isEmpty }
  }
}
