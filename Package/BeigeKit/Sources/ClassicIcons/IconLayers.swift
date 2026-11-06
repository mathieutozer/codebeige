import Foundation

/// One layer of an icon. Ported from IconForge.
public struct IconLayer: Codable, Equatable, Sendable, Identifiable {
  public var id: UUID
  public var name: String
  public var bitmap: IconBitmap
  public var isVisible: Bool
  public var isLocked: Bool

  public init(
    id: UUID = UUID(), name: String = "Layer", bitmap: IconBitmap, isVisible: Bool = true, isLocked: Bool = false
  ) {
    self.id = id
    self.name = name
    self.bitmap = bitmap
    self.isVisible = isVisible
    self.isLocked = isLocked
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    bitmap = try container.decode(IconBitmap.self, forKey: .bitmap)
    isVisible = try container.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
    isLocked = try container.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
  }
}

/// The layers of one icon size, topmost first.
public struct IconLayerStack: Codable, Equatable, Sendable {
  public var layers: [IconLayer]
  public var activeLayerID: UUID?

  public init(layers: [IconLayer], activeLayerID: UUID? = nil) {
    self.layers = layers
    self.activeLayerID = activeLayerID ?? layers.first?.id
  }

  public init(size: Int, bitmap: IconBitmap? = nil) {
    let layer = IconLayer(name: "Background", bitmap: bitmap ?? IconBitmap(size: size))
    self.init(layers: [layer])
  }

  public var size: Int { layers.first?.bitmap.width ?? 32 }

  public var activeIndex: Int? {
    layers.firstIndex { $0.id == activeLayerID } ?? (layers.isEmpty ? nil : 0)
  }

  public var activeLayer: IconLayer? { activeIndex.map { layers[$0] } }

  /// Visible layers drawn bottom to top.
  public func flattened() -> IconBitmap {
    var result = IconBitmap(size: size)
    for layer in layers.reversed() where layer.isVisible {
      result = result.composited(with: layer.bitmap)
    }
    return result
  }

  /// A new empty layer above the active one.
  public mutating func addLayer(name: String? = nil) {
    let layer = IconLayer(name: name ?? "Layer \(layers.count + 1)", bitmap: IconBitmap(size: size))
    layers.insert(layer, at: activeIndex ?? 0)
    activeLayerID = layer.id
  }

  public mutating func removeLayer(id: UUID) {
    guard layers.count > 1, let index = layers.firstIndex(where: { $0.id == id }) else { return }
    layers.remove(at: index)
    if activeLayerID == id { activeLayerID = layers[min(index, layers.count - 1)].id }
  }

  public mutating func moveLayer(from source: Int, to destination: Int) {
    guard source != destination, layers.indices.contains(source), layers.indices.contains(destination) else { return }
    layers.insert(layers.remove(at: source), at: destination)
  }

  public mutating func duplicateLayer(id: UUID) {
    guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
    var copy = layers[index]
    copy.id = UUID()
    copy.name += " Copy"
    copy.isLocked = false
    layers.insert(copy, at: index)
    activeLayerID = copy.id
  }

  /// Draws the active layer into the one below it.
  public mutating func mergeDown() {
    guard let index = activeIndex, index < layers.count - 1 else { return }
    let top = layers.remove(at: index)
    if top.isVisible { layers[index].bitmap = layers[index].bitmap.composited(with: top.bitmap) }
    activeLayerID = layers[index].id
  }

  public mutating func flatten() {
    let layer = IconLayer(name: "Background", bitmap: flattened())
    layers = [layer]
    activeLayerID = layer.id
  }
}
