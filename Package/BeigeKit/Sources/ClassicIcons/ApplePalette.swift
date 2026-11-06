import Foundation

/// An opaque colour, as the classic Mac colour tables store them.
public struct RGBColor: Hashable, Codable, Sendable {
  public var r: UInt8
  public var g: UInt8
  public var b: UInt8

  public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
    self.r = r
    self.g = g
    self.b = b
  }

  /// "#RRGGBB" or "RRGGBB".
  public init?(hex: String) {
    let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
    self.init(UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF))
  }

  public var hex: String { String(format: "#%02X%02X%02X", r, g, b) }

  /// Perceived brightness, 0...255.
  public var luminance: Double { 0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b) }

  func distanceSquared(to other: RGBColor) -> Int {
    let dr = Int(r) - Int(other.r)
    let dg = Int(g) - Int(other.g)
    let db = Int(b) - Int(other.b)
    // Weighted towards green, as the eye is.
    return 3 * dr * dr + 4 * dg * dg + 2 * db * db
  }

  public static let black = RGBColor(0, 0, 0)
  public static let white = RGBColor(255, 255, 255)

  // Codable as a hex string keeps documents readable.
  public init(from decoder: Decoder) throws {
    let string = try decoder.singleValueContainer().decode(String.self)
    guard let color = RGBColor(hex: string) else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a colour: \(string)"))
    }
    self = color
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(hex)
  }
}

/// The colour tables the Toolbox uses for icons: 'clut' 1, 4 and 8.
public enum ApplePalette {
  /// White and black.
  public static let oneBit: [RGBColor] = [.white, .black]

  /// The standard 16-colour table, index 0 (white) to 15 (black).
  public static let fourBit: [RGBColor] = [
    "FFFFFF", "FCF305", "FF6402", "DD0806", "F20884", "4600A5", "0000D4", "02ABEA",
    "1FB714", "006411", "562C05", "90713A", "C0C0C0", "808080", "404040", "000000",
  ].map { RGBColor(hex: $0)! }

  /// The standard 256-colour table: the 6×6×6 cube from white down
  /// (without black), then ramps of red, green, blue and grey, then black.
  public static let eightBit: [RGBColor] = {
    let cube: [UInt8] = [0xFF, 0xCC, 0x99, 0x66, 0x33, 0x00]
    let ramp: [UInt8] = [0xEE, 0xDD, 0xBB, 0xAA, 0x88, 0x77, 0x55, 0x44, 0x22, 0x11]
    var colors: [RGBColor] = []
    for r in cube {
      for g in cube {
        for b in cube where !(r == 0 && g == 0 && b == 0) {
          colors.append(RGBColor(r, g, b))
        }
      }
    }
    colors += ramp.map { RGBColor($0, 0, 0) }
    colors += ramp.map { RGBColor(0, $0, 0) }
    colors += ramp.map { RGBColor(0, 0, $0) }
    colors += ramp.map { RGBColor($0, $0, $0) }
    colors.append(.black)
    return colors
  }()

  /// The index of the closest colour in `palette`.
  public static func nearestIndex(to color: RGBColor, in palette: [RGBColor]) -> Int {
    var best = 0
    var bestDistance = Int.max
    for (index, candidate) in palette.enumerated() {
      let distance = color.distanceSquared(to: candidate)
      if distance < bestDistance {
        best = index
        bestDistance = distance
        if distance == 0 { break }
      }
    }
    return best
  }

  public static func nearest(to color: RGBColor, in palette: [RGBColor]) -> RGBColor {
    palette.isEmpty ? color : palette[nearestIndex(to: color, in: palette)]
  }
}
