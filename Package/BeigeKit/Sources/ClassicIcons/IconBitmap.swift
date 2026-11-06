import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One pixel: a colour, or nothing.
public struct IconPixel: Hashable, Sendable {
  public var r: UInt8
  public var g: UInt8
  public var b: UInt8
  public var a: UInt8

  public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    self.r = r
    self.g = g
    self.b = b
    self.a = a
  }

  public init(_ color: RGBColor) {
    self.init(r: color.r, g: color.g, b: color.b, a: 255)
  }

  public static let clear = IconPixel(r: 0, g: 0, b: 0, a: 0)

  public var isOpaque: Bool { a >= 128 }
  public var color: RGBColor { RGBColor(r, g, b) }
}

/// A small RGBA image: an icon at one size. Classic icons are either fully
/// opaque or clear per pixel, so compositing never blends.
public struct IconBitmap: Equatable, Sendable {
  public let width: Int
  public let height: Int
  /// RGBA, row-major.
  public var pixels: [UInt8]

  public init(width: Int, height: Int, pixels: [UInt8]? = nil) {
    self.width = width
    self.height = height
    self.pixels = pixels ?? [UInt8](repeating: 0, count: width * height * 4)
  }

  public init(size: Int) {
    self.init(width: size, height: size)
  }

  public subscript(x: Int, y: Int) -> IconPixel {
    get {
      guard contains(x, y) else { return .clear }
      let i = (y * width + x) * 4
      return IconPixel(r: pixels[i], g: pixels[i + 1], b: pixels[i + 2], a: pixels[i + 3])
    }
    set {
      guard contains(x, y) else { return }
      let i = (y * width + x) * 4
      pixels[i] = newValue.r
      pixels[i + 1] = newValue.g
      pixels[i + 2] = newValue.b
      pixels[i + 3] = newValue.a
    }
  }

  public func contains(_ x: Int, _ y: Int) -> Bool {
    x >= 0 && x < width && y >= 0 && y < height
  }

  public var isEmpty: Bool {
    stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 0 }
  }

  /// Every distinct opaque colour, most used first.
  public var colors: [RGBColor] {
    var counts: [RGBColor: Int] = [:]
    for y in 0..<height {
      for x in 0..<width where self[x, y].isOpaque {
        counts[self[x, y].color, default: 0] += 1
      }
    }
    let ordered = counts.sorted { lhs, rhs in
      lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key.hex < rhs.key.hex
    }
    return ordered.map(\.key)
  }

  /// Nearest-neighbour resize, for making a 16×16 from a 32×32.
  public func scaled(to newWidth: Int, _ newHeight: Int) -> IconBitmap {
    var result = IconBitmap(width: newWidth, height: newHeight)
    for y in 0..<newHeight {
      for x in 0..<newWidth {
        result[x, y] = self[x * width / newWidth, y * height / newHeight]
      }
    }
    return result
  }

  /// Every opaque pixel snapped to the closest colour in `palette`.
  public func mapped(to palette: [RGBColor]) -> IconBitmap {
    guard !palette.isEmpty else { return self }
    var result = self
    var cache: [RGBColor: RGBColor] = [:]
    for y in 0..<height {
      for x in 0..<width {
        let pixel = self[x, y]
        guard pixel.isOpaque else {
          result[x, y] = .clear
          continue
        }
        let color = cache[pixel.color] ?? ApplePalette.nearest(to: pixel.color, in: palette)
        cache[pixel.color] = color
        result[x, y] = IconPixel(color)
      }
    }
    return result
  }

  /// `top` drawn over this bitmap: its opaque pixels win.
  public func composited(with top: IconBitmap) -> IconBitmap {
    var result = self
    for y in 0..<min(height, top.height) {
      for x in 0..<min(width, top.width) where top[x, y].isOpaque {
        result[x, y] = top[x, y]
      }
    }
    return result
  }

  // MARK: - Images

  public var cgImage: CGImage? {
    guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }

  public func pngData() -> Data? {
    guard let image = cgImage else { return nil }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
  }

  public init?(cgImage image: CGImage) {
    let width = image.width
    let height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.interpolationQuality = .none
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    // Un-premultiply, and make every pixel opaque or clear.
    for i in stride(from: 0, to: pixels.count, by: 4) {
      let a = pixels[i + 3]
      if a < 128 {
        pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 0
      } else {
        for c in 0..<3 { pixels[i + c] = UInt8(min(255, Int(pixels[i + c]) * 255 / Int(a))) }
        pixels[i + 3] = 255
      }
    }
    self.init(width: width, height: height, pixels: pixels)
  }

  public init?(imageData: Data) {
    guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    self.init(cgImage: image)
  }
}

extension IconBitmap: Codable {
  private enum CodingKeys: String, CodingKey { case width, height, rgba }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let width = try container.decode(Int.self, forKey: .width)
    let height = try container.decode(Int.self, forKey: .height)
    let data = try container.decode(Data.self, forKey: .rgba)
    guard data.count == width * height * 4 else {
      throw DecodingError.dataCorruptedError(forKey: .rgba, in: container, debugDescription: "Wrong pixel count")
    }
    self.init(width: width, height: height, pixels: [UInt8](data))
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(width, forKey: .width)
    try container.encode(height, forKey: .height)
    try container.encode(Data(pixels), forKey: .rgba)
  }
}
