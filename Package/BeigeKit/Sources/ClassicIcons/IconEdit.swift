import Foundation

/// One change to an icon's pixels: what an agent sends to draw. A nil
/// colour means clear.
public enum IconEdit: Sendable {
  case pixels([(x: Int, y: Int)], RGBColor?)
  case line(from: (x: Int, y: Int), to: (x: Int, y: Int), RGBColor?)
  case rectangle(from: (x: Int, y: Int), to: (x: Int, y: Int), RGBColor?, filled: Bool)
  case oval(from: (x: Int, y: Int), to: (x: Int, y: Int), RGBColor?, filled: Bool)
  case fill(at: (x: Int, y: Int), RGBColor?)
  /// Text rows painted from `origin`, one character per pixel. Characters
  /// the legend doesn't name leave the pixel alone.
  case rows(origin: (x: Int, y: Int), rows: [String], legend: [Character: RGBColor?])
  case replaceColor(RGBColor, with: RGBColor?)
  case adjust(ColorAdjustment)
  case mapToPalette([RGBColor])
  case shift(dx: Int, dy: Int)
  case flipHorizontally
  case flipVertically
  case outline(RGBColor)
  case clear
}

/// Hue in degrees, saturation and brightness as multipliers, and contrast
/// around the middle grey.
public struct ColorAdjustment: Equatable, Sendable {
  public var hue: Double
  public var saturation: Double
  public var brightness: Double
  public var contrast: Double

  public init(hue: Double = 0, saturation: Double = 1, brightness: Double = 1, contrast: Double = 1) {
    self.hue = hue
    self.saturation = saturation
    self.brightness = brightness
    self.contrast = contrast
  }

  public func apply(to color: RGBColor) -> RGBColor {
    var (h, s, v) = color.hsb
    h = (h + hue / 360).truncatingRemainder(dividingBy: 1)
    if h < 0 { h += 1 }
    s = min(1, max(0, s * saturation))
    v = min(1, max(0, v * brightness))
    var result = RGBColor(hue: h, saturation: s, brightness: v)
    if contrast != 1 {
      func c(_ value: UInt8) -> UInt8 { UInt8(min(255, max(0, (Double(value) - 127.5) * contrast + 127.5))) }
      result = RGBColor(c(result.r), c(result.g), c(result.b))
    }
    return result
  }
}

extension RGBColor {
  /// Hue, saturation and brightness, each 0...1.
  public var hsb: (Double, Double, Double) {
    let r = Double(self.r) / 255, g = Double(self.g) / 255, b = Double(self.b) / 255
    let maximum = max(r, g, b), minimum = min(r, g, b), delta = maximum - minimum
    var hue = 0.0
    if delta > 0 {
      if maximum == r {
        hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
      } else if maximum == g {
        hue = (b - r) / delta + 2
      } else {
        hue = (r - g) / delta + 4
      }
      hue /= 6
      if hue < 0 { hue += 1 }
    }
    return (hue, maximum == 0 ? 0 : delta / maximum, maximum)
  }

  public init(hue: Double, saturation: Double, brightness: Double) {
    let h = hue * 6, c = brightness * saturation, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
    let m = brightness - c
    let (r, g, b): (Double, Double, Double) =
      switch Int(h) % 6 {
      case 0: (c, x, 0)
      case 1: (x, c, 0)
      case 2: (0, c, x)
      case 3: (0, x, c)
      case 4: (x, 0, c)
      default: (c, 0, x)
      }
    func byte(_ v: Double) -> UInt8 { UInt8(min(255, max(0, ((v + m) * 255).rounded()))) }
    self.init(byte(r), byte(g), byte(b))
  }
}

extension IconBitmap {
  /// Applies the edit. With a palette, every colour drawn snaps to it.
  public mutating func apply(_ edit: IconEdit, snapTo palette: [RGBColor]? = nil) {
    func snap(_ color: RGBColor?) -> RGBColor? {
      guard let color, let palette, !palette.isEmpty else { return color }
      return ApplePalette.nearest(to: color, in: palette)
    }
    switch edit {
    case .pixels(let points, let color):
      for point in points { plot(point.x, point.y, snap(color)) }
    case .line(let from, let to, let color):
      line(from: from, to: to, color: snap(color))
    case .rectangle(let from, let to, let color, let filled):
      rectangle(from: from, to: to, color: snap(color), filled: filled)
    case .oval(let from, let to, let color, let filled):
      ellipse(from: from, to: to, color: snap(color), filled: filled)
    case .fill(let at, let color):
      floodFill(at.x, at.y, color: snap(color))
    case .rows(let origin, let rows, let legend):
      for (dy, row) in rows.enumerated() {
        for (dx, character) in row.enumerated() {
          guard let color = legend[character] else { continue }
          plot(origin.x + dx, origin.y + dy, snap(color))
        }
      }
    case .replaceColor(let old, let new):
      let replacement = snap(new)
      for y in 0..<height {
        for x in 0..<width where self[x, y].isOpaque && self[x, y].color == old { plot(x, y, replacement) }
      }
    case .adjust(let adjustment):
      for y in 0..<height {
        for x in 0..<width where self[x, y].isOpaque { plot(x, y, snap(adjustment.apply(to: self[x, y].color))) }
      }
    case .mapToPalette(let colors):
      self = mapped(to: colors)
    case .shift(let dx, let dy):
      self = offset(dx: dx, dy: dy)
    case .flipHorizontally:
      self = flippedHorizontally()
    case .flipVertically:
      var result = self
      for y in 0..<height {
        for x in 0..<width { result[x, y] = self[x, height - 1 - y] }
      }
      self = result
    case .outline(let color):
      // Clear pixels touching the shape become the outline colour.
      let original = self
      for y in 0..<height {
        for x in 0..<width where !original[x, y].isOpaque {
          let touches = [(1, 0), (-1, 0), (0, 1), (0, -1)].contains { original[x + $0.0, y + $0.1].isOpaque }
          if touches { plot(x, y, snap(color)) }
        }
      }
    case .clear:
      self = IconBitmap(width: width, height: height)
    }
  }

  /// The pixels as text: one character per pixel, "." for clear, with a
  /// legend of the colours used. What an agent reads to see an icon.
  public func asciiArt() -> (rows: [String], legend: [String: String]) {
    let symbols = Array("KWabcdefghijklmnopqrstuvwxyzABCDEFGHIJLMNOPQRSTUVXYZ0123456789+*=%@&$?!<>~^")
    var assigned: [RGBColor: Character] = [:]
    var next = 2
    for color in colors {
      if color == .black, assigned.values.contains("K") == false {
        assigned[color] = "K"
      } else if color == .white, assigned.values.contains("W") == false {
        assigned[color] = "W"
      } else if next < symbols.count {
        assigned[color] = symbols[next]
        next += 1
      }
    }
    var rows: [String] = []
    for y in 0..<height {
      var row = ""
      for x in 0..<width {
        let pixel = self[x, y]
        row.append(pixel.isOpaque ? assigned[pixel.color] ?? "?" : ".")
      }
      rows.append(row)
    }
    var legend = [".": "clear"]
    for (color, symbol) in assigned { legend[String(symbol)] = color.hex }
    return (rows, legend)
  }
}
