import Foundation

/// One icon found in a resource fork, drawn the way the Mac would.
public struct DecodedIcon: Sendable, Identifiable {
  /// The type and ID, e.g. "icl8 128", or "SICN 128.2" for one of a list.
  public var id: String
  public let type: String
  public let resourceID: Int16
  public let name: String?
  public let bitmap: IconBitmap
  /// Bits per pixel.
  public let depth: Int

  public init(id: String, type: String, resourceID: Int16, name: String?, bitmap: IconBitmap, depth: Int) {
    self.id = id
    self.type = type
    self.resourceID = resourceID
    self.name = name
    self.bitmap = bitmap
    self.depth = depth
  }
}

/// Turns icon resources into bitmaps.
public enum IconResourceDecoder {
  /// The order icons are listed in: icon families first, best first.
  static let typeOrder = ["icl8", "icl4", "ICN#", "ics8", "ics4", "ics#", "cicn", "ICON", "SICN", "CURS"]

  /// Every icon in the fork that decodes, ordered by type then ID.
  /// Malformed resources are skipped.
  public static func icons(in fork: ResourceFork) -> [DecodedIcon] {
    var icons: [DecodedIcon] = []
    for resource in fork.resources where typeOrder.contains(resource.type) {
      icons += decode(resource, in: fork)
    }
    return icons.sorted { lhs, rhs in
      let l = typeOrder.firstIndex(of: lhs.type) ?? typeOrder.count
      let r = typeOrder.firstIndex(of: rhs.type) ?? typeOrder.count
      if l != r { return l < r }
      if lhs.resourceID != rhs.resourceID { return lhs.resourceID < rhs.resourceID }
      return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
    }
  }

  /// For each ID with a large icon, its best large (icl8, icl4, ICN#)
  /// and best small (ics8, ics4, ics#) bitmaps. With no small icon,
  /// `IconFamily` scales the large one.
  public static func families(in fork: ResourceFork) -> [Int16: IconFamily] {
    var families: [Int16: IconFamily] = [:]
    let largeIDs = Set(fork.resources.filter { ["icl8", "icl4", "ICN#"].contains($0.type) }.map(\.id))
    for id in largeIDs {
      let large = ["icl8", "icl4", "ICN#"].lazy.compactMap { best(type: $0, id: id, in: fork) }.first
      guard let large else { continue }
      let small = ["ics8", "ics4", "ics#"].lazy.compactMap { best(type: $0, id: id, in: fork) }.first
      families[id] = IconFamily(large: large, small: small)
    }
    return families
  }

  /// Decodes one resource. Most give one icon; SICN gives one per element.
  public static func decode(_ resource: ResourceFork.Resource, in fork: ResourceFork) -> [DecodedIcon] {
    func icon(_ bitmap: IconBitmap?, depth: Int, suffix: String = "") -> [DecodedIcon] {
      guard let bitmap else { return [] }
      return [
        DecodedIcon(
          id: "\(resource.type) \(resource.id)\(suffix)", type: resource.type, resourceID: resource.id,
          name: resource.name, bitmap: bitmap, depth: depth)
      ]
    }
    let data = [UInt8](resource.data)
    switch resource.type {
    case "ICN#": return icon(iconList(data, size: 32), depth: 1)
    case "ics#": return icon(iconList(data, size: 16), depth: 1)
    case "icl4", "icl8", "ics4", "ics8":
      let size = resource.type.hasPrefix("icl") ? 32 : 16
      let depth = resource.type.hasSuffix("8") ? 8 : 4
      let maskType = size == 32 ? "ICN#" : "ics#"
      let mask = fork.resource(maskType, resource.id).flatMap { maskBits([UInt8]($0.data), size: size) }
      return icon(indexed(data, size: size, depth: depth, mask: mask), depth: depth)
    case "ICON":
      return icon(oneBit(data, size: 32, mask: nil, unmaskedWhite: true), depth: 1)
    case "SICN":
      guard !data.isEmpty, data.count % 32 == 0 else { return [] }
      return (0..<data.count / 32).flatMap { index in
        icon(oneBit(Array(data[index * 32..<(index + 1) * 32]), size: 16, mask: nil, unmaskedWhite: false),
          depth: 1, suffix: ".\(index)")
      }
    case "CURS":
      guard data.count >= 64 else { return [] }
      return icon(cursor(Array(data[0..<32]), mask: Array(data[32..<64])), depth: 1)
    case "cicn":
      guard let (bitmap, depth) = colorIcon(data) else { return [] }
      return icon(bitmap, depth: depth)
    default:
      return []
    }
  }

  // MARK: - Black and white

  static func best(type: String, id: Int16, in fork: ResourceFork) -> IconBitmap? {
    guard let resource = fork.resource(type, id) else { return nil }
    return decode(resource, in: fork).first?.bitmap
  }

  static func bit(_ data: [UInt8], rowBytes: Int, x: Int, y: Int) -> Bool {
    let index = y * rowBytes + x / 8
    guard index < data.count else { return false }
    return data[index] & (0x80 >> UInt8(x % 8)) != 0
  }

  /// The second image in an ICN# or ics#, as one flag per pixel.
  static func maskBits(_ data: [UInt8], size: Int) -> [Bool]? {
    let rowBytes = size / 8
    let length = rowBytes * size
    guard data.count >= length * 2 else { return nil }
    let mask = Array(data[length..<length * 2])
    return (0..<size * size).map { bit(mask, rowBytes: rowBytes, x: $0 % size, y: $0 / size) }
  }

  /// ICN# / ics#: image then mask. Masked-out pixels are clear.
  static func iconList(_ data: [UInt8], size: Int) -> IconBitmap? {
    let length = size / 8 * size
    guard data.count >= length * 2 else { return nil }
    return oneBit(Array(data[0..<length]), size: size, mask: Array(data[length..<length * 2]), unmaskedWhite: false)
  }

  /// Set bits black. With a mask, unset bits inside it are white and
  /// everything outside is clear; without one, unset bits are white
  /// (`unmaskedWhite`) or clear.
  static func oneBit(_ image: [UInt8], size: Int, mask: [UInt8]?, unmaskedWhite: Bool) -> IconBitmap? {
    let rowBytes = size / 8
    guard image.count >= rowBytes * size else { return nil }
    var bitmap = IconBitmap(size: size)
    for y in 0..<size {
      for x in 0..<size {
        let set = bit(image, rowBytes: rowBytes, x: x, y: y)
        if let mask {
          guard bit(mask, rowBytes: rowBytes, x: x, y: y) else { continue }
          bitmap[x, y] = IconPixel(set ? .black : .white)
        } else if set {
          bitmap[x, y] = IconPixel(.black)
        } else if unmaskedWhite {
          bitmap[x, y] = IconPixel(.white)
        }
      }
    }
    return bitmap
  }

  /// A CURS: set data bits black (outside the mask they invert the
  /// screen, shown here as black), mask-only bits white, the rest clear.
  static func cursor(_ image: [UInt8], mask: [UInt8]) -> IconBitmap {
    var bitmap = IconBitmap(size: 16)
    for y in 0..<16 {
      for x in 0..<16 {
        if bit(image, rowBytes: 2, x: x, y: y) {
          bitmap[x, y] = IconPixel(.black)
        } else if bit(mask, rowBytes: 2, x: x, y: y) {
          bitmap[x, y] = IconPixel(.white)
        }
      }
    }
    return bitmap
  }

  // MARK: - Colour

  /// icl4 / icl8 / ics4 / ics8 in the system palette, through `mask` if any.
  static func indexed(_ data: [UInt8], size: Int, depth: Int, mask: [Bool]?) -> IconBitmap? {
    guard data.count >= size * size * depth / 8 else { return nil }
    let palette = depth == 8 ? ApplePalette.eightBit : ApplePalette.fourBit
    var bitmap = IconBitmap(size: size)
    for y in 0..<size {
      for x in 0..<size {
        let i = y * size + x
        if let mask, !mask[i] { continue }
        let index = depth == 8 ? Int(data[i]) : Int(i % 2 == 0 ? data[i / 2] >> 4 : data[i / 2] & 0x0F)
        guard index < palette.count else { continue }
        bitmap[x, y] = IconPixel(palette[index])
      }
    }
    return bitmap
  }

  /// A 'cicn': PixMap, mask and 1-bit BitMap headers, then the mask and
  /// 1-bit images, the colour table, and the colour pixels.
  static func colorIcon(_ data: [UInt8]) -> (IconBitmap, Int)? {
    let r = ByteReader(Data(data))
    guard data.count >= 82,
      let pmRowBytes = try? Int(r.uint16(at: 4) & 0x3FFF),
      let top = try? Int(r.int16(at: 6)), let left = try? Int(r.int16(at: 8)),
      let bottom = try? Int(r.int16(at: 10)), let right = try? Int(r.int16(at: 12)),
      let pixelSize = try? Int(r.uint16(at: 32)),
      let maskRowBytes = try? Int(r.uint16(at: 54) & 0x3FFF),
      let maskTop = try? Int(r.int16(at: 56)), let maskBottom = try? Int(r.int16(at: 60)),
      let bmapRowBytes = try? Int(r.uint16(at: 68) & 0x3FFF),
      let bmapTop = try? Int(r.int16(at: 70)), let bmapBottom = try? Int(r.int16(at: 74))
    else { return nil }
    let width = right - left
    let height = bottom - top
    guard (1...256).contains(width), (1...256).contains(height), [1, 2, 4, 8].contains(pixelSize),
      pmRowBytes * 8 >= width * pixelSize
    else { return nil }
    let maskHeight = max(0, maskBottom - maskTop)
    let bmapHeight = max(0, bmapBottom - bmapTop)

    var offset = 82
    let maskLength = maskRowBytes * maskHeight
    guard let maskData = try? [UInt8](r.bytes(offset, maskLength)) else { return nil }
    offset += maskLength + bmapRowBytes * bmapHeight

    // Colour table: seed, flags, count - 1, then (value, r, g, b) entries.
    guard let ctFlags = try? r.uint16(at: offset + 4), let ctSize = try? r.int16(at: offset + 6) else { return nil }
    let entryCount = Int(ctSize) + 1
    guard (0...256).contains(entryCount) else { return nil }
    var byPosition: [RGBColor] = []
    var byValue: [Int: RGBColor] = [:]
    for index in 0..<entryCount {
      let entry = offset + 8 + index * 8
      guard let value = try? r.uint16(at: entry), let red = try? r.uint16(at: entry + 2),
        let green = try? r.uint16(at: entry + 4), let blue = try? r.uint16(at: entry + 6)
      else { return nil }
      let color = RGBColor(UInt8(red >> 8), UInt8(green >> 8), UInt8(blue >> 8))
      byPosition.append(color)
      byValue[Int(value)] = color
    }
    // A device table (high bit of ctFlags) ignores the values.
    let useValues = ctFlags & 0x8000 == 0
    offset += 8 + entryCount * 8

    guard let pixels = try? [UInt8](r.bytes(offset, pmRowBytes * height)) else { return nil }
    var bitmap = IconBitmap(width: width, height: height)
    let perByte = 8 / pixelSize
    let valueMask = UInt8((1 << pixelSize) - 1)
    for y in 0..<height {
      for x in 0..<width {
        if maskRowBytes > 0 {
          guard y < maskHeight, x < maskRowBytes * 8, bit(maskData, rowBytes: maskRowBytes, x: x, y: y) else {
            continue
          }
        }
        let byte = pixels[y * pmRowBytes + x / perByte]
        let shift = UInt8(8 - pixelSize * (x % perByte + 1))
        let value = Int(byte >> shift & valueMask)
        let color =
          (useValues ? byValue[value] : nil) ?? (value < byPosition.count ? byPosition[value] : nil)
          ?? fallbackColor(value, pixelSize: pixelSize)
        bitmap[x, y] = IconPixel(color)
      }
    }
    return (bitmap, pixelSize)
  }

  /// The system palette's colour, when a cicn's own table lacks one.
  static func fallbackColor(_ value: Int, pixelSize: Int) -> RGBColor {
    switch pixelSize {
    case 8: ApplePalette.eightBit[min(value, 255)]
    case 4: ApplePalette.fourBit[min(value, 15)]
    case 1: ApplePalette.oneBit[min(value, 1)]
    default: [RGBColor.white, RGBColor(0xAA, 0xAA, 0xAA), RGBColor(0x55, 0x55, 0x55), .black][min(value, 3)]
    }
  }
}
