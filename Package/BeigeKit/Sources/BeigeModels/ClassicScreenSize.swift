/// A classic Macintosh screen resolution preset.
///
/// Each preset defines a total screen size (including the 20px menu bar).
/// Use ``framebufferSize`` to get the dimensions for the C++ app framebuffer,
/// which excludes the menu bar area.
public struct ClassicScreenSize: Equatable, Hashable, Identifiable, Sendable {
  public let name: String
  public let width: Int
  public let height: Int

  public var id: String { name }

  /// Height of the Classic Mac menu bar in pixels.
  public static let menuBarHeight = 20

  /// Framebuffer dimensions excluding the menu bar.
  public var framebufferWidth: Int { width }
  public var framebufferHeight: Int { height - Self.menuBarHeight }

  // MARK: - Presets

  /// Mac Classic / Mac Plus (512x342)
  public static let macClassic = ClassicScreenSize(
    name: "Mac Classic (512\u{00D7}342)", width: 512, height: 342
  )

  /// Mac II 12" (512x384)
  public static let macII12 = ClassicScreenSize(
    name: "Mac II 12\u{2033} (512\u{00D7}384)", width: 512, height: 384
  )

  /// Mac II 13" (640x480) — the default
  public static let macII13 = ClassicScreenSize(
    name: "Mac II 13\u{2033} (640\u{00D7}480)", width: 640, height: 480
  )

  /// PowerBook (640x400)
  public static let powerBook = ClassicScreenSize(
    name: "PowerBook (640\u{00D7}400)", width: 640, height: 400
  )

  /// Portrait Display (640x870)
  public static let portrait = ClassicScreenSize(
    name: "Portrait Display (640\u{00D7}870)", width: 640, height: 870
  )

  /// Mac II 21" (1152x870)
  public static let macII21 = ClassicScreenSize(
    name: "Mac II 21\u{2033} (1152\u{00D7}870)", width: 1152, height: 870
  )

  /// All available presets.
  public static let allPresets: [ClassicScreenSize] = [
    .macClassic, .macII12, .macII13, .powerBook, .portrait, .macII21,
  ]
}
