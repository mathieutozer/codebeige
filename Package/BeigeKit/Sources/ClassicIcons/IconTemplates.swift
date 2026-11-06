import Foundation

/// Icons drawn in code from a few shapes, in the style of System 7's
/// Finder icons: a black outline, a light fill, a lighter inner edge on the
/// top left, a darker one on the bottom right, and a drop shadow.
public enum IconTemplate: String, CaseIterable, Codable, Sendable, Identifiable {
  case folder, document, stationery, application, floppy, hardDisk, trash, controlPanel, `extension`

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .folder: "Folder"
    case .document: "Document"
    case .stationery: "Stationery"
    case .application: "Application"
    case .floppy: "Floppy Disk"
    case .hardDisk: "Hard Disk"
    case .trash: "Trash"
    case .controlPanel: "Control Panel"
    case .extension: "Extension"
    }
  }

  /// Whether the base colour changes the drawing.
  public var usesColor: Bool {
    switch self {
    case .folder, .stationery, .application, .extension: true
    default: false
    }
  }

  public enum Shading: String, CaseIterable, Codable, Sendable {
    case flat, system7, platinum

    public var title: String {
      switch self {
      case .flat: "Flat"
      case .system7: "System 7"
      case .platinum: "Platinum"
      }
    }
  }

  public struct Options: Equatable, Codable, Sendable {
    public var color: RGBColor
    public var shading: Shading
    public var shadow: Bool

    public init(color: RGBColor = RGBColor(hex: "CCCCFF")!, shading: Shading = .system7, shadow: Bool = true) {
      self.color = color
      self.shading = shading
      self.shadow = shadow
    }
  }

  /// The colours offered for templates, all from the 8-bit table.
  public static let suggestedColors: [RGBColor] = ["CCCCFF", "CCFFCC", "FFFF99", "DDDDDD", "FFCC99", "99CCFF"]
    .map { RGBColor(hex: $0)! }

  public func render(size: Int, options: Options = Options()) -> IconBitmap {
    var canvas = Canvas(size: size, tones: Tones(options))
    switch (self, size) {
    case (.folder, 16): canvas.smallFolder()
    case (.folder, _): canvas.folder()
    case (.document, 16): canvas.smallDocument(lines: canvas.tones.gray3)
    case (.document, _): canvas.document(lines: canvas.tones.gray3)
    case (.stationery, 16): canvas.smallDocument(lines: canvas.tones.shade)
    case (.stationery, _): canvas.document(lines: canvas.tones.shade)
    case (.application, _): canvas.application()
    case (.floppy, _): canvas.floppy()
    case (.hardDisk, _): canvas.hardDisk()
    case (.trash, _): canvas.trash()
    case (.controlPanel, _): canvas.controlPanel()
    case (.extension, _): canvas.extensionPiece()
    }
    if size == 32 || self == .folder || self == .document || self == .stationery {
      return canvas.bitmap
    }
    // Shapes drawn only at 32×32 shrink for the small icon.
    var large = Canvas(size: 32, tones: Tones(options))
    switch self {
    case .application: large.application()
    case .floppy: large.floppy()
    case .hardDisk: large.hardDisk()
    case .trash: large.trash()
    case .controlPanel: large.controlPanel()
    default: large.extensionPiece()
    }
    return large.bitmap.scaled(to: size, size)
  }

  /// The family: a 32×32 and a 16×16 drawn for their size.
  public func family(options: Options = Options()) -> IconFamily {
    IconFamily(large: render(size: 32, options: options), small: render(size: 16, options: options))
  }
}

// MARK: - Drawing

/// The tones of one base colour, snapped to the 8-bit table so every
/// template stays inside it.
struct Tones {
  let fill: RGBColor
  let light: RGBColor
  let shade: RGBColor
  let deep: RGBColor
  let outline = RGBColor.black
  let white = RGBColor.white
  let gray1 = RGBColor(hex: "EEEEEE")!
  let gray2 = RGBColor(hex: "DDDDDD")!
  let gray3 = RGBColor(hex: "BBBBBB")!
  let gray4 = RGBColor(hex: "888888")!
  let gray5 = RGBColor(hex: "555555")!
  let gray6 = RGBColor(hex: "333333")!
  let shading: IconTemplate.Shading
  let shadow: Bool

  init(_ options: IconTemplate.Options) {
    let base = options.color
    func mix(_ amount: Double, toward target: RGBColor) -> RGBColor {
      func channel(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8(Double(a) + (Double(b) - Double(a)) * amount) }
      let mixed = RGBColor(channel(base.r, target.r), channel(base.g, target.g), channel(base.b, target.b))
      return ApplePalette.nearest(to: mixed, in: ApplePalette.eightBit)
    }
    fill = ApplePalette.nearest(to: base, in: ApplePalette.eightBit)
    light = mix(0.6, toward: .white)
    shade = mix(0.3, toward: .black)
    deep = mix(0.55, toward: .black)
    shading = options.shading
    shadow = options.shadow
  }
}

struct Canvas {
  var bitmap: IconBitmap
  let tones: Tones

  init(size: Int, tones: Tones) {
    bitmap = IconBitmap(size: size)
    self.tones = tones
  }

  mutating func set(_ x: Int, _ y: Int, _ c: RGBColor?) { bitmap.plot(x, y, c) }

  mutating func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ c: RGBColor?) {
    guard x0 <= x1, y0 <= y1 else { return }
    bitmap.rectangle(from: (x0, y0), to: (x1, y1), color: c, filled: true)
  }

  mutating func hline(_ x0: Int, _ x1: Int, _ y: Int, _ c: RGBColor) { rect(x0, y, x1, y, c) }
  mutating func vline(_ x: Int, _ y0: Int, _ y1: Int, _ c: RGBColor) { rect(x, y0, x, y1, c) }

  /// A filled box with an outline and, unless flat, bevelled inner edges.
  mutating func box(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, fill: RGBColor, light: RGBColor?, shade: RGBColor?) {
    rect(x0, y0, x1, y1, fill)
    if tones.shading != .flat {
      if let light {
        hline(x0 + 1, x1 - 1, y0 + 1, light)
        vline(x0 + 1, y0 + 1, y1 - 1, light)
      }
      if let shade {
        hline(x0 + 1, x1 - 1, y1 - 1, shade)
        vline(x1 - 1, y0 + 1, y1 - 1, shade)
      }
    }
    hline(x0, x1, y0, tones.outline)
    hline(x0, x1, y1, tones.outline)
    vline(x0, y0, y1, tones.outline)
    vline(x1, y0, y1, tones.outline)
  }

  /// One pixel of shadow below and to the right.
  mutating func dropShadow(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ c: RGBColor) {
    guard tones.shadow else { return }
    hline(x0 + 1, x1 + 1, y1 + 1, c)
    vline(x1 + 1, y0 + 1, y1 + 1, c)
  }

  var bevelLight: RGBColor { tones.shading == .platinum ? tones.white : tones.light }

  // MARK: Shapes

  mutating func folder() {
    let t = tones
    rect(2, 6, 12, 9, t.fill)
    if t.shading != .flat { hline(3, 11, 7, bevelLight) }
    hline(3, 11, 5, t.outline)
    set(2, 6, t.outline)
    vline(1, 7, 9, t.outline)
    set(12, 6, t.outline)
    set(13, 7, t.outline)
    hline(13, 29, 8, t.outline)
    box(1, 9, 30, 27, fill: t.fill, light: bevelLight, shade: t.shade)
    if t.shading == .system7 {
      hline(2, 29, 26, t.deep)
      vline(29, 10, 26, t.deep)
    }
    dropShadow(1, 9, 30, 27, t.deep)
  }

  mutating func smallFolder() {
    let t = tones
    rect(1, 3, 6, 4, t.fill)
    hline(2, 5, 2, t.outline)
    set(1, 3, t.outline)
    set(6, 3, t.outline)
    hline(7, 14, 4, t.outline)
    box(0, 4, 14, 13, fill: t.fill, light: bevelLight, shade: t.shade)
    dropShadow(0, 4, 14, 13, t.deep)
  }

  mutating func document(lines: RGBColor) {
    let t = tones
    let (x0, x1, y0, y1, ear) = (5, 26, 1, 30, 7)
    rect(x0, y0, x1, y1, t.white)
    hline(x0, x1 - ear, y0, t.outline)
    vline(x0, y0, y1, t.outline)
    hline(x0, x1, y1, t.outline)
    vline(x1, y0 + ear, y1, t.outline)
    for d in 0...ear { set(x1 - ear + d, y0 + d, t.outline) }
    // The folded corner, and nothing beyond it.
    for d in 1..<ear { rect(x1 - ear + 1, y0 + d, x1 - ear + d - 1, y0 + d, t.gray2) }
    for d in 0..<ear { rect(x1 - ear + d + 1, y0 + d, x1 + 1, y0 + d, nil) }
    vline(x1 - ear, y0, y0 + ear, t.outline)
    hline(x1 - ear, x1, y0 + ear, t.outline)
    if t.shadow {
      vline(x1 + 1, y0 + ear + 1, y1 + 1, t.gray4)
      hline(x0 + 1, x1 + 1, y1 + 1, t.gray4)
    }
    for (k, y) in stride(from: 11, to: 27, by: 3).enumerated() { hline(8, k.isMultiple(of: 2) ? 23 : 19, y, lines) }
  }

  mutating func smallDocument(lines: RGBColor) {
    let t = tones
    rect(2, 0, 13, 15, t.white)
    hline(2, 9, 0, t.outline)
    vline(2, 0, 15, t.outline)
    hline(2, 13, 15, t.outline)
    vline(13, 4, 15, t.outline)
    for d in 0..<5 { set(9 + d, d, t.outline) }
    for d in 0..<4 { rect(10 + d, d, 13, d, nil) }
    set(9, 2, t.gray2)
    rect(9, 3, 10, 3, t.gray2)
    vline(9, 0, 4, t.outline)
    hline(9, 13, 4, t.outline)
    for y in [7, 9, 11] { hline(4, 11, y, lines) }
  }

  mutating func application() {
    let t = tones
    let c = 15.5
    let r = 14.0
    for y in 0..<32 {
      for x in 0..<32 {
        let d = abs(Double(x) - c) + abs(Double(y) - c)
        guard d <= r else { continue }
        if d > r - 1 {
          set(x, y, t.outline)
        } else if t.shading == .flat {
          set(x, y, t.fill)
        } else if x + y > 32 {
          set(x, y, t.shade)
        } else if x + y < 28 {
          set(x, y, bevelLight)
        } else {
          set(x, y, t.fill)
        }
      }
    }
    // A pencil across the diamond, the way generic app icons hint at work.
    let yellow = RGBColor(hex: "FFCC66")!
    let orange = RGBColor(hex: "FF9933")!
    for k in 0..<10 {
      set(10 + k, 20 - k, yellow)
      set(11 + k, 20 - k, orange)
      set(10 + k, 21 - k, t.outline)
    }
    set(9, 21, t.gray6)
    set(9, 22, t.outline)
  }

  mutating func floppy() {
    let t = tones
    box(3, 3, 28, 28, fill: t.gray5, light: t.gray4, shade: t.gray6)
    set(28, 3, nil)
    set(27, 3, t.outline)
    set(28, 4, t.outline)
    box(9, 3, 23, 12, fill: t.gray3, light: t.gray2, shade: t.gray4)
    rect(18, 5, 21, 10, t.gray6)
    box(7, 16, 24, 28, fill: t.white, light: nil, shade: t.gray2)
    for y in [19, 22, 25] { hline(9, 22, y, t.gray3) }
  }

  mutating func hardDisk() {
    let t = tones
    box(1, 11, 30, 23, fill: t.gray2, light: t.white, shade: t.gray3)
    hline(2, 29, 19, t.gray4)
    rect(2, 20, 29, 22, t.gray3)
    set(4, 21, RGBColor(hex: "00BB00")!)
    set(5, 21, RGBColor(hex: "00BB00")!)
    if t.shadow {
      hline(2, 31, 24, t.gray4)
      vline(31, 12, 24, t.gray4)
    }
  }

  mutating func trash() {
    let t = tones
    box(11, 2, 20, 5, fill: t.gray2, light: t.white, shade: t.gray3)
    box(5, 5, 26, 9, fill: t.gray2, light: t.white, shade: t.gray3)
    box(7, 9, 24, 30, fill: t.gray2, light: t.white, shade: t.gray3)
    for x in [11, 15, 19] {
      vline(x, 11, 27, t.gray4)
      vline(x + 1, 11, 27, t.white)
    }
  }

  mutating func controlPanel() {
    let t = tones
    box(2, 4, 29, 27, fill: t.gray2, light: t.white, shade: t.gray3)
    if t.shadow {
      hline(3, 30, 28, t.gray4)
      vline(30, 5, 28, t.gray4)
    }
    let knobs: [(Int, Int, String)] = [(8, 9, "0066CC"), (15, 18, "DD0000"), (22, 13, "00BB00")]
    for (x, position, hex) in knobs {
      vline(x, 7, 24, t.gray5)
      vline(x + 1, 7, 24, t.white)
      box(x - 2, position, x + 3, position + 3, fill: RGBColor(hex: hex)!, light: nil, shade: nil)
    }
  }

  mutating func extensionPiece() {
    let t = tones
    var shape = Set<Int>()
    func key(_ x: Int, _ y: Int) -> Int { y * 32 + x }
    for y in 9...27 { for x in 6...24 { shape.insert(key(x, y)) } }
    for y in 3...9 { for x in 12...18 where pow(Double(x) - 15, 2) + pow(Double(y) - 6, 2) <= 9 { shape.insert(key(x, y)) } }
    for y in 15...21 { for x in 24...29 where pow(Double(x) - 26.5, 2) + pow(Double(y) - 18, 2) <= 9 { shape.insert(key(x, y)) } }
    for y in 14...22 { for x in 5...10 where pow(Double(x) - 6.5, 2) + pow(Double(y) - 18, 2) <= 7 { shape.remove(key(x, y)) } }
    for k in shape {
      let (x, y) = (k % 32, k / 32)
      let edge = [(1, 0), (-1, 0), (0, 1), (0, -1)].contains { !shape.contains(key(x + $0.0, y + $0.1)) }
      if edge {
        set(x, y, t.outline)
      } else if t.shading != .flat, !shape.contains(key(x - 2, y)) || !shape.contains(key(x, y - 2)) {
        set(x, y, bevelLight)
      } else if t.shading != .flat, !shape.contains(key(x + 2, y)) || !shape.contains(key(x, y + 2)) {
        set(x, y, t.shade)
      } else {
        set(x, y, t.fill)
      }
    }
  }
}
