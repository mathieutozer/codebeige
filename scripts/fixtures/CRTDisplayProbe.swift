import AppKit
import Metal
import SwiftUI

extension Bundle {
  static var module: Bundle {
    if let path = ProcessInfo.processInfo.environment["CRT_SHADER_BUNDLE"] {
      return Bundle(path: path)!
    }
    return .main
  }
}

@main struct CRTProbe {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    guard let device = MTLCreateSystemDefaultDevice() else { fatalError("No Metal device") }
    let library = try device.makeDefaultLibrary(bundle: .module)
    guard library.functionNames.contains("beigeCRT") else { fatalError("CRT shader missing from bundle") }
    print("Metal: \(device.name), CRT shader found")
    let w = 320, h = 240
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 0.7, alpha: 1)); context.fill(CGRect(x: 0,y: 0,width: w,height: h))
    context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 24,y: 24,width: 272,height: 192))
    context.setFillColor(CGColor(gray: 0, alpha: 1)); context.stroke(CGRect(x: 24,y: 24,width: 272,height: 192))
    for i in 0..<8 {
      context.setFillColor(CGColor(gray: CGFloat(i) / 7, alpha: 1))
      context.fill(CGRect(x: 32+i*32,y: 44,width: 32,height: 44))
    }
    for y in stride(from: 110, to: 160, by: 2) {
      for x in stride(from: 32, to: 140, by: 2) {
        context.setFillColor(CGColor(gray: 0, alpha: 1)); context.fill(CGRect(x: x,y: y,width: 1,height: 1))
      }
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    ("Code Beige — CRT display" as NSString).draw(at: CGPoint(x: 32,y: 186), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    let source = context.makeImage()!
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    var rendered: [CGImage] = []
    for enabled in [false,true] {
      let view = Image(decorative: source, scale: 1).resizable().interpolation(.none)
        .frame(width: 640,height: 480)
        .modifier(CRTDisplayEffect(sourceSize: CGSize(width:w,height:h),settings: enabled ? CRTSettings(enabled: true, look: .standard, curve: false) : .off))
      let renderer = ImageRenderer(content: view)
      renderer.scale = 2
      guard let result = renderer.cgImage else { fatalError("ImageRenderer returned no image") }
      let png = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])!
      try png.write(to: output.appending(path: "crt-\(enabled ? "on" : "off").png"))
      rendered.append(result)
      print("Rendered CRT \(enabled): \(result.width) × \(result.height)")
    }
    // The supporter looks and the tube curve, to look at.
    for (name, settings) in [
      ("green", CRTSettings(enabled: true, look: .green, curve: false)),
      ("amber", CRTSettings(enabled: true, look: .amber, curve: false)),
      ("paper-white", CRTSettings(enabled: true, look: .paperWhite, curve: false)),
      ("curve", CRTSettings(enabled: true, look: .standard, curve: true)),
    ] {
      let view = Image(decorative: source, scale: 1).resizable().interpolation(.none)
        .frame(width: 640, height: 480)
        .modifier(CRTDisplayEffect(sourceSize: CGSize(width: w, height: h), settings: settings))
      let renderer = ImageRenderer(content: view)
      renderer.scale = 2
      guard let result = renderer.cgImage else { fatalError("ImageRenderer returned no image") }
      try NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])!
        .write(to: output.appending(path: "crt-\(name).png"))
      print("Rendered CRT \(name)")
    }
    let plain = ImageRenderer(content: Image(decorative: source, scale: 1).resizable()
      .interpolation(.none).frame(width: 640, height: 480))
    plain.scale = 2
    precondition(pixels(rendered[0]) == pixels(plain.cgImage!), "Off must preserve the original display exactly")
    precondition(pixels(rendered[0]) != pixels(rendered[1]), "Shader must visibly affect the image")

    // Mid-gray fields isolate scanlines from source-image detail without
    // clipping the bright beam peaks. Test the
    // two-samples-per-row case, Retina, integer zoom and downscaled capture.
    for scale: CGFloat in [0.75, 1, 2, 3, 4] {
      let view = Color(white: 0.5).frame(width: 128 * scale, height: 96 * scale)
        .modifier(CRTDisplayEffect(sourceSize: CGSize(width: 128, height: 96), settings: CRTSettings(enabled: true, look: .standard, curve: false)))
      let renderer = ImageRenderer(content: view)
      renderer.scale = 1
      let result = renderer.cgImage!
      let data = pixels(result)
      let cx = result.width / 2, cy = result.height / 2
      let values = (cy-6..<cy+6).map { Int(data[($0 * result.width + cx) * 4]) }
      let variation = values.max()! - values.min()!
      let average = values.reduce(0, +) / values.count
      precondition((123...133).contains(average), "Mid-gray brightness shifted at \(scale)×: \(average)")
      // At exactly two samples per row a centred beam is sampled symmetrically.
      // It should not introduce an artificial alternating-line phase shift.
      precondition(scale > 2 ? variation > 2 : variation <= 3,
        "Unexpected scanline contrast at scale \(scale): \(variation)")
      for index in stride(from: 0, to: data.count, by: 4) {
        precondition(data[index + 3] == 255, "Transparent edge introduced")
        precondition(data[index] == data[index + 1] && data[index] == data[index + 2],
          "Monochrome screen should remain neutral")
      }
      print("PASS: \(scale)× scanline contrast \(variation), opaque edges, neutral phosphor")
    }
    // A magnified black/white edge must have a continuous light transition,
    // not the old nearest-neighbour plateaus with scanlines painted on top.
    let edge = CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 128,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    edge.setFillColor(CGColor(gray: 0, alpha: 1)); edge.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
    edge.setFillColor(CGColor(gray: 1, alpha: 1)); edge.fill(CGRect(x: 16, y: 0, width: 16, height: 16))
    let edgeRenderer = ImageRenderer(content: Image(decorative: edge.makeImage()!, scale: 1)
      .resizable().interpolation(.none).frame(width: 256, height: 128)
      .modifier(CRTDisplayEffect(sourceSize: CGSize(width: 32, height: 16), settings: CRTSettings(enabled: true, look: .standard, curve: false))))
    edgeRenderer.scale = 1
    let edgeImage = edgeRenderer.cgImage!
    let edgePixels = pixels(edgeImage)
    let ramp = (120..<136).map { Int(edgePixels[(64 * 256 + $0) * 4]) }
    let steps = zip(ramp, ramp.dropFirst()).map { $1 - $0 }
    precondition(Set(ramp).count >= 12 && steps.allSatisfy { $0 >= 0 && $0 <= 45 },
      "Beam must smoothly reconstruct the pixel boundary: \(ramp)")
    // Half the light between black and white is about 188 in encoded sRGB,
    // not 128. This catches an accidental return to gamma-encoded blending.
    let midpoint = (ramp[7] + ramp[8]) / 2
    precondition((170...205).contains(midpoint), "Beam is not mixing in linear light: \(midpoint), ramp \(ramp)")
    precondition(edgePixels[(64 * 256 + 64) * 4] <= 5, "Bloom washed out black")
    precondition(edgePixels[(64 * 256 + 192) * 4] >= 240, "Beam darkened the white field")
    try NSBitmapImageRep(cgImage: edgeImage).representation(using: .png, properties: [:])!
      .write(to: output.appending(path: "edge-reconstruction.png"))
    print("PASS: Smooth edge \(ramp), linear-light midpoint \(midpoint), black/white contrast preserved")
    print("PASS: CRT shader renders; disabled output is pixel-identical to the source")
  }

  static func pixels(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    data.withUnsafeMutableBytes { bytes in
      let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height,
        bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return data
  }
}
