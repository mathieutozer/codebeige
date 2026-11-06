import Foundation

/// The resource types of an icon family, large then small.
public enum IconResourceType: String, CaseIterable, Codable, Sendable {
  case icl8 = "icl8"
  case icl4 = "icl4"
  case icnList = "ICN#"
  case ics8 = "ics8"
  case ics4 = "ics4"
  case icsList = "ics#"

  public var size: Int {
    switch self {
    case .icl8, .icl4, .icnList: 32
    case .ics8, .ics4, .icsList: 16
    }
  }

  public var depth: Int {
    switch self {
    case .icl8, .ics8: 8
    case .icl4, .ics4: 4
    case .icnList, .icsList: 1
    }
  }

  public var palette: [RGBColor] {
    switch depth {
    case 8: ApplePalette.eightBit
    case 4: ApplePalette.fourBit
    default: ApplePalette.oneBit
    }
  }
}

/// A large and a small icon, turned into the six resources the Finder and
/// the Icon Utilities look for. Masks come from which pixels are opaque.
public struct IconFamily: Equatable, Sendable {
  public var large: IconBitmap
  public var small: IconBitmap

  public init(large: IconBitmap, small: IconBitmap? = nil) {
    self.large = large
    self.small = small ?? large.scaled(to: 16, 16)
  }

  /// The resource's bytes, as Rez's `data` statement wants them.
  public func data(for type: IconResourceType) -> Data {
    let bitmap = type.size == 32 ? large : small
    switch type.depth {
    case 1: return Self.oneBitImage(bitmap) + Self.mask(bitmap)
    case 4: return Self.packed(bitmap, palette: ApplePalette.fourBit, bits: 4)
    default: return Self.packed(bitmap, palette: ApplePalette.eightBit, bits: 8)
    }
  }

  /// How the resource looks once the Mac draws it.
  public func preview(of type: IconResourceType) -> IconBitmap {
    let bitmap = type.size == 32 ? large : small
    guard type.depth == 1 else { return bitmap.mapped(to: type.palette) }
    var result = IconBitmap(size: type.size)
    for y in 0..<bitmap.height {
      for x in 0..<bitmap.width where bitmap[x, y].isOpaque {
        result[x, y] = IconPixel(Self.isDark(bitmap[x, y].color) ? .black : .white)
      }
    }
    return result
  }

  /// The mask alone, black where the icon is.
  public func maskPreview(size: Int) -> IconBitmap {
    let bitmap = size == 32 ? large : small
    var result = IconBitmap(size: size)
    for y in 0..<size {
      for x in 0..<size where bitmap[x, y].isOpaque { result[x, y] = IconPixel(.black) }
    }
    return result
  }

  // MARK: - Encoding

  static func isDark(_ color: RGBColor) -> Bool { color.luminance < 128 }

  /// One bit per pixel, rows padded to whole bytes; set means black.
  static func oneBitImage(_ bitmap: IconBitmap) -> Data {
    bits(bitmap) { $0.isOpaque && isDark($0.color) }
  }

  static func mask(_ bitmap: IconBitmap) -> Data {
    bits(bitmap) { $0.isOpaque }
  }

  private static func bits(_ bitmap: IconBitmap, _ isSet: (IconPixel) -> Bool) -> Data {
    let rowBytes = (bitmap.width + 7) / 8
    var data = Data(count: rowBytes * bitmap.height)
    for y in 0..<bitmap.height {
      for x in 0..<bitmap.width where isSet(bitmap[x, y]) {
        data[y * rowBytes + x / 8] |= 0x80 >> UInt8(x % 8)
      }
    }
    return data
  }

  /// Colour table indices, `bits` per pixel. Clear pixels are white (0);
  /// the mask in ICN# or ics# hides them.
  private static func packed(_ bitmap: IconBitmap, palette: [RGBColor], bits: Int) -> Data {
    var cache: [RGBColor: UInt8] = [:]
    var indices: [UInt8] = []
    for y in 0..<bitmap.height {
      for x in 0..<bitmap.width {
        let pixel = bitmap[x, y]
        guard pixel.isOpaque else {
          indices.append(0)
          continue
        }
        let index = cache[pixel.color] ?? UInt8(ApplePalette.nearestIndex(to: pixel.color, in: palette))
        cache[pixel.color] = index
        indices.append(index)
      }
    }
    guard bits == 4 else { return Data(indices) }
    return Data(stride(from: 0, to: indices.count, by: 2).map { indices[$0] << 4 | indices[$0 + 1] })
  }
}
